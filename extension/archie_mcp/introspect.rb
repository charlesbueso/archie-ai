# Read-only tools: get_model_info, list_openings, get_selection.
#
# The classification rule (sill/head) was validated against a real client
# model where doors and windows are literally identical geometry (holes in
# wall solids): DOOR <=> sill<=0.10m above FFL AND head>=1.95m; WINDOW <=>
# sill>0.15m; anything between is reported AMBIGUOUS rather than guessed.
require_relative 'util'
require_relative 'versioning'

module Archie
  module Introspect
    SLAB_MIN_AREA  = 15.0  # m^2
    SLAB_MAX_THICK = 0.8   # m
    SLAB_MIN_THICK = 0.02  # m

    # BUG-05: clustering MUST NOT depend on the caller's display filter.
    # list_openings used to cluster at min 0.5 while resize_opening's
    # find_cluster used 0.15, so the two tools disagreed about whether the
    # same hole was a WINDOW or an ASSEMBLY. Everything now clusters at this
    # one canonical floor and filters only for presentation.
    CANON_MIN = 0.05
    CLUSTER_TOL = 0.15

    # A container smaller than this in every direction cannot be a wall, so
    # holes found inside it are furniture detail, not architecture (BUG-14:
    # a 2cm chandelier part was being reported as a WINDOW).
    HOST_MIN_SPAN = 1.0

    # BUG-21: a door cut down to the floor is NOT an inner loop. Its opening is
    # a NOTCH in the face's outer boundary, so an inner-loop-only scan misses
    # every door modelled that way — on the test house it found 2 doors in a
    # whole dwelling, and create_opening could not even verify the doors it had
    # just cut itself (sill=0, the tool's own default, always rolled back).
    NOTCH_TOL   = 0.02 # m, rectilinear snapping tolerance
    NOTCH_MIN_W = 0.3  # m, narrower than this is a modelling artefact
    NOTCH_MIN_H = 0.3  # m
    NOTCH_MAX_FRAC = 0.9 # a notch spanning the whole face is the wall outline

    # BUG-22: real models do not always build floors as separate thin
    # containers. On the test house the three actual floor plates are faces
    # inside larger shells, so the slab-container scan found NONE of them and
    # every storey level was wrong — which then fed a wrong datum into every
    # sill measurement and misclassified 18 full-height glazing panels as
    # high-level windows.
    FLOOR_TOL           = 0.05 # m, histogram bucket for wall bases
    LEVEL_CLUSTER       = 0.15 # m, wall bases within this are one floor
    FLOOR_MIN_WALL_RUN  = 3.0  # m of wall standing on a level before it counts

    # No door leaf is narrower than this, so a floor-level slot below it is a
    # full-height glazing panel rather than a door.
    DOOR_MIN_WIDTH = 0.7
    # An opening this close to its host's full width means the host is a
    # glazing frame, not a wall — panelised curtain walling, where every light
    # is its own little container.
    FRAME_FILL_FRAC = 0.7

    # B15: una hoja dentro de un conjunto es SUSTANCIALMENTE mas angosta que
    # el conjunto. Un hermano casi tan ancho como el primario no es una luz
    # dentro de el: es EL MISMO vano visto en otro plano paralelo — la cara
    # frontal del marco, la trasera, el vidrio. Contarlos convertia una
    # ventana de una sola hoja en un conjunto fantasma, y ASSEMBLY bloquea
    # resize_opening: 32 de 55 vanos del modelo de ladera quedaron inertes.
    LIGHT_MAX_FRAC = 0.8

    # B3: un datum es una superficie sobre la que se PISA, asi que tiene que
    # estar a la altura del vano o por debajo. La tolerancia hacia ARRIBA era
    # de 0.35 m — un piso 35 cm mas alto que el vano podia ser su referencia —
    # y eso FABRICABA justo el antepecho negativo que pretendia absorber.
    #
    # En el modelo de ladera: 15 de 25 anomalias eran negative_sill, ninguna
    # real. La puerta de acceso principal (sillar real z=0.15, explanada en
    # z=0.10, o sea +0.05 sobre lo pisable) tomo como datum el 0.35 y reporto
    # -0.20 -> AMBIGUOUS en vez de DOOR -> DOOR=0 en planta baja -> la
    # orientacion cayo a su valor por defecto y erro la fachada por 90
    # grados, arrastrando toda la nomenclatura de lados.
    #
    # Ahora solo se admite ruido numerico hacia arriba.
    FFL_ABOVE_TOL = 0.05

    def self.slabs(model, conts = nil)
      conts ||= Util.containers(model)
      out = []
      conts.each do |c|
        next if c[:root] # the root pseudo-container is the whole model, not a slab
        bb = Util.world_bbox(c[:entity], c[:transform])
        dx, dy, dz = bb[:size]
        next unless dz < SLAB_MAX_THICK
        next unless dx > 2.0 && dy > 2.0 && (dx * dy) > SLAB_MIN_AREA

        anomalies = []
        # BUG-04: a slab flattened to zero thickness used to vanish from the
        # inventory entirely, leaving orphaned geometry the architect could
        # neither find nor repair. Report it, flagged, instead of hiding it.
        anomalies << 'zero_thickness' if dz < SLAB_MIN_THICK
        anomalies << 'below_ground' if bb[:max][2] < -50.0

        # BUG-07: can set_slab_thickness actually reach this slab's vertices?
        direct = Util.vertices_of(c[:entity].definition).length
        deep = Util.deep_vertex_groups(c[:entity], c[:transform])
        reachable = deep.sum { |g| g[:verts].length }
        editable = !c[:shared] && reachable.positive?
        reason = if c[:shared] then 'shared_geometry'
                 elsif reachable.zero? then 'no_vertices_found'
                 end

        out << {
          'pid' => c[:pid], 'path' => c[:path],
          'z_bottom' => bb[:min][2], 'z_top' => bb[:max][2],
          'thickness' => Util.r(dz), 'footprint' => [dx, dy],
          # Plan EXTENT, not just plan size. Survey needs to know where a slab
          # is, not only how big it is — "does this slab project past the
          # storey above it" is the difference between a floor and a balcony,
          # and it cannot be answered from [dx, dy] alone.
          'x_min' => bb[:min][0], 'y_min' => bb[:min][1],
          'x_max' => bb[:max][0], 'y_max' => bb[:max][1],
          'area_m2' => Util.r(dx * dy, 1),
          'shared' => c[:shared],
          'editable' => editable,
          'nested_geometry' => direct.zero? && reachable.positive?,
          'anomalies' => anomalies
        }.tap { |h| h['not_editable_reason'] = reason if reason }
      end
      # B5: en un modelo hecho de caras sueltas esta lista salia VACIA aunque
      # el survey viera diez planos horizontales, y set_slab_thickness
      # documenta que su pid sale justo de aqui: la herramienta quedaba
      # inalcanzable sin decir por que. Se listan, marcadas como no editables
      # -no hay contenedor cuyos vertices mover- y apuntando al survey, que
      # si sabe que es cada una.
      loose_surfaces(model).each do |sf|
        next if sf['area_m2'].to_f < SLAB_MIN_AREA
        out << {
          'pid' => sf['pid'], 'path' => '(loose faces at model root)',
          'z_bottom' => sf['z_bottom'] || sf['z'], 'z_top' => sf['z'],
          'thickness' => sf['thickness'], 'area_m2' => sf['area_m2'],
          'x_min' => sf['x_min'], 'y_min' => sf['y_min'],
          'x_max' => sf['x_max'], 'y_max' => sf['y_max'],
          'shared' => false, 'loose' => true, 'editable' => false,
          'not_editable_reason' => 'loose_geometry',
          'anomalies' => [],
          'hint' => 'this plane is loose faces, not a group — set_slab_thickness '                     'cannot move its vertices. survey_model classifies it '                     '(floor / roof / deck / site) and gives it a name.'
        }
      end
      out.sort_by { |s| s['z_bottom'] }
    end

    # Horizontal surface modelled as LOOSE FACES at the model root.
    #
    # `slabs` walks containers only, so on a model that keeps its floors and
    # terrain as loose geometry it finds almost nothing: modern-house.skp has
    # 1665 m2 of terrain and both floor plates at the root, and the slab
    # inventory saw none of it. Everything downstream then fails silently —
    # no site, no outdoor areas, so "el jardín trasero" can never resolve.
    #
    # Faces are grouped by height rather than by connectivity: a terrace and
    # the floor it continues from are the same plane to an architect, and
    # connectivity would split them at every material change.
    SURF_TOL      = 0.05 # m, height bucket
    SURF_MIN_AREA = 4.0  # m2

    def self.loose_surfaces(model)
      buckets = {}
      model.entities.grep(Sketchup::Face).each do |f|
        next if f.normal.z.abs < 0.8 # not horizontal
        pts = f.vertices.map(&:position)
        z = Util.to_m(pts.map(&:z).min)
        key = Util.r((z / SURF_TOL).round * SURF_TOL, 2)
        b = (buckets[key] ||= { area: 0.0, xs: [], ys: [], n: 0, pid: nil, best: 0.0 })
        a = Util.to_m2(f.area)
        b[:area] += a
        b[:n] += 1
        if a > b[:best]
          b[:best] = a
          b[:pid] = f.persistent_id # a handle for the largest face in the plane
        end
        pts.each do |p|
          b[:xs] << Util.to_m(p.x)
          b[:ys] << Util.to_m(p.y)
        end
      end

      raw = buckets.map do |z, b|
        next if b[:area] < SURF_MIN_AREA
        { 'z' => z, 'area_m2' => Util.r(b[:area], 1), 'faces' => b[:n],
          'pid' => b[:pid],
          'x_min' => Util.r(b[:xs].min, 2), 'x_max' => Util.r(b[:xs].max, 2),
          'y_min' => Util.r(b[:ys].min, 2), 'y_max' => Util.r(b[:ys].max, 2),
          'loose' => true }
      end.compact.sort_by { |s| s['z'] }

      pair_faces(merge_bands(raw))
    end

    # Height buckets are 5cm, but a roof with a small step or a fascia lands in
    # four of them and reads as four roofs. Planes within BAND_DZ that overlap
    # in plan are one surface.
    BAND_DZ  = 0.25
    # A slab has a top face and a bottom face, and they are the same slab. Left
    # apart, the terrain showed up twice at identical area - once at z=0.00 and
    # once at z=1.55 - which is confusing on its own and doubles the site.
    # Generous enough for a thick ground podium (the test model's is 1.55m),
    # but it MUST stay below a storey height: at 3.0 the first-floor plate and
    # the roof directly above it were congruent and exactly 3.0 apart, so they
    # fused into one imaginary 3m slab and the floor vanished from the survey.
    PAIR_DZ  = 1.8
    PAIR_TOL = 0.6

    def self.plan_overlap?(a, b)
      a['x_min'] <= b['x_max'] && b['x_min'] <= a['x_max'] &&
        a['y_min'] <= b['y_max'] && b['y_min'] <= a['y_max']
    end

    def self.congruent?(a, b)
      %w[x_min x_max y_min y_max].all? { |k| (a[k] - b[k]).abs <= PAIR_TOL }
    end

    def self.fuse(a, b)
      big, small = a['area_m2'] >= b['area_m2'] ? [a, b] : [b, a]
      big.merge(
        'area_m2' => Util.r(a['area_m2'] + b['area_m2'], 1),
        'faces' => a['faces'] + b['faces'],
        'x_min' => [a['x_min'], b['x_min']].min, 'x_max' => [a['x_max'], b['x_max']].max,
        'y_min' => [a['y_min'], b['y_min']].min, 'y_max' => [a['y_max'], b['y_max']].max,
        'pid' => big['pid'], 'z' => big['z']
      )
    end

    def self.merge_bands(list)
      out = []
      list.each do |s|
        prev = out.last
        if prev && (s['z'] - prev['z']).abs <= BAND_DZ && plan_overlap?(prev, s)
          out[-1] = fuse(prev, s)
        else
          out << s
        end
      end
      out
    end

    # Match each plane with the congruent one below it: that is its underside.
    # The surface keeps BOTH heights so coverage can credit both faces.
    def self.pair_faces(list)
      used = {}
      out = []
      list.each_with_index do |s, i|
        next if used[i]
        j = ((i + 1)...list.length).find do |k|
          !used[k] && (list[k]['z'] - s['z']).abs <= PAIR_DZ && congruent?(s, list[k])
        end
        if j
          used[j] = true
          t = list[j]
          top, bot = t['z'] > s['z'] ? [t, s] : [s, t]
          out << top.merge(
            'z_bottom' => bot['z'],
            'thickness' => Util.r(top['z'] - bot['z'], 2),
            'area_m2' => [top['area_m2'], bot['area_m2']].max,
            'faces' => top['faces'] + bot['faces']
          )
        else
          out << s
        end
      end
      out.sort_by { |x| x['z'] }
    end

    # Floor levels inferred from WHERE THE WALLS STAND (BUG-22).
    #
    # A wall's base is its finished floor, so this is both the architecturally
    # correct signal and the cheapest one — bounding boxes only, no face
    # iteration. Two other approaches were tried on the test house and both
    # failed: slab-shaped containers found none of the three real floor plates
    # (they are faces inside larger shells), and a horizontal-face-area
    # histogram was swamped by a 1665 m2 terrain plane that then absorbed the
    # floor 0.4m above it.
    #
    # These are CANDIDATES, not a verdict: ffl_for still takes the highest one
    # at-or-below the opening, so an extra low level can never capture an
    # opening above it.
    # Same derivation, but keeping HOW MUCH wall stands on each level. Survey
    # needs the strength, not just the height: a level carrying 4m of wall run
    # where the one below carries 90m is a parapet or a roof terrace, not a
    # storey people live on, and that distinction is what lets "la azotea"
    # resolve to the right place.
    def self.floor_levels_detail(model, conts = nil)
      conts ||= Util.containers(model)
      hits = Hash.new(0.0)
      conts.each do |c|
        next if c[:root]
        bb = Util.world_bbox(c[:entity], c[:transform])
        dx, dy, dz = bb[:size]
        next unless dz >= 1.8 && dz <= 6.0          # a storey's worth of height
        next unless [dx, dy].min <= 0.6             # thin in plan
        run = [dx, dy].max
        next unless run >= 0.6
        hits[(bb[:min][2] / FLOOR_TOL).round * FLOOR_TOL] += run
      end

      # Walls modelled as loose faces at the model root count too. On
      # modern-house.skp the containers carry 27m of wall run while the root
      # faces carry 97m — a container-only scan sees a third of the building
      # and would find NO levels at all in a fully face-modelled house. Same
      # blind spot v0.4.1 fixed for openings, still open for levels.
      if model
        model.entities.grep(Sketchup::Face).each do |f|
          next if f.normal.z.abs > 0.35
          xs = []; ys = []; zs = []
          f.vertices.each do |v|
            p = v.position
            xs << Util.to_m(p.x); ys << Util.to_m(p.y); zs << Util.to_m(p.z)
          end
          dz = zs.max - zs.min
          next unless dz >= 1.8 && dz <= 6.0
          run = Math.sqrt(((xs.max - xs.min)**2) + ((ys.max - ys.min)**2))
          next if run < 0.6
          hits[(zs.min / FLOOR_TOL).round * FLOOR_TOL] += run
        end
      end
      # Peak-first clustering: claim the strongest level, absorb its
      # neighbours, repeat. Chained merging was tried and let one sloped
      # terrain swallow every floor within a stride of it.
      levels = []
      until hits.empty?
        z, = hits.max_by { |_, v| v }
        near = hits.select { |k, _| (k - z).abs <= LEVEL_CLUSTER }
        total = near.values.sum
        centre = near.map { |k, v| k * v }.sum / total
        levels << { z: Util.r(centre), run: Util.r(total, 1) } if total >= FLOOR_MIN_WALL_RUN
        near.each_key { |k| hits.delete(k) }
      end
      levels.sort_by { |l| l[:z] }
    end

    def self.floor_levels(model, conts = nil)
      floor_levels_detail(model, conts).map { |l| l[:z] }
    end

    # Candidate finished-floor levels = every plausible slab top, every level
    # with real floor area on it, plus the ground plane 0.0. ffl_for() picks
    # the highest candidate at-or-below an opening, so extra candidates are
    # harmless while missing ones are not.
    def self.storeys(slab_list, model = nil, conts = nil)
      tops = slab_list.reject { |s| s['anomalies'].include?('zero_thickness') }
                      .map { |s| s['z_top'] } + [0.0]
      tops += floor_levels(model, conts) if model
      ffls = []
      tops.sort.each { |z| ffls << z if ffls.empty? || (z - ffls.last).abs > FLOOR_TOL }
      # Z, no N. Estos son ALTURAS CRUDAS detectadas, no plantas: en el modelo
      # de ladera salian nueve (N0..N8) contra las tres plantas reales, y peor,
      # "N1" valia z=0.0 aqui mientras en survey_model "N1" vale z=3.10. Dos
      # herramientas del mismo servidor dando dos significados al mismo nombre
      # es una trampa para quien las lee — persona o modelo. El vocabulario de
      # plantas (PB / N1 / Azotea) es de survey_model y de nadie mas.
      ffls.each_with_index.map { |z, i| { 'name' => "Z#{i}", 'ffl_z' => Util.r(z) } }
    end

    # The finished-floor candidate list every opening tool must share. Kept in
    # one place so list_openings, resize_opening and create_opening can never
    # again measure the same sill against different datums.
    #
    # Cached on Versioning.seq, which the model observer bumps on every
    # transaction — the user's own SketchUp edits included. Deriving levels
    # costs a full container walk, and create_opening needs them again for its
    # verification pass INSIDE the undo operation, so recomputing per call put
    # seconds on every edit.
    @ffl_cache = nil unless defined?(@ffl_cache)

    def self.ffl_candidates(model, conts = nil)
      key = [model.guid, Versioning.seq]
      cached = @ffl_cache
      return cached[1] if cached && cached[0] == key
      conts ||= Util.containers(model)
      out = storeys(slabs(model, conts), model, conts).map { |s| s['ffl_z'] }
      # B3: y las superficies pisables sueltas — decks, plataformas,
      # explanadas de acceso. Son contra lo que un arquitecto mide un
      # antepecho, y en un modelo hecho de caras sueltas son las UNICAS
      # superficies que existen. Candidatos de mas son inofensivos:
      # ffl_for toma el mas alto que no rebase el vano.
      out = (out + loose_surfaces(model).map { |sf| sf['z'] }).sort.uniq
      @ffl_cache = [key, out]
      out
    end

    def self.get_model_info(params)
      model = Sketchup.active_model
      conts = Util.containers(model)
      slab_list = slabs(model, conts)
      info = {
        'path' => model.path.to_s, 'title' => model.title.to_s,
        'modified' => model.modified?,
        'units' => model.options['UnitsOptions']['LengthUnit'],
        'containers' => conts.length,
        'definitions' => model.definitions.count,
        'layers' => model.layers.count,
        'slabs' => slab_list,
        'storeys' => storeys(slab_list, model, conts),
        # Levels carrying real floor area, whether or not anything there is
        # modelled as a slab container. When these disagree with `slabs`, the
        # building has floors this model does not express as separate objects —
        # say so rather than quietly reporting a short slab inventory.
        'floor_levels' => floor_levels(model, conts)
      }
      anomalous = slab_list.reject { |s| s['anomalies'].empty? }
      info['slab_anomalies'] = anomalous.length unless anomalous.empty?
      if params.fetch('include_top_level', true)
        info['top_level'] = model.entities
          .select { |e| e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance) }
          .first(60).map do |e|
            bb = Util.world_bbox(e, e.transformation)
            { 'pid' => e.persistent_id,
              'kind' => e.is_a?(Sketchup::Group) ? 'group' : 'component',
              'name' => e.name.to_s, 'defn' => e.definition.name,
              'min' => bb[:min], 'size' => bb[:size],
              'entities' => e.definition.entities.count }
          end
      end
      info
    end

    # --- openings ---------------------------------------------------------
    # An opening = cluster of vertical inner loops. One physical opening shows
    # up as several concentric loops (rough opening + daylight opening, on
    # both wall faces); concentric loops share an in-plane centre, while
    # adjacent lights of a multi-leaf assembly differ by >= a leaf width, so
    # clustering on |in-plane centre delta| < 0.15m merges reveals without
    # merging leaves. Validated against CASA_CUMBRES (test/CASA_CUMBRES_KB.md).

    # Openings that run to the floor (doors, cased openings, sliding units)
    # leave a rectangular bite in the face's OUTER loop instead of a hole.
    # Detect that shape directly: a horizontal head segment whose two jambs
    # both drop straight to the face's own base.
    def self.notches_of_loop(lp, cont, axis)
      pts = lp.vertices.map do |v|
        p = v.position.transform(cont[:transform])
        h = axis == 'x' ? Util.to_m(p.x) : Util.to_m(p.y)
        n = axis == 'x' ? Util.to_m(p.y) : Util.to_m(p.x)
        [h, Util.to_m(p.z), n]
      end
      zbase = pts.map { |q| q[1] }.min
      hs = pts.map { |q| q[0] }
      face_w = hs.max - hs.min
      out = []
      len = pts.length
      len.times do |i|
        a = pts[i]
        b = pts[(i + 1) % len]
        prev = pts[(i - 1 + len) % len]
        nxt  = pts[(i + 2) % len]
        next unless (a[1] - b[1]).abs < NOTCH_TOL          # head is horizontal
        zh = (a[1] + b[1]) / 2.0
        next if zh - zbase < NOTCH_MIN_H                   # and above the base
        # both jambs descend to the base, straight down from the head's ends
        next unless (prev[1] - zbase).abs < NOTCH_TOL && (nxt[1] - zbase).abs < NOTCH_TOL
        next unless (prev[0] - a[0]).abs < NOTCH_TOL && (nxt[0] - b[0]).abs < NOTCH_TOL
        h0, h1 = [a[0], b[0]].minmax
        w = h1 - h0
        next if w < NOTCH_MIN_W
        next if face_w.positive? && w > face_w * NOTCH_MAX_FRAC
        n0, n1 = [a[2], b[2]].minmax
        out << {
          axis: axis, w: w, h: zh - zbase, h0: h0, h1: h1,
          z0: zbase, z1: zh, n0: n0, n1: n1,
          cx: axis == 'x' ? (h0 + h1) / 2.0 : a[2],
          cy: axis == 'x' ? a[2] : (h0 + h1) / 2.0,
          cz: (zbase + zh) / 2.0, nv: 4, notch: true
        }
      end
      out
    end

    def self.loops_of_container(cont)
      loops = []
      Util.ents_of(cont).grep(Sketchup::Face).each do |f|
        # Orientation first: it is one vector op and it discards most of the
        # model, whereas counting loop vertices allocates. Doing it the other
        # way round timed the whole sweep out on a 6275-container house.
        n = f.normal.transform(cont[:transform])
        next if n.z.abs > 0.7 # horizontal face -> slab hole, not a wall opening
        axis = nil
        axis = 'y' if n.x.abs > 0.7 # wall faces east/west -> in-plane horizontal is Y
        axis = 'x' if n.y.abs > 0.7
        next unless axis
        # A plain rectangle carries no opening: a hole needs a second loop, a
        # floor-level notch needs at least 6 vertices on the outer one.
        next if f.loops.length < 2 && f.outer_loop.vertices.length < 6
        f.loops.each do |lp|
          if lp.outer?
            loops.concat(notches_of_loop(lp, cont, axis)) if lp.vertices.length >= 6
            next
          end
          xs = []; ys = []; zs = []
          lp.vertices.each do |v|
            p = v.position.transform(cont[:transform])
            xs << Util.to_m(p.x); ys << Util.to_m(p.y); zs << Util.to_m(p.z)
          end
          w = axis == 'x' ? (xs.max - xs.min) : (ys.max - ys.min)
          h = zs.max - zs.min
          next if w < CANON_MIN || h < CANON_MIN
          loops << {
            axis: axis, w: w, h: h,
            h0: axis == 'x' ? xs.min : ys.min, h1: axis == 'x' ? xs.max : ys.max,
            z0: zs.min, z1: zs.max,
            n0: axis == 'x' ? ys.min : xs.min, n1: axis == 'x' ? ys.max : xs.max,
            cx: (xs.min + xs.max) / 2.0, cy: (ys.min + ys.max) / 2.0,
            cz: (zs.min + zs.max) / 2.0, nv: lp.vertices.length
          }
        end
      end
      loops
    end

    def self.cluster_loops(loops)
      clusters = []
      loops.each do |lp|
        hc = (lp[:h0] + lp[:h1]) / 2.0
        zc = (lp[:z0] + lp[:z1]) / 2.0
        home = clusters.find do |cl|
          cl[:axis] == lp[:axis] &&
            (cl[:hc] - hc).abs < CLUSTER_TOL && (cl[:zc] - zc).abs < CLUSTER_TOL
        end
        if home
          home[:loops] << lp
        else
          clusters << { axis: lp[:axis], hc: hc, zc: zc, loops: [lp] }
        end
      end
      # primary = largest loop; recompute cluster centre from it
      clusters.each do |cl|
        prim = cl[:loops].max_by { |l| l[:w] * l[:h] }
        cl[:primary] = prim
        cl[:hc] = (prim[:h0] + prim[:h1]) / 2.0
        cl[:zc] = (prim[:z0] + prim[:z1]) / 2.0
      end
      # assembly detection: a cluster whose in-plane extent contains the
      # centres of >=2 sibling clusters is a spanning recess / rough opening
      # around a multi-leaf assembly, not an individually-editable opening.
      clusters.each do |cl|
        prim = cl[:primary]
        span = prim[:h1] - prim[:h0]
        inside = clusters.count do |o|
          next false if o.equal?(cl)
          next false unless o[:axis] == cl[:axis]
          next false unless o[:hc] > prim[:h0] && o[:hc] < prim[:h1]
          next false unless (o[:zc] - cl[:zc]).abs < 1.5
          # Ver LIGHT_MAX_FRAC: un hermano casi tan ancho como el primario es
          # el mismo hueco en otro plano, no una luz dentro de el.
          op = o[:primary]
          span.positive? && (op[:h1] - op[:h0]) < span * LIGHT_MAX_FRAC
        end
        cl[:assembly] = inside >= 2
      end
      clusters
    end

    # Returns [kind, why]. `why` is only set when the honest answer is
    # AMBIGUOUS, so the architect can see WHAT could not be decided instead of
    # a bare label.
    #
    # Sill+head alone cannot separate a door from full-height glazing, and
    # guessing DOOR turned a glazed facade into 21 doors on the test house.
    # Two extra signals settle most cases:
    #   width      — no door leaf is narrower than DOOR_MIN_WIDTH
    #   fills_host — if the opening is nearly as wide as the thing it sits in,
    #                that host is a glazing frame, not a wall with a door in it
    def self.classify(sill, head, width = nil, fills_host = false)
      if sill <= 0.10 && head >= 1.95
        if width && width < DOOR_MIN_WIDTH
          return ['AMBIGUOUS', "runs to the floor but is only #{Util.r(width, 2)}m wide — " \
                               'too narrow to walk through, so probably a fixed full-height light']
        end
        if fills_host
          return ['AMBIGUOUS', 'runs to the floor but nearly fills its host container, so the ' \
                               'host is a glazing frame rather than a wall — could be a glazed ' \
                               'door or a fixed light']
        end
        return ['DOOR', nil]
      end
      return ['WINDOW', nil] if sill > 0.15
      ['AMBIGUOUS', "sill #{Util.r(sill, 2)}m is between the door band (<=0.10m) and the " \
                    'window band (>0.15m)']
    end

    def self.ffl_for(sill_z, ffls)
      below = ffls.select { |z| z <= sill_z + FFL_ABOVE_TOL }
      below.empty? ? ffls.min : below.max
    end

    def self.opening_id(cont, prim, cl)
      format('%d:%.2f,%.2f,%.2f', cont[:pid], prim[:cx], prim[:cy], cl[:zc])
    end

    # Every opening in a container, canonical clustering, no display filter.
    # Shared by list_openings and Edit.find_cluster so the two can never
    # disagree about kind (BUG-05).
    def self.openings_of(cont, ffls)
      host = Util.cont_bbox(cont)
      host_span = host[:size].max
      # the root pseudo-container is the whole model, so the furniture-size
      # heuristic cannot apply to it
      likely_furniture = !cont[:root] && host_span < HOST_MIN_SPAN

      # BUG-22: the wall an opening sits in STANDS ON its floor, so the host's
      # own base is the most reliable finished-floor datum available — better
      # than any global level list, and the very same datum create_opening
      # already uses for `sill`. Before this, list_openings and create_opening
      # disagreed by a whole storey about the same hole.
      #
      # Offered as one more CANDIDATE rather than an override: a container
      # holding two floors' worth of wall has its base on the lower floor only,
      # and there the global list supplies the upper level.
      wall_like = !cont[:root] && host[:size][2] >= 1.8 && host[:size][2] <= 6.0
      cands = wall_like ? (ffls + [host[:min][2]]) : ffls

      cluster_loops(loops_of_container(cont)).map do |cl|
        prim = cl[:primary]
        ffl = ffl_for(prim[:z0], cands)
        sill = prim[:z0] - ffl
        head = prim[:z1] - ffl
        host_w = host[:size][cl[:axis] == 'x' ? 0 : 1]
        fills_host = host_w.positive? && prim[:w] > host_w * FRAME_FILL_FRAC
        kind, why = if cl[:assembly]
                      ['ASSEMBLY', nil]
                    else
                      classify(sill, head, prim[:w], fills_host)
                    end
        notch = cl[:loops].any? { |l| l[:notch] }
        depth = cl[:loops].map { |l| l[:n1] }.max - cl[:loops].map { |l| l[:n0] }.min
        # Cutting a notch through a wall leaves the far side split into plain
        # rectangles rather than a second notched face, so a notch cluster
        # holds one loop and its depth reads 0. That is unmeasured, not thin —
        # fall back to the host's own thickness instead of crying thin_host on
        # a perfectly good door.
        if notch && depth < 0.03
          thin = host[:size][0..1].min
          depth = thin if thin.positive?
        end
        anomalies = []
        anomalies << 'negative_sill' if sill < -0.02      # BUG-15
        anomalies << 'thin_host' if depth < 0.03
        { cluster: cl, kind: kind, why: why, sill: sill, head: head, ffl: ffl,
          depth: depth, likely_furniture: likely_furniture, anomalies: anomalies,
          runs_to_floor: notch,
          id: opening_id(cont, prim, cl), cont: cont }
      end
    end

    def self.list_openings(params)
      model = Sketchup.active_model
      min_w = params.fetch('min_width', 0.5).to_f
      min_h = params.fetch('min_height', 0.5).to_f
      raise 'min_width must be >= 0' if min_w.negative?    # BUG-13
      raise 'min_height must be >= 0' if min_h.negative?
      want_kind = params['kind']
      if want_kind && !%w[DOOR WINDOW AMBIGUOUS ASSEMBLY].include?(want_kind)
        raise "kind must be one of DOOR, WINDOW, AMBIGUOUS, ASSEMBLY (got #{want_kind.inspect})"
      end
      include_furniture = params.fetch('include_furniture', false)
      summary_only = params.fetch('summary', false)
      limit = params.fetch('limit', 60).to_i
      offset = params.fetch('offset', 0).to_i

      conts = Util.containers(model)
      ffls = ffl_candidates(model, conts)

      want_pid = params['container_pid']
      if want_pid && want_pid.to_i != 0
        targets = conts.select { |c| c[:pid] == want_pid.to_i }
        # BUG-12: an unknown pid used to return [] silently, which reads as
        # "this wall has no openings" instead of "you passed a bad id".
        raise "container pid #{want_pid} not found in this model" if targets.empty?
      else
        targets = conts
      end

      all = []
      targets.each { |cont| all.concat(openings_of(cont, ffls)) }

      furniture_excluded = 0
      rows = all.reject do |o|
        drop = !include_furniture && o[:likely_furniture]
        furniture_excluded += 1 if drop
        drop
      end
      rows = rows.select { |o| o[:cluster][:primary][:w] >= min_w && o[:cluster][:primary][:h] >= min_h }
      rows = rows.select { |o| o[:kind] == want_kind } if want_kind
      rows = rows.sort_by { |o| [o[:cluster][:primary][:z0], o[:cluster][:primary][:cx], o[:cluster][:primary][:cy]] }

      counts = Hash.new(0)
      rows.each { |o| counts[o[:kind]] += 1 }
      by_container = Hash.new(0)
      rows.each { |o| by_container[o[:cont][:path]] += 1 }

      result = {
        'total' => rows.length,
        'by_kind' => counts,
        'furniture_excluded' => furniture_excluded,
        'filters' => { 'min_width' => min_w, 'min_height' => min_h,
                       'kind' => want_kind, 'include_furniture' => include_furniture }
      }
      if summary_only
        result['by_container'] = by_container.sort_by { |_, v| -v }.first(25).to_h
        return result
      end

      page = rows[offset, limit] || []
      result['offset'] = offset
      result['returned'] = page.length
      result['openings'] = page.map do |o|
        prim = o[:cluster][:primary]
        h = {
          'id' => o[:id], 'kind' => o[:kind],
          'width' => Util.r(prim[:w], 2), 'height' => Util.r(prim[:h], 2),
          'sill_above_floor' => Util.r(o[:sill], 2),
          'head_above_floor' => Util.r(o[:head], 2),
          'ffl_z' => Util.r(o[:ffl], 2),
          'host_depth' => Util.r(o[:depth], 3),
          'container_pid' => o[:cont][:pid], 'container_path' => o[:cont][:path],
          'shared' => o[:cont][:shared]
        }
        h['anomalies'] = o[:anomalies] unless o[:anomalies].empty?
        h['why'] = o[:why] if o[:why]
        h['likely_furniture'] = true if o[:likely_furniture]
        # Cut down to the wall base rather than punched through it — the shape
        # doors and cased openings actually have.
        h['runs_to_floor'] = true if o[:runs_to_floor]
        h
      end
      result
    end

    # World bbox of any entity (faces and edges included, not just containers).
    def self.entity_world_bbox(e, wtr)
      pts = []
      if e.respond_to?(:vertices)
        e.vertices.each { |v| pts << v.position.transform(wtr) }
      elsif e.respond_to?(:definition)
        bb = e.definition.bounds
        (0..7).each { |i| pts << bb.corner(i).transform(wtr * e.transformation) }
      end
      return nil if pts.empty?
      xs = pts.map(&:x); ys = pts.map(&:y); zs = pts.map(&:z)
      { min: [Util.to_m(xs.min), Util.to_m(ys.min), Util.to_m(zs.min)].map { |v| Util.r(v) },
        max: [Util.to_m(xs.max), Util.to_m(ys.max), Util.to_m(zs.max)].map { |v| Util.r(v) },
        size: [Util.to_m(xs.max - xs.min), Util.to_m(ys.max - ys.min),
               Util.to_m(zs.max - zs.min)].map { |v| Util.r(v) } }
    end

    # Find ANY entity by pid — faces and edges included, at root or nested.
    # Returns {entity:, transform:(world of its owner), owner:} or nil.
    def self.find_any_entity(model, pid, conts = nil)
      model.entities.each do |e|
        if e.respond_to?(:persistent_id) && e.persistent_id == pid
          return { entity: e, transform: Geom::Transformation.new, owner: nil }
        end
      end
      (conts || Util.containers(model)).each do |c|
        Util.ents_of(c).each do |e|
          if e.respond_to?(:persistent_id) && e.persistent_id == pid
            return { entity: e, transform: c[:transform], owner: c }
          end
        end
      end
      nil
    end

    # Which container owns this entity, and with what world transform?
    # Loose entities drawn at the model root have no owning container.
    def self.owner_of(model, entity, conts = nil)
      conts ||= Util.containers(model)
      conts.find { |c| Util.ents_of(c).include?(entity) }
    end

    # get_selection is the bridge between "this thing I clicked" and every
    # editing tool. Selecting a window in SketchUp gives you loose Faces, and
    # the edit tools take container pids and opening ids — so without this
    # resolution step, "resize the window I selected" can never work.
    def self.get_selection(params)
      model = Sketchup.active_model
      sel = model.selection
      conts = Util.containers(model)
      ffls = ffl_candidates(model, conts)
      want_openings = params.fetch('resolve_openings', true)

      items = []
      union = nil
      sel.to_a.first(40).each do |e|
        owner = (e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)) ? nil : owner_of(model, e, conts)
        wtr = owner ? owner[:transform] : Geom::Transformation.new
        bb = entity_world_bbox(e, wtr)
        h = { 'type' => e.class.name.split('::').last }
        h['pid'] = e.persistent_id if e.respond_to?(:persistent_id)
        h['name'] = e.name if e.respond_to?(:name) && !e.name.to_s.empty?
        if e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
          c = conts.find { |x| x[:pid] == e.persistent_id }
          h['container_pid'] = e.persistent_id
          h['container_path'] = c ? c[:path] : nil
          h['shared'] = c ? c[:shared] : nil
          h['defn'] = e.definition.name
        elsif owner
          h['container_pid'] = owner[:pid]
          h['container_path'] = owner[:path]
          h['shared'] = owner[:shared]
        else
          h['container_pid'] = nil
          h['note'] = 'loose geometry at model root — not inside any group or component'
        end
        if bb
          h['min'] = bb[:min]; h['size'] = bb[:size]
          union = union ? [[union[0], bb[:min]].transpose.map(&:min),
                           [union[1], bb[:max]].transpose.map(&:max)]
                        : [bb[:min], bb[:max]]
        end
        items << h
      end

      out = { 'count' => sel.count, 'items' => items }
      return out unless want_openings && union

      # Which openings sit in or next to what the user picked? This is what
      # turns a click into something resize_opening / merge_openings can take.
      pad = 0.6
      near = []
      conts.each do |c|
        cb = Util.cont_bbox(c)
        next if cb[:max][0] < union[0][0] - pad || cb[:min][0] > union[1][0] + pad
        next if cb[:max][1] < union[0][1] - pad || cb[:min][1] > union[1][1] + pad
        next if cb[:max][2] < union[0][2] - pad || cb[:min][2] > union[1][2] + pad
        openings_of(c, ffls).each do |o|
          p = o[:cluster][:primary]
          next if p[:w] < 0.15 || p[:h] < 0.15
          cx = p[:cx]; cy = p[:cy]; cz = o[:cluster][:zc]
          next if cx < union[0][0] - pad || cx > union[1][0] + pad
          next if cy < union[0][1] - pad || cy > union[1][1] + pad
          next if cz < union[0][2] - pad || cz > union[1][2] + pad
          near << { 'id' => o[:id], 'kind' => o[:kind],
                    'width' => Util.r(p[:w], 2), 'height' => Util.r(p[:h], 2),
                    'sill_above_floor' => Util.r(p[:z0] - o[:ffl], 2),
                    'container_pid' => o[:cont][:pid], 'shared' => o[:cont][:shared],
                    'centre' => [Util.r(cx, 2), Util.r(cy, 2), Util.r(cz, 2)] }
        end
      end
      near.sort_by! { |n| [n['centre'][0], n['centre'][1], n['centre'][2]] }
      out['selection_bounds'] = { 'min' => union[0], 'max' => union[1] }
      out['nearby_openings'] = near.first(20)
      out['hint'] = if near.empty?
                      'no openings near this selection'
                    else
                      "#{near.length} opening(s) next to the selection — these ids work " \
                      'with resize_opening and merge_openings'
                    end
      out
    end

    # --- camera / selection helpers (DESIGN-03) ---------------------------
    # Finding one window took a non-expert user six orbit-and-click attempts;
    # groups are unnamed so the Outliner search is useless. Pointing the
    # camera at the thing turns "guess and verify" into "I'll show you".

    def self.locate(params)
      model = Sketchup.active_model
      pid = params['pid']
      opening_id = params['opening_id']
      select = params.fetch('select', true)
      zoom = params.fetch('zoom', true)
      view = model.active_view

      # A room, a garden or a terrace is a REGION, not an entity — there is
      # nothing to select, but flying the camera there is exactly as useful.
      # Survey resolves those to a point; without this branch "show me the back
      # garden" would have no answer at all.
      if params['point'].is_a?(Array)
        px, py, pz = params['point'].map(&:to_f)
        eye = [px + 9.0, py - 9.0, pz + 7.0]
        view.camera.set(
          Geom::Point3d.new(Util.to_in(eye[0]), Util.to_in(eye[1]), Util.to_in(eye[2])),
          Geom::Point3d.new(Util.to_in(px), Util.to_in(py), Util.to_in(pz)),
          Geom::Vector3d.new(0, 0, 1)
        )
        model.selection.clear if select
        view.refresh
        return { 'located' => params.fetch('label', 'point'),
                 'centre' => [Util.r(px), Util.r(py), Util.r(pz)],
                 'selected' => false, 'zoomed' => true,
                 'note' => 'this is an area, not an object, so nothing is selected — ' \
                           'the camera is looking at the middle of it' }
      end

      if opening_id && !opening_id.to_s.empty?
        cpid, centre = opening_id.to_s.split(':', 2)
        raise "bad opening_id #{opening_id.inspect} (want 'pid:x,y,z')" unless centre
        cx, cy, cz = centre.split(',').map(&:to_f)
        cont = Util.find_container(model, cpid.to_i)
        raise "container pid #{cpid} not found" unless cont
        entity = cont[:entity]

        # Look at the opening square-on from OUTSIDE the wall. The wall's
        # normal axis is whichever horizontal axis the opening does not run
        # along; "outside" is the side away from the container's centre.
        conts = Util.containers(model)
        ffls = ffl_candidates(model, conts)
        near = openings_of(cont, ffls).min_by do |o|
          p = o[:cluster][:primary]
          (p[:cx] - cx)**2 + (p[:cy] - cy)**2 + (o[:cluster][:zc] - cz)**2
        end
        axis = near ? near[:cluster][:axis] : 'x'
        size = near ? [near[:cluster][:primary][:w], near[:cluster][:primary][:h]].max : 1.5
        # Util.cont_bbox, not world_bbox: an opening cut into LOOSE geometry
        # is hosted by the model root, whose :entity is nil. world_bbox calls
        # entity.definition and dies with "undefined method 'definition' for
        # nil" - which is exactly what a real model made entirely of loose
        # faces produced, so locate was unusable on the whole file.
        host = Util.cont_bbox(cont)
        host_centre = [(host[:min][0] + host[:max][0]) / 2.0,
                       (host[:min][1] + host[:max][1]) / 2.0]
        dist = [3.0, size * 2.4].max
        eye = [cx, cy, cz]
        if axis == 'x' # opening runs along X, so the wall faces +/- Y
          eye[1] += cy >= host_centre[1] ? dist : -dist
        else           # runs along Y, wall faces +/- X
          eye[0] += cx >= host_centre[0] ? dist : -dist
        end
        eye[2] += size * 0.15
        view.camera.set(
          Geom::Point3d.new(Util.to_in(eye[0]), Util.to_in(eye[1]), Util.to_in(eye[2])),
          Geom::Point3d.new(Util.to_in(cx), Util.to_in(cy), Util.to_in(cz)),
          Geom::Vector3d.new(0, 0, 1)
        ) if zoom
        centre_m = [cx, cy, cz]
        label = "opening #{opening_id} (#{near ? near[:kind] : '?'})"
      elsif pid && pid.to_i != 0
        cont = Util.find_container(model, pid.to_i)
        unless cont
          # A pid may name a Face or Edge, not a container — that is what a
          # user's SketchUp selection actually consists of, so accept it.
          loose = find_any_entity(model, pid.to_i)
          raise "pid #{pid} not found in this model" unless loose
          entity = loose[:entity]
          bb = entity_world_bbox(entity, loose[:transform])
          raise "pid #{pid} has no geometry to look at" unless bb
          centre_m = [(bb[:min][0] + bb[:max][0]) / 2.0,
                      (bb[:min][1] + bb[:max][1]) / 2.0,
                      (bb[:min][2] + bb[:max][2]) / 2.0]
          view.zoom([entity]) if zoom
          if select
            model.selection.clear
            model.selection.add(entity)
          end
          view.refresh
          return { 'located' => "#{entity.class.name.split('::').last} pid #{pid}" \
                                "#{loose[:owner] ? " inside #{loose[:owner][:path]}" : ' (loose at model root)'}",
                   'centre' => centre_m.map { |v| Util.r(v) },
                   'container_pid' => loose[:owner] ? loose[:owner][:pid] : nil,
                   'selected' => select, 'zoomed' => zoom,
                   'note' => 'this is raw geometry, not a container — use get_selection ' \
                             'to find the opening ids near it' }
        end
        entity = cont[:entity]
        bb = Util.cont_bbox(cont)
        centre_m = [(bb[:min][0] + bb[:max][0]) / 2.0,
                    (bb[:min][1] + bb[:max][1]) / 2.0,
                    (bb[:min][2] + bb[:max][2]) / 2.0]
        # View#zoom takes entities or a Selection — never a BoundingBox.
        # The model root has no entity to zoom to; frame its bounds instead.
        if zoom
          entity ? view.zoom([entity]) : view.zoom_extents
        end
        label = "#{cont[:path]} (pid #{cont[:pid]})"
      else
        raise 'pass either pid or opening_id'
      end

      if select && entity
        model.selection.clear
        model.selection.add(entity)
      elsif select
        # Nothing selectable: the host is loose geometry at the model root.
        # Say so rather than silently leaving the previous selection on
        # screen, which reads as "it selected the wrong thing".
        model.selection.clear
      end
      view.refresh

      { 'located' => label,
        'centre' => centre_m.map { |v| Util.r(v) },
        'selected' => select && !entity.nil?,
        'zoomed' => zoom,
        'note' => 'camera moved in SketchUp — ask the user to confirm this is the ' \
                  'element they meant before editing it' }
    end
  end
end
