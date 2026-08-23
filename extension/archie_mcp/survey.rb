# The semantic layer — Archie's understanding of the building, derived once and
# WRITTEN INTO THE MODEL so it survives, travels with the .skp, and is the same
# answer for every tool that asks.
#
# Why this exists (the bug class it retires):
#
# Until now every tool re-derived the building from raw geometry on each call,
# with its own thresholds. list_openings said WINDOW while resize_opening said
# ASSEMBLY (BUG-05); get_model_info listed a slab set_slab_thickness could not
# find (BUG-07); four separate call sites each computed finished-floor levels
# and disagreed about the same hole. Patching each pair of tools that disagree
# is endless. There has to be ONE derivation that everything reads.
#
# What it produces, in the architect's vocabulary rather than in pids:
#
#   levels        PB / N1 / Azotea, not seven raw z-heights
#   rooms         enclosed spaces, from a plan flood-fill (see grid.rb)
#   elements      walls (exterior vs interior), slabs, balconies, openings
#   outdoor       jardin trasero / patio lateral / acceso frontal
#   slugs         BALC-N1-01, VENT-PB-03 — stable names everyone can say
#
# The slug is the whole point. A pid changes meaning when geometry is
# uniquified; a positional opening id changes when the opening moves. A slug is
# issued once, stored on the entity, re-matched on re-survey, and understood
# equally by Claude, by Carlos, and by the architect reading his own Outliner.
require 'json'
require_relative 'util'
require_relative 'grid'
require_relative 'introspect'
require_relative 'versioning'

module Archie
  module Survey
    SCHEMA = 1
    EDICT  = 'archie'.freeze        # per-entity attribute dictionary
    MDICT  = 'archie_survey'.freeze # model-level attribute dictionary

    # A wall: tall enough to be a storey, thin in plan, long enough to matter.
    # Same envelope Introspect.floor_levels uses to find floors, kept in step
    # deliberately — if these ever diverge, levels and walls disagree.
    WALL_MIN_H     = 1.8
    WALL_MAX_H     = 6.0
    WALL_MAX_THICK = 0.6
    WALL_MIN_RUN   = 0.6

    # Detected floor levels within this of each other are one human storey.
    # The test house has PB at 0.00, 0.32 and 0.62 — three raw levels, one
    # ground floor with interior steps. Report seven storeys and "el segundo
    # piso" points confidently at the wrong place.
    LEVEL_MERGE = 1.5
    # Share of the strongest level's wall run a level needs to count as a
    # storey rather than a kerb, plinth or planter edge.
    STOREY_MIN_SHARE = 0.15
    # How far above a level a wall's base may sit and still belong to it.
    LEVEL_GRAB  = 0.45

    # How far a slab may sit from the storey above and still be a balcony
    # hanging off it rather than a separate platform out on the site.
    BALCONY_REACH    = 2.0  # m
    # Kinds that ACCOUNT for horizontal surface. Coverage credits a height
    # band only if one of these sits at it - which is what stops a detected
    # level from masking the fact that nothing actually represents its floor.
    HORIZONTAL_KINDS = %w[FLOOR_SLAB ROOF_SLAB BALCONY TERRACE
                          SITE FLOOR_PLATE ROOF_PLATE DECK].freeze
    # Un cuarto es un espacio con algo ENCIMA. Sin esta prueba, en una casa
    # de ladera los cortes de talud forman un contorno cerrado alrededor de
    # todo el predio, el flood-fill no puede salir, y el jardin entero se
    # reporta como un cuarto: 426.2 m2 en un modelo cuya casa mide 13 x 8.5.
    #
    # La misma regla, al reves, PRODUCE las areas exteriores que faltaban: lo
    # que esta cercado pero descubierto es patio, no habitacion.
    ROOM_MIN_COVER   = 0.5
    CEILING_MIN_RISE = 1.5  # m, un techo esta al menos asi de alto
    ROOM_MIN_AREA    = 1.5  # m2 — below this it is a duct or a modelling scrap
    OUTDOOR_MIN_AREA = 4.0  # m2
    SITE_MIN_AREA    = 20.0 # m2 — a slab this big at ground level is terrain

    KIND_ES = {
      'DOOR' => 'puerta acceso',
      'WINDOW' => 'ventana',
      'GLAZING' => 'cancel vidrio ventanal',
      # B2: "la ventana mas grande" devolvia 1.5 m2 porque los 32 ASSEMBLY
      # quedaban fuera del vocabulario — y ahi viven TODOS los panos grandes,
      # incluido el de 12.60 x 2.10. Un conjunto es una ventana para quien
      # pregunta; que sea multi-hoja es un detalle de como se edita.
      'ASSEMBLY' => 'ventana ventanal cancel vano pano conjunto',
      'EXTERIOR_WALL' => 'muro exterior fachada',
      'INTERIOR_WALL' => 'muro interior divisorio',
      'FLOOR_SLAB' => 'losa piso entrepiso',
      'ROOF_SLAB' => 'losa azotea techo cubierta',
      'BALCONY' => 'balcon volado',
      'TERRACE' => 'terraza',
      'ROOM' => 'espacio cuarto habitacion recamara area',
      'SITE' => 'terreno predio lote suelo',
      'FLOOR_PLATE' => 'piso plancha firme losa',
      'ROOF_PLATE' => 'techo cubierta azotea',
      'DECK' => 'deck plataforma explanada',
      'OUTDOOR' => 'jardin patio exterior area'
    }.freeze

    # --- text handling ------------------------------------------------------
    # BUG-11 was the Python half of this. The Ruby half needs it too: an
    # architect types "recamara", the model says "RECÁMARA", and Ruby has no
    # unicodedata. A transliteration table for Spanish is all that is needed.
    FOLD = {
      'á' => 'a', 'é' => 'e', 'í' => 'i', 'ó' => 'o', 'ú' => 'u', 'ü' => 'u',
      'ñ' => 'n', 'Á' => 'a', 'É' => 'e', 'Í' => 'i', 'Ó' => 'o', 'Ú' => 'u',
      'Ü' => 'u', 'Ñ' => 'n'
    }.freeze

    def self.fold(str)
      s = str.to_s.downcase
      s = s.gsub(/[áéíóúüñÁÉÍÓÚÜÑ]/) { |c| FOLD[c] || c }
      s.gsub(/[^a-z0-9 ]+/, ' ').squeeze(' ').strip
    end

    # Group names SketchUp invents carry no meaning and must never be adopted
    # as a room name or left in place of a real one.
    GENERIC = /\A(group|component|componente|grupo|instance|layer0|untagged|
                  sin\s*etiqueta|capa0)[#\s_-]*\d*\z/xi

    def self.generic_name?(name)
      n = name.to_s.strip
      n.empty? || !(n =~ GENERIC).nil?
    end

    # --- levels -------------------------------------------------------------
    # Raw detected z-heights -> human storeys. Ground floor is the level
    # nearest z=0 that carries real wall run; everything above is N1, N2...;
    # the topmost level is the roof terrace when almost nothing stands on it.
    def self.human_levels(model, conts)
      detail = Introspect.floor_levels_detail(model, conts)
      return [] if detail.empty?

      clusters = []
      detail.sort_by { |d| d[:z] }.each do |d|
        if clusters.empty? || (d[:z] - clusters.last[:zs].last) > LEVEL_MERGE
          clusters << { zs: [d[:z]], run: d[:run] }
        else
          clusters.last[:zs] << d[:z]
          clusters.last[:run] += d[:run]
        end
      end

      # A storey is a level people stand on, which means it carries a real
      # share of the building's walls. A low plinth, a garden kerb or a
      # planter edge produces a legitimate FFL candidate but is not a floor —
      # and if one is admitted as a storey it steals the name "Planta Baja"
      # and demotes the actual ground floor to "Nivel 1", which shifts every
      # storey name the user says by one. Judged RELATIVE to the strongest
      # level, so it scales from a casita to a tower instead of being a
      # metre threshold fitted to one model.
      # Only BELOW the main floors, though. A weak level above them is a roof
      # terrace or a parapet — a real place, and the one the Azotea rule below
      # exists to name. A weak level beneath them is site furniture. Dropping
      # weak levels regardless of height threw the Azotea away too.
      strongest = clusters.max_by { |c| c[:run] }
      floor_z = strongest[:zs].first
      minor, clusters = clusters.partition do |c|
        c[:run] < strongest[:run] * STOREY_MIN_SHARE && c[:zs].first < floor_z
      end
      return [] if clusters.empty?

      ground = clusters.each_with_index.min_by { |c, _| c[:zs].first.abs }[1]
      clusters.each_with_index.map do |c, i|
        idx = i - ground
        id = if idx.negative? then "S#{-idx}"   # sótano / basement
             elsif idx.zero? then 'PB'
             else "N#{idx}"
             end
        name = if idx.negative? then "Sótano #{-idx}"
               elsif idx.zero? then 'Planta Baja'
               else "Nivel #{idx}"
               end
        { 'id' => id, 'name' => name,
          'ffl' => Util.r(c[:zs].first),
          'ffl_variants' => c[:zs].map { |z| Util.r(z) },
          'wall_run_m' => Util.r(c[:run], 1) }
      end.tap do |levels|
        # Never silently omit. A level that was considered and rejected is
        # still something the architect may ask about, so it rides along.
        unless minor.empty?
          levels.first['minor_levels'] = minor.map do |c|
            { 'z' => Util.r(c[:zs].first), 'wall_run_m' => Util.r(c[:run], 1) }
          end
        end
        # The top storey with almost no wall standing on it is the roof, not a
        # floor people occupy. Naming it Azotea is what lets "en la azotea"
        # resolve at all.
        top = levels.last
        next unless top && levels.length > 1
        if top['wall_run_m'] < (levels[-2]['wall_run_m'] * 0.35)
          top['id'] = 'AZ'
          top['name'] = 'Azotea'
        end
      end
    end

    def self.level_for(z, levels)
      best = nil
      levels.each do |l|
        next if z < l['ffl'] - LEVEL_GRAB
        best = l if best.nil? || l['ffl'] > best['ffl']
      end
      best || levels.first
    end

    # --- walls in plan ------------------------------------------------------
    # Everything that acts as a barrier at a given level, as plan geometry the
    # grid can rasterise. Two sources, because real models use both:
    #
    #   containers  — the way CASA CUMBRES is modelled (groups per wall)
    #   loose faces — the way modern-house.skp is modelled (658 faces at the
    #                 model root, invisible to any container-only walker)
    #
    # A face-modelled wall has zero thickness; mark_segment pads it to one cell
    # so it still seals a room.
    # World bboxes, computed once per survey.
    #
    # wall_barriers walks every container per LEVEL and room naming walks every
    # container per ROOM, so on a 6275-container house the same boxes were
    # being rebuilt tens of thousands of times, each one eight point
    # transforms. Nothing about a container's box changes during a survey - it
    # is a read-only pass - so it is computed once and looked up thereafter.
    def self.bbox_cache(conts)
      cache = {}
      conts.each do |c|
        next if c[:root]
        cache[c[:pid]] = Util.world_bbox(c[:entity], c[:transform])
      end
      cache
    end

    def self.wall_barriers(model, conts, level, boxes = nil)
      ffl = level['ffl']
      mid = ffl + 1.0 # chest height: a barrier must exist here to be a wall
      out = []

      conts.each do |c|
        next if c[:root]
        bb = boxes ? boxes[c[:pid]] : Util.world_bbox(c[:entity], c[:transform])
        next unless bb
        dx, dy, dz = bb[:size]
        next unless dz >= WALL_MIN_H && dz <= WALL_MAX_H
        next unless [dx, dy].min <= WALL_MAX_THICK
        next unless [dx, dy].max >= WALL_MIN_RUN
        next unless bb[:min][2] <= mid && bb[:max][2] >= mid
        next unless (bb[:min][2] - ffl).abs <= LEVEL_GRAB
        out << { kind: :rect, pid: c[:pid], cont: c,
                 rect: [bb[:min][0], bb[:min][1], bb[:max][0], bb[:max][1]],
                 thickness: [dx, dy].min }
      end

      model.entities.grep(Sketchup::Face).each do |f|
        n = f.normal
        next if n.z.abs > 0.35 # not vertical -> not a barrier
        xs = []; ys = []; zs = []
        f.vertices.each do |v|
          p = v.position
          xs << Util.to_m(p.x); ys << Util.to_m(p.y); zs << Util.to_m(p.z)
        end
        next unless zs.min <= mid && zs.max >= mid
        next unless (zs.min - ffl).abs <= LEVEL_GRAB
        run = Math.sqrt(((xs.max - xs.min)**2) + ((ys.max - ys.min)**2))
        next if run < WALL_MIN_RUN
        out << { kind: :segment, pid: f.persistent_id, cont: nil,
                 seg: [xs.min, ys.min, xs.max, ys.max],
                 rect: [xs.min, ys.min, xs.max, ys.max], thickness: 0.0 }
      end
      out
    end

    def self.barriers_bounds(barriers)
      xs = barriers.flat_map { |b| [b[:rect][0], b[:rect][2]] }
      ys = barriers.flat_map { |b| [b[:rect][1], b[:rect][3]] }
      [xs.min, ys.min, xs.max, ys.max]
    end

    # Superficies horizontales que hacen de techo para un nivel dado.
    def self.ceiling_rects(surfaces, slab_list, level)
      floor_z = level['ffl'].to_f + CEILING_MIN_RISE
      rects = surfaces.select { |sf| sf['z'].to_f > floor_z }
                      .map { |sf| [sf['x_min'], sf['y_min'], sf['x_max'], sf['y_max']] }
      rects + slab_list.select { |sl| sl['x_min'] && sl['z_bottom'].to_f > floor_z }
                       .map { |sl| [sl['x_min'], sl['y_min'], sl['x_max'], sl['y_max']] }
    end

    # Que fraccion del recinto tiene techo. Se muestrea: en un recinto de
    # decenas de miles de celdas, doscientas puntos bastan para decidir si
    # esta cubierto o a cielo abierto, y recorrerlas todas costaba segundos.
    def self.covered_fraction(room, raster, ceilings)
      cells = room['cells']
      return 0.0 if cells.nil? || cells.empty? || ceilings.empty?
      step = [cells.length / 200, 1].max
      sample = cells.each_slice(step).map(&:first)
      hit = sample.count do |(ix, iy)|
        px, py = raster.centre_of(ix, iy)
        ceilings.any? { |r| px >= r[0] && px <= r[2] && py >= r[1] && py <= r[3] }
      end
      hit.to_f / sample.length
    end

    # --- the per-level pass -------------------------------------------------
    # One raster, one flood, and rooms + exterior/interior walls + footprint
    # all come out of it. See grid.rb for why the flood is 4-connected and why
    # cells are marked by overlap.
    def self.survey_level(model, conts, level, boxes = nil)
      barriers = wall_barriers(model, conts, level, boxes)
      return { 'rooms' => [], 'walls' => [], 'footprint' => nil,
               'note' => 'no wall-like geometry found at this level' } if barriers.empty?

      bounds = barriers_bounds(barriers)
      cell = Grid.cell_size_for(bounds[2] - bounds[0], bounds[3] - bounds[1])
      r = Grid::Raster.new(bounds, cell)
      barriers.each do |b|
        if b[:kind] == :segment
          r.mark_segment(b[:seg][0], b[:seg][1], b[:seg][2], b[:seg][3], b[:thickness])
        else
          r.mark_rect(b[:rect][0], b[:rect][1], b[:rect][2], b[:rect][3])
        end
      end
      r.flood_outside!

      rooms = r.components(Grid::EMPTY, ROOM_MIN_AREA).map do |c|
        ip = r.inner_point(c[:cells])
        { 'area_m2' => Util.r(c[:area], 1),
          'bbox' => c[:bbox].map { |v| Util.r(v, 2) },
          'point' => (ip ? [Util.r(ip[:point][0], 2), Util.r(ip[:point][1], 2)] : nil),
          'clearance_m' => (ip ? Util.r(ip[:clearance], 2) : nil),
          'cells' => c[:cells] }
      end

      walls = barriers.map do |b|
        ext = r.touches_outside?(b[:rect][0], b[:rect][1], b[:rect][2], b[:rect][3])
        { 'pid' => b[:pid], 'kind' => ext ? 'EXTERIOR_WALL' : 'INTERIOR_WALL',
          'rect' => b[:rect].map { |v| Util.r(v, 2) },
          'thickness' => Util.r(b[:thickness], 3),
          'loose' => b[:cont].nil? }
      end

      { 'rooms' => rooms, 'walls' => walls, 'raster' => r,
        'footprint' => bounds.map { |v| Util.r(v, 2) } }
    end

    # Adopt a room name the architect already wrote, when there is one. Reading
    # a tag called "RECAMARA 1" is an order of magnitude cheaper and more
    # accurate than inferring room use from geometry, and real project files
    # very often carry them.
    # Fraction of the room a container must cover in plan before its name is
    # allowed to name the room. Without this, whatever object happens to sit
    # in the middle of the space wins the vote: the first live run adopted
    # "Door Architrave#1" for a bedroom and "RPS_lamp_glow" for a lounge. A
    # lamp is in the room; it is not the room.
    NAME_COVERAGE = 0.4
    NAME_MIN_AREA = 3.0 # m2

    # A name is only adopted if it actually NAMES A ROOM.
    #
    # Size alone is not enough: the live run adopted "RPS_lamp_glow" for a
    # lounge because a glow volume really does fill the room. Downloaded models
    # are full of product names on big objects, and a confidently wrong room
    # name is worse than no name — the geometric slug (ESP-N1-01) is honest,
    # a lamp masquerading as a bedroom is not.
    #
    # A whitelist fails safe: an unrecognised name leaves the room geometric
    # rather than mislabelled, and adding vocabulary is a one-line change once
    # we see how Omar and his colleagues actually label their files.
    ROOM_WORDS = %w[
      recamara recamaras dormitorio habitacion cuarto alcoba
      sala salon estancia estar comedor cocina cocineta antecomedor
      bano banos medio wc sanitario vestidor closet clset walkin
      estudio despacho oficina biblioteca sala_tv
      cochera garage garaje estacionamiento
      patio terraza balcon jardin roofgarden azotea
      lavado lavanderia servicio bodega almacen despensa alacena
      pasillo vestibulo recibidor hall distribuidor escalera cubo
      family playroom gimnasio alberca
      bedroom bathroom kitchen living dining lounge office study
      garage utility laundry pantry hallway corridor entry foyer
      master guest suite closet nursery
    ].freeze

    # Does this text name a room? Matched on folded WORDS so "RECÁMARA 1"
    # counts and "RPS_lamp_glow" does not.
    def self.room_word?(text)
      toks = fold(text).split(' ')
      toks.any? { |t| ROOM_WORDS.include?(t) }
    end

    def self.room_name_from_model(model, conts, room, level, boxes = nil)
      x0, y0, x1, y1 = room['bbox']
      zlo = level['ffl'] - 0.2
      zhi = level['ffl'] + 3.2
      room_area = room['area_m2'].to_f
      tags = Hash.new(0.0)
      names = Hash.new(0.0)

      conts.each do |c|
        next if c[:root]
        bb = boxes ? boxes[c[:pid]] : Util.world_bbox(c[:entity], c[:transform])
        next unless bb
        cx = (bb[:min][0] + bb[:max][0]) / 2.0
        cy = (bb[:min][1] + bb[:max][1]) / 2.0
        cz = (bb[:min][2] + bb[:max][2]) / 2.0
        next unless cx >= x0 && cx <= x1 && cy >= y0 && cy <= y1
        next unless cz >= zlo && cz <= zhi

        # A tag/layer is a classification the architect applied on purpose, so
        # it is trusted regardless of the object's size — that is exactly the
        # "read the names instead of inferring the geometry" shortcut real
        # project files hand us. A group NAME only counts when the group is
        # big enough to plausibly BE the space.
        tag = begin
          c[:entity].layer.name.to_s
        rescue StandardError
          ''
        end
        tags[tag.strip] += 1 if !generic_name?(tag) && room_word?(tag)

        plan = (bb[:max][0] - bb[:min][0]) * (bb[:max][1] - bb[:min][1])
        next if plan < NAME_MIN_AREA
        next if room_area.positive? && plan < room_area * NAME_COVERAGE
        [c[:entity].name.to_s, c[:defn_name].to_s].each do |cand|
          next if generic_name?(cand) || !room_word?(cand)
          names[cand.strip] += plan
        end
      end

      return tags.max_by { |_, v| v }[0] unless tags.empty?
      return nil if names.empty?
      names.max_by { |_, v| v }[0]
    end

    # --- orientation --------------------------------------------------------
    # Not derivable from geometry alone, so: propose, let the user confirm, and
    # persist the answer in the model. The proposal is the widest ground-floor
    # door in an exterior wall — the front door, in other words.
    def self.propose_orientation(model, conts, levels, per_level)
      ground = levels.find { |l| l['id'] == 'PB' } || levels.first
      return nil unless ground
      ffls = Introspect.ffl_candidates(model, conts)
      lvl = per_level[ground['id']]
      ext_pids = lvl ? lvl['walls'].select { |w| w['kind'] == 'EXTERIOR_WALL' }
                          .map { |w| w['pid'] }.to_a : []
      # A door is the best evidence of a street frontage, but plenty of houses
      # have none that Archie will classify as one — this test model is fully
      # glazed and produced zero DOORs, so a door-only search fell through to a
      # silent default. Rank instead: prefer a real door, then anything else
      # reaching the floor (a sliding unit is still a way in), then the widest
      # opening. Whatever wins, the answer is still only PROPOSED.
      best = nil
      conts.each do |c|
        next unless ext_pids.include?(c[:pid])
        Introspect.openings_of(c, ffls).each do |o|
          p = o[:cluster][:primary]
          next if (o[:cluster][:zc] - ground['ffl']) > 3.5
          next if p[:w] < 0.7
          rank = if o[:kind] == 'DOOR' then 2
                 elsif o[:sill] <= 0.15 then 1
                 else 0
                 end
          cand = { o: o, cont: c, w: p[:w], rank: rank, kind: o[:kind] }
          # Array defines <=> but NOT >, so compare the spaceship result.
          better = best && (([rank, p[:w]] <=> [best[:rank], best[:w]]) == 1)
          best = cand if best.nil? || better
        end
      end
      return nil unless best
      how = case best[:rank]
            when 2 then 'widest ground-floor door in an exterior wall'
            when 1 then "widest floor-level opening in an exterior wall " \
                        "(a #{best[:kind]}; no opening classified as a DOOR)"
            else "widest ground-floor opening in an exterior wall " \
                 "(a #{best[:kind]}; nothing reaches the floor)"
            end
      # The wall's outward direction: the opening runs along one horizontal
      # axis, so the wall faces the other; outward is away from the building.
      fp = per_level[ground['id']]['footprint']
      cx = (fp[0] + fp[2]) / 2.0
      cy = (fp[1] + fp[3]) / 2.0
      p = best[:o][:cluster][:primary]
      axis = best[:o][:cluster][:axis]
      front = if axis == 'x'
                p[:cy] >= cy ? '+Y' : '-Y'
              else
                p[:cx] >= cx ? '+X' : '-X'
              end
      { 'front_axis' => front, 'confidence' => 'proposed',
        'from' => "#{how}, #{Util.r(best[:w], 2)}m wide",
        'confirm' => 'ask the user whether this really is the street frontage, ' \
                     'then call survey_model(front_axis: ...) to fix it' }
    end

    # A plane of loose horizontal faces, placed in the building.
    #
    # Height decides it, because that is what an architect uses: at a storey's
    # floor level it is that storey's floor; below the lowest storey and
    # reaching past the building it is the site; well above the top storey it
    # is roof. Anything else outdoors at storey level is a deck or terrace.
    # Nada DENTRO de un edificio abarca el predio entero. Un plano horizontal
    # que ocupa casi toda la planta del modelo es el terreno, aunque un nivel
    # coincida con su altura — y en una casa de ladera coincide, porque los
    # cortes de talud cuentan como "muros parados en un piso" y fabrican un
    # nivel a la cota del terreno.
    #
    # Esto es lo que hacia que el terreno de hill-house (431.7 m2, el 100% del
    # predio) se reportara como FLOOR_PLATE: de ahi salia la planta PB a -0.9,
    # el "cuarto" de 426 m2 apoyado en el, y la ausencia de jardin — porque el
    # jardin ya estaba contado como piso.
    SITE_SPAN_FRAC = 0.85

    def self.classify_surface(surf, levels, footprint, model_area = nil)
      z = surf['z'].to_f
      if model_area && model_area.positive?
        span = (surf['x_max'] - surf['x_min']) * (surf['y_max'] - surf['y_min'])
        if span >= model_area * SITE_SPAN_FRAC && z <= levels.last['ffl'].to_f + 0.5
          return ['SITE', level_for(z, levels)]
        end
      end
      lowest = levels.first['ffl'].to_f
      highest = levels.last['ffl'].to_f

      lvl = levels.find { |l| (l['ffl'].to_f - z).abs <= 0.35 }
      outside = footprint &&
                (surf['x_min'] < footprint[0] - 1.0 || surf['x_max'] > footprint[2] + 1.0 ||
                 surf['y_min'] < footprint[1] - 1.0 || surf['y_max'] > footprint[3] + 1.0)

      if z > highest + 1.5
        ['ROOF_PLATE', levels.last]
      elsif lvl
        # A plane at floor level that sprawls well past the building is ground
        # the house sits on, not the house's floor.
        if outside && surf['area_m2'].to_f > 2.5 * built_area(footprint)
          ['SITE', lvl]
        else
          ['FLOOR_PLATE', lvl]
        end
      elsif z <= lowest + 0.35
        outside ? ['SITE', levels.first] : ['DECK', levels.first]
      else
        ['DECK', level_for(z, levels)]
      end
    end

    def self.built_area(footprint)
      return 1.0 unless footprint
      a = (footprint[2] - footprint[0]) * (footprint[3] - footprint[1])
      a.positive? ? a : 1.0
    end

    # --- site & outdoor areas ----------------------------------------------
    def self.outdoor_areas(_model, _conts, footprint, front_axis, site = [])
      site = site.select { |s| s['area_m2'].to_f >= SITE_MIN_AREA }
      return { 'site_area_m2' => 0, 'areas' => [] } if site.empty? || footprint.nil?

      xs = site.flat_map { |s| [s['x_min'], s['x_max']] }.compact
      ys = site.flat_map { |s| [s['y_min'], s['y_max']] }.compact
      return { 'site_area_m2' => 0, 'areas' => [] } if xs.empty?

      bounds = [[xs.min, footprint[0]].min, [ys.min, footprint[1]].min,
                [xs.max, footprint[2]].max, [ys.max, footprint[3]].max]
      cell = Grid.cell_size_for(bounds[2] - bounds[0], bounds[3] - bounds[1], 0.25)
      r = Grid::Raster.new(bounds, cell, 1)
      site.each { |s| r.mark_rect(s['x_min'], s['y_min'], s['x_max'], s['y_max'], Grid::EMPTY) }
      # Everything that is not site stays "unknown"; the building blocks it.
      r.mark_rect(footprint[0], footprint[1], footprint[2], footprint[3], Grid::WALL)

      by_side = Hash.new { |h, k| h[k] = { cells: 0, xs: [], ys: [] } }
      site.each do |s|
        i0 = r.ix_of(s['x_min']); i1 = r.ix_of(s['x_max'])
        j0 = r.iy_of(s['y_min']); j1 = r.iy_of(s['y_max'])
        (j0..j1).each do |j|
          (i0..i1).each do |i|
            next unless r.at(i, j) == Grid::EMPTY
            r.set(i, j, Grid::OUTSIDE) # count each cell once across slabs
            c = r.centre_of(i, j)
            side = Grid.side_of(c, footprint, front_axis)
            by_side[side][:cells] += 1
            by_side[side][:xs] << c[0]
            by_side[side][:ys] << c[1]
          end
        end
      end

      areas = by_side.map do |side, d|
        area = d[:cells] * r.cell_area
        next if area < OUTDOOR_MIN_AREA
        { 'side' => side, 'side_es' => Grid::SIDE_ES[side],
          'name' => "#{side == 'front' ? 'acceso' : 'jardín'} #{Grid::SIDE_ES[side]}",
          'area_m2' => Util.r(area, 1),
          'point' => [Util.r(d[:xs].sum / d[:xs].length, 2),
                      Util.r(d[:ys].sum / d[:ys].length, 2)] }
      end.compact.sort_by { |a| -a['area_m2'] }

      { 'site_area_m2' => Util.r(areas.sum { |a| a['area_m2'] }, 1), 'areas' => areas }
    end

    # --- coverage: what did the survey NOT understand? ----------------------
    #
    # The most valuable thing this file can report is its own blind spots.
    # Three times now the same bug has appeared — a container-only walker
    # missing loose geometry at the model root — and every time it was found by
    # a human noticing something absent, not by a test. On modern-house.skp
    # that was 1665 m2 of terrain and both floor plates: the survey reported
    # them as nothing at all rather than as unknown.
    #
    # So: measure what was accounted for, and NAME what was not. This needs no
    # labels and no ground truth, so it works on a beta user's file on first
    # contact, and it is honest output as well as a test — an architect can see
    # "I understood this much of your model" instead of assuming silence means
    # there was nothing there.
    HORIZ_REPORT_MIN = 15.0 # m2 - smaller than this is not worth mentioning
    OBJECT_REPORT_MIN = 3.0 # m2 in plan

    def self.coverage(model, conts, elements, boxes, levels)
      known = {}
      elements.each { |e| known[e['pid']] = true if e['pid'] }

      # 1. Horizontal surface at the model root, bucketed by height. Floors,
      #    terrain and decks all live here, and it is exactly what the
      #    container-only slab scan cannot see.
      horiz = Hash.new(0.0)
      model.entities.grep(Sketchup::Face).each do |f|
        next if f.normal.z.abs < 0.8
        z = Util.to_m(f.vertices.first.position.z)
        horiz[Util.r((z / 0.05).round * 0.05, 2)] += Util.to_m2(f.area)
      end

      # Only a real slab ELEMENT accounts for horizontal surface. A detected
      # level does not: the whole point is that a floor can exist as a level
      # while no object represents it.
      # Both faces: an element at z with an underside at z_bottom accounts for
      # the surface at each. Crediting only the top left every soffit in the
      # building reading as unclassified.
      slab_z = elements.select { |e| HORIZONTAL_KINDS.include?(e['kind']) }
                       .flat_map { |e| [e['z'].to_f, e['z_bottom']&.to_f] }.compact
      findings = []
      horiz_total = horiz.values.sum
      horiz_loose = 0.0
      horiz.each do |z, area|
        next if area < HORIZ_REPORT_MIN
        next if slab_z.any? { |sz| (sz - z).abs <= 0.35 }
        horiz_loose += area
        lvl = levels.find { |l| (l['ffl'].to_f - z).abs <= 0.5 }
        findings << {
          'kind' => 'unclassified_horizontal_surface',
          'z' => z, 'area_m2' => Util.r(area, 1),
          'detail' => if lvl
                        "#{Util.r(area, 1)} m2 of horizontal surface at z=#{z}, on "                         "#{lvl['name']} — this level's floor is modelled as loose "                         'faces, so it has no slab that can be measured or edited'
                      else
                        "#{Util.r(area, 1)} m2 of horizontal surface at z=#{z} with no "                         'slab and no storey — most likely terrain, a deck or a '                         'driveway. Site and garden areas cannot be derived without it'
                      end
        }
      end

      # 2. Sizeable objects the survey classified as nothing. Reported
      #    outermost-first so a wall''s own sub-parts do not drown the list.
      cands = []
      conts.each do |c|
        next if c[:root] || known[c[:pid]]
        bb = boxes[c[:pid]]
        next unless bb
        plan = (bb[:max][0] - bb[:min][0]) * (bb[:max][1] - bb[:min][1])
        next if plan < OBJECT_REPORT_MIN
        cands << { c: c, plan: plan, bb: bb }
      end
      cands.sort_by! { |h| [h[:c][:depth], -h[:plan]] }
      kept = []
      cands.each do |h|
        path = h[:c][:path]
        next if kept.any? { |k| path.start_with?(k[:c][:path] + '/') }
        kept << h
        break if kept.length >= 10
      end
      objects = kept.map do |h|
        { 'pid' => h[:c][:pid], 'name' => h[:c][:defn_name],
          'plan_area_m2' => Util.r(h[:plan], 1),
          'point' => [Util.r((h[:bb][:min][0] + h[:bb][:max][0]) / 2.0, 2),
                      Util.r((h[:bb][:min][1] + h[:bb][:max][1]) / 2.0, 2)],
          'z' => Util.r(h[:bb][:min][2], 2) }
      end

      accounted = horiz_total.positive? ? (horiz_total - horiz_loose) / horiz_total : 1.0
      findings.sort_by! { |f| -f['area_m2'] }
      shown = findings.first(6)
      if findings.length > shown.length
        rest = findings.drop(shown.length)
        shown << { 'kind' => 'more_unclassified_surface',
                   'area_m2' => Util.r(rest.sum { |f| f['area_m2'] }, 1),
                   'detail' => "#{rest.length} smaller unclassified horizontal "                                'areas, not listed individually' }
      end
      findings = shown
      { 'horizontal_surface_m2' => Util.r(horiz_total, 1),
        'horizontal_unaccounted_m2' => Util.r(horiz_loose, 1),
        'horizontal_accounted_pct' => Util.r(accounted * 100, 1),
        'classified_elements' => elements.length,
        'containers_total' => conts.length - 1,
        'unclassified_objects' => objects,
        'findings' => findings,
        'note' => 'These are the parts of the model Archie could not place. Say so '                   'plainly rather than implying they do not exist.' }
    end

    # --- slugs & persistence ------------------------------------------------
    def self.slug_for(kind, level_id, n)
      prefix = case kind
               when 'EXTERIOR_WALL', 'INTERIOR_WALL' then 'MURO'
               when 'FLOOR_SLAB', 'ROOF_SLAB' then 'LOSA'
               when 'BALCONY' then 'BALC'
               when 'TERRACE' then 'TERR'
               when 'DOOR' then 'PUERTA'
               when 'WINDOW' then 'VENT'
               when 'GLAZING' then 'CANCEL'
               when 'ASSEMBLY' then 'VANO'
               when 'OUTDOOR' then 'EXT'
               when 'SITE' then 'TERRENO'
               when 'FLOOR_PLATE' then 'PISO'
               when 'ROOF_PLATE' then 'TECHO'
               when 'DECK' then 'DECK'
               when 'ROOM' then 'ESP'
               else 'ELEM'
               end
      format('%s-%s-%02d', prefix, level_id, n)
    end

    def self.stamp(entity, slug, kind, level_id, extra = {})
      return unless entity
      entity.set_attribute(EDICT, 'slug', slug)
      entity.set_attribute(EDICT, 'kind', kind)
      entity.set_attribute(EDICT, 'level', level_id)
      entity.set_attribute(EDICT, 'survey_seq', Versioning.seq)
      extra.each { |k, v| entity.set_attribute(EDICT, k.to_s, v) }
      # Name only what SketchUp itself named. The architect's own naming is
      # never touched, and what Archie wrote is recorded so unname can undo
      # exactly that and nothing else.
      return unless entity.respond_to?(:name)
      current = entity.name.to_s
      # A name Archie wrote on an earlier survey is still Archie's to replace.
      # Without this it looks exactly like an architect's name - "MURO-N1-02"
      # is no more generic than "Muro fachada norte" - so a second survey
      # handed ownership away and unname could then remove nothing at all.
      ours = entity.get_attribute(EDICT, 'archie_name').to_s
      mine = !ours.empty? && current == ours
      unless generic_name?(current) || mine
        # This name belongs to the architect. Clear any ownership flag left by
        # an EARLIER survey, or unname will delete their name later: the flag
        # was set when Archie legitimately named the element, the user renamed
        # it afterwards, and nothing ever revoked the claim. Found live - the
        # architect's "MURO FACHADA NORTE" survived the re-survey and was then
        # wiped by unname.
        entity.set_attribute(EDICT, 'named_by_archie', false)
        entity.set_attribute(EDICT, 'archie_name', '')
        return
      end
      entity.name = slug
      entity.set_attribute(EDICT, 'named_by_archie', true)
      # Record the exact string written, so removal can be conditional on the
      # name still being that string rather than trusting a stale flag.
      entity.set_attribute(EDICT, 'archie_name', slug)
    end

    def self.read_brief(model)
      raw = model.get_attribute(MDICT, 'json')
      return nil if raw.nil? || raw.to_s.empty?
      b = JSON.parse(raw)
      return nil unless b['schema'] == SCHEMA
      b
    rescue JSON::ParserError
      nil
    end

    # Staleness is reported, never papered over. A cached answer that silently
    # outlives the geometry it describes is the same failure as BUG-01, where a
    # frozen counter made every snapshot dedup against a stale hash. Anything
    # reading the brief must be able to see that the model has moved since.
    def self.state(_params = {})
      model = Sketchup.active_model
      b = read_brief(model)
      seq = Versioning.seq
      { 'surveyed' => !b.nil?,
        'schema' => SCHEMA,
        'surveyed_at_seq' => b && b['edit_seq'],
        'edit_seq' => seq,
        'stale' => b.nil? ? nil : (b['edit_seq'] != seq),
        'observer_alive' => Versioning.observer_alive?,
        'levels' => b ? b['levels'].map { |l| l['id'] } : [],
        'elements' => b ? b['elements'].length : 0 }
    end

    # --- the survey ---------------------------------------------------------
    def self.build(params = {})
      model = Sketchup.active_model
      raise 'no model open in SketchUp' unless model
      force = params.fetch('force', false)
      write_names = params.fetch('write_names', true)

      prev = read_brief(model)
      if prev && !force && prev['edit_seq'] == Versioning.seq
        return prev.merge('reused' => true,
                          'note' => 'model unchanged since the last survey; ' \
                                    'pass force:true to rebuild anyway')
      end

      conts = Util.containers(model)
      levels = human_levels(model, conts)
      if levels.empty?
        return { 'schema' => SCHEMA, 'edit_seq' => Versioning.seq,
                 'levels' => [], 'elements' => [], 'rooms' => [],
                 'error' => 'no floor levels found — nothing in this model looks ' \
                            'like a wall standing on a floor. It may be a single ' \
                            'object, a terrain, or a furniture library rather ' \
                            'than a building.' }
      end

      boxes = bbox_cache(conts)
      per_level = {}
      levels.each { |l| per_level[l['id']] = survey_level(model, conts, l, boxes) }

      fps = per_level.values.map { |v| v['footprint'] }.compact
      footprint = if fps.empty?
                    nil
                  else
                    [fps.map { |f| f[0] }.min, fps.map { |f| f[1] }.min,
                     fps.map { |f| f[2] }.max, fps.map { |f| f[3] }.max]
                  end

      orient = if params['front_axis']
                 { 'front_axis' => params['front_axis'], 'confidence' => 'confirmed',
                   'from' => 'set explicitly by the user' }
               elsif prev && prev['orientation'] && prev['orientation']['confidence'] == 'confirmed'
                 prev['orientation'] # a confirmed answer is never re-guessed
               else
                 propose_orientation(model, conts, levels, per_level)
               end
      orient ||= { 'front_axis' => '-Y', 'confidence' => 'defaulted',
                   'from' => 'no ground-floor entrance door found; assumed -Y',
                   'confirm' => 'ask the user which way the house faces the street' }

      # Loose horizontal planes: the terrain, the decks and the floor plates
      # that no container represents. Until these were read, `slabs` saw 5
      # objects on a model with 4088 m2 of horizontal surface.
      surfaces = Introspect.loose_surfaces(model)
      mb = Util.cont_bbox(conts.find { |c| c[:root] })
      model_area = (mb[:max][0] - mb[:min][0]) * (mb[:max][1] - mb[:min][1])
      surf_kinds = surfaces.map do |sf|
        kind, lvl = classify_surface(sf, levels, footprint, model_area)
        [sf, kind, lvl]
      end
      site_rects = surf_kinds.select { |(_, k, _)| k == 'SITE' }.map { |(sf, _, _)| sf }
      site_rects += Introspect.slabs(model, conts).select do |sl|
        sl['area_m2'].to_f >= SITE_MIN_AREA && sl['z_top'].to_f <= levels.first['ffl'].to_f + 0.35
      end
      outdoor = footprint ? outdoor_areas(model, conts, footprint,
                                          orient['front_axis'], site_rects)
                          : { 'site_area_m2' => 0, 'areas' => [] }

      elements = []
      rooms_out = []
      old_slugs = {}
      (prev ? prev['elements'] : []).each { |e| old_slugs[e['key']] = e['slug'] }

      model.start_operation('Archie survey', true)
      begin
        # --- rooms ---------------------------------------------------------
        slab_list_for_ceil = Introspect.slabs(model, conts)
        levels.each do |l|
          lv = per_level[l['id']]
          next unless lv['rooms']
          ceils = ceiling_rects(surfaces, slab_list_for_ceil, l)
          # El piso mas grande de este nivel que NO sea terreno. Un recinto
          # mas grande que eso no cabe en el edificio: el flood-fill se salio
          # por el sitio en vez de toparse con un muro.
          real_floor = surf_kinds.select do |(sf, kind, lvl)|
            kind != 'SITE' && lvl && lvl['id'] == l['id'] &&
              (sf['z'].to_f - l['ffl'].to_f).abs <= 1.5
          end.map { |(sf, _, _)| sf['area_m2'].to_f }.max
          n = 0
          lv['rooms'].sort_by { |r| [r['bbox'][0], r['bbox'][1]] }.each do |r|
            cov = covered_fraction(r, lv['raster'], ceils)

            # A cielo abierto: es patio, no habitacion. Se emite como area
            # exterior — el mismo recinto que antes mentia como cuarto ahora
            # aporta el jardin que faltaba.
            # Sin ningun piso que no sea terreno, este nivel no es una planta
            # habitable: es suelo. Ningun recinto suyo puede ser habitacion.
            leaked = real_floor.nil? || r['area_m2'].to_f > real_floor * 1.25
            if leaked || cov < ROOM_MIN_COVER
              side = footprint ? Grid.side_of(r['point'] || [0, 0], footprint,
                                              orient['front_axis']) : nil
              outdoor['areas'] << {
                'side' => side, 'side_es' => side && Grid::SIDE_ES[side],
                'name' => "#{side == 'front' ? 'acceso' : 'patio'} "                           "#{side ? Grid::SIDE_ES[side] : ''}".strip,
                'area_m2' => r['area_m2'], 'point' => r['point'],
                'enclosed' => true, 'covered' => Util.r(cov, 2),
                'why' => (if leaked
                            'cercado, pero mas grande que cualquier piso de '                             'este nivel: es exterior, no una habitacion'
                          else
                            'cercado pero descubierto'
                          end)
              }
              next
            end

            n += 1
            name = room_name_from_model(model, conts, r, l, boxes)
            rooms_out << {
              'slug' => slug_for('ROOM', l['id'], n), 'kind' => 'ROOM',
              'level' => l['id'],
              'name' => name, 'name_source' => name ? 'model' : nil,
              'area_m2' => r['area_m2'], 'point' => r['point'],
              'z' => l['ffl'], 'bbox' => r['bbox'],
              'covered' => Util.r(cov, 2),
              'confidence' => name ? 'named' : 'geometric'
            }
          end
        end

        # --- walls ---------------------------------------------------------
        levels.each do |l|
          lv = per_level[l['id']]
          # Loose faces at the model root still act as barriers — they are what
          # shapes the rooms and decides which walls face outside — but they are
          # NOT emitted as addressable elements. A Sketchup::Face cannot carry a
          # name, and one wall is many faces: the first live run turned a small
          # house into 141 separate "walls", which is noise in find() and in
          # the Outliner alike. Their extent is reported per level instead.
          named_walls, loose_walls = (lv['walls'] || []).partition { |w| !w['loose'] }
          unless loose_walls.empty?
            l['loose_wall_faces'] = loose_walls.length
            l['loose_wall_run_m'] = Util.r(loose_walls.sum { |w|
              [w['rect'][2] - w['rect'][0], w['rect'][3] - w['rect'][1]].max
            }, 1)
            l['note'] = 'much of this level is modelled as loose faces at the ' \
                        'model root rather than as groups, so those walls shape ' \
                        'the rooms but cannot be individually named or edited'
          end
          named_walls.sort_by { |w| [w['rect'][0], w['rect'][1]] }
                     .each_with_index do |w, i|
            slug = slug_for(w['kind'], l['id'], i + 1)
            side = if w['kind'] == 'EXTERIOR_WALL' && footprint
                     c = [(w['rect'][0] + w['rect'][2]) / 2.0,
                          (w['rect'][1] + w['rect'][3]) / 2.0]
                     Grid.side_of(c, footprint, orient['front_axis'])
                   end
            cont = conts.find { |c| c[:pid] == w['pid'] }
            stamp(cont[:entity], slug, w['kind'], l['id'], 'side' => side) if cont && write_names
            elements << {
              'slug' => slug, 'key' => "w#{w['pid']}", 'kind' => w['kind'],
              'level' => l['id'], 'side' => side,
              'side_es' => side && Grid::SIDE_ES[side],
              'pid' => w['pid'], 'loose' => w['loose'],
              'length_m' => Util.r([w['rect'][2] - w['rect'][0],
                                    w['rect'][3] - w['rect'][1]].max, 2),
              'thickness_m' => w['thickness'],
              'point' => [Util.r((w['rect'][0] + w['rect'][2]) / 2.0, 2),
                          Util.r((w['rect'][1] + w['rect'][3]) / 2.0, 2)],
              'z' => l['ffl'],
              'name' => (cont && !generic_name?(cont[:entity].name.to_s) ?
                          cont[:entity].name.to_s : nil)
            }
          end
        end

        # --- openings, taken ONLY from things classified as walls ----------
        # BUG-14 dies here by construction. The old detector swept every
        # container and reported a 2 cm part of a West Elm chandelier as a
        # WINDOW; an opening that is not in a wall is now not an opening.
        ffls = Introspect.ffl_candidates(model, conts)
        levels.each do |l|
          wall_pids = (per_level[l['id']]['walls'] || []).map { |w| w['pid'] }
          hosts = conts.select { |c| wall_pids.include?(c[:pid]) }
          # The model root has to be offered at EVERY level, not just the
          # first. modern-house.skp keeps whole upper-storey walls as loose
          # faces at the root; attaching root once to the ground floor would
          # let the z filter below discard every opening above it — the same
          # invisibility that made 3 openings vanish before v0.4.1.
          hosts << conts.find { |c| c[:root] }
          found = []
          hosts.compact.each do |c|
            Introspect.openings_of(c, ffls).each do |o|
              next if o[:likely_furniture]
              p = o[:cluster][:primary]
              next if (o[:cluster][:zc] - l['ffl']) > 3.6 || o[:cluster][:zc] < l['ffl'] - 0.3
              found << [c, o, p]
            end
          end
          found.sort_by { |(_, _, p)| [p[:cx], p[:cy]] }.each_with_index do |(c, o, p), i|
            kind = o[:kind]
            kind = 'GLAZING' if kind == 'AMBIGUOUS' && o[:why].to_s.include?('light')
            slug = slug_for(kind, l['id'], i + 1)
            side = footprint ? Grid.side_of([p[:cx], p[:cy]], footprint,
                                            orient['front_axis']) : nil
            elements << {
              'slug' => slug, 'key' => "o#{o[:id]}", 'kind' => kind,
              'level' => l['id'], 'side' => side,
              'side_es' => side && Grid::SIDE_ES[side],
              'opening_id' => o[:id], 'pid' => c[:pid],
              'width_m' => Util.r(p[:w], 2), 'height_m' => Util.r(p[:h], 2),
              'sill_m' => Util.r(o[:sill], 2),
              'point' => [Util.r(p[:cx], 2), Util.r(p[:cy], 2)],
              'z' => Util.r(o[:cluster][:zc], 2),
              'anomalies' => (o[:anomalies].empty? ? nil : o[:anomalies]),
              'why' => o[:why]
            }.compact
          end
        end

        # --- loose horizontal planes ---------------------------------------
        # These have no container to name, so they are not stamped into the
        # Outliner - but they are findable and locatable, which is what makes
        # "el jardín" and "la azotea" mean anything on a model like this.
        surf_kinds.sort_by { |(sf, _, _)| [-sf['area_m2'], sf['z']] }
                  .each_with_index do |(sf, kind, lvl), i|
          slug = slug_for(kind, lvl['id'], i + 1)
          cx = (sf['x_min'] + sf['x_max']) / 2.0
          cy = (sf['y_min'] + sf['y_max']) / 2.0
          side = footprint ? Grid.side_of([cx, cy], footprint, orient['front_axis']) : nil
          elements << {
            'slug' => slug, 'key' => "f#{sf['pid']}", 'kind' => kind,
            'level' => lvl['id'], 'side' => side,
            'side_es' => side && Grid::SIDE_ES[side],
            'pid' => sf['pid'], 'loose' => true,
            'area_m2' => sf['area_m2'], 'faces' => sf['faces'],
            'point' => [Util.r(cx, 2), Util.r(cy, 2)], 'z' => sf['z'],
            'z_bottom' => sf['z_bottom'], 'thickness_m' => sf['thickness'],
            'extent' => [sf['x_min'], sf['y_min'], sf['x_max'], sf['y_max']]
          }.compact
        end

        # --- outdoor areas as first-class elements -------------------------
        # The garden is the entire point of deriving a site, and it was sitting
        # in its own corner of the brief where find() never looked: "el jardín
        # de atrás" matched a WALL whose side happened to be 'atras'. Anything
        # a user can name has to be findable, resolvable and locatable through
        # the same path as everything else.
        ground_id = (levels.find { |l| l['id'] == 'PB' } || levels.first)['id']
        (outdoor['areas'] || []).each_with_index do |oa, i|
          elements << {
            'slug' => slug_for('OUTDOOR', ground_id, i + 1),
            'key' => "x#{oa['side']}", 'kind' => 'OUTDOOR',
            'level' => ground_id, 'side' => oa['side'], 'side_es' => oa['side_es'],
            'name' => oa['name'], 'area_m2' => oa['area_m2'],
            'point' => oa['point'], 'z' => levels.first['ffl']
          }
        end

        # --- slabs: floor / roof / balcony ---------------------------------
        slab_list = Introspect.slabs(model, conts)
        slab_list.each_with_index do |s, i|
          l = level_for(s['z_top'], levels)
          above = levels.find { |x| x['ffl'] > s['z_top'] + 0.5 }
          kind = if above.nil? then 'ROOF_SLAB' else 'FLOOR_SLAB' end
          # A slab projecting past the footprint of the storey above it, with a
          # door onto it, is a balcony — the thing "el balcón de atrás" means.
          if above && footprint && s['x_min'] && per_level[above['id']]
            up = per_level[above['id']]['footprint']
            projects = up && (s['x_min'] < up[0] - 0.6 || s['x_max'] > up[2] + 0.6 ||
                              s['y_min'] < up[1] - 0.6 || s['y_max'] > up[3] + 0.6)
            # ...but it must also TOUCH the building. "Projects past the storey
            # above" is true of any slab anywhere, so a detached platform 20m
            # away was being called a balcony and locate() flew the camera off
            # into empty site. A balcony hangs off the house.
            attached = up && s['x_max'] >= up[0] - BALCONY_REACH &&
                       s['x_min'] <= up[2] + BALCONY_REACH &&
                       s['y_max'] >= up[1] - BALCONY_REACH &&
                       s['y_min'] <= up[3] + BALCONY_REACH
            kind = 'BALCONY' if projects && attached
          end
          slug = slug_for(kind, l['id'], i + 1)
          cont = conts.find { |c| c[:pid] == s['pid'] }
          stamp(cont[:entity], slug, kind, l['id']) if cont && write_names
          cx = s['x_min'] ? (s['x_min'] + s['x_max']) / 2.0 : nil
          cy = s['y_min'] ? (s['y_min'] + s['y_max']) / 2.0 : nil
          side = (cx && footprint) ? Grid.side_of([cx, cy], footprint,
                                                  orient['front_axis']) : nil
          elements << {
            'slug' => slug, 'key' => "s#{s['pid']}", 'kind' => kind,
            'level' => l['id'], 'side' => side,
            'side_es' => side && Grid::SIDE_ES[side],
            'pid' => s['pid'],
            'thickness_m' => s['thickness'], 'z' => s['z_top'],
            'z_bottom' => s['z_bottom'],
            'point' => (cx ? [Util.r(cx, 2), Util.r(cy, 2)] : nil),
            'anomalies' => (s['anomalies'].empty? ? nil : s['anomalies'])
          }.compact
        end

        brief = {
          'schema' => SCHEMA,
          'edit_seq' => Versioning.seq,
          'model' => model.title.to_s,
          'model_bounds' => Util.cont_bbox(conts.find { |c| c[:root] }),
          'levels' => levels,
          'orientation' => orient,
          'footprint' => footprint,
          'built_area_m2' => footprint ? Util.r((footprint[2] - footprint[0]) *
                                                (footprint[3] - footprint[1]), 1) : nil,
          'outdoor' => outdoor,
          'rooms' => rooms_out,
          'elements' => elements,
          'counts' => elements.group_by { |e| e['kind'] }
                              .transform_values(&:length)
                              .merge('ROOM' => rooms_out.length),
          'anomalies' => anomalies_of(elements, rooms_out, slab_list),
          'coverage' => coverage(model, conts, elements, boxes, levels)
        }
        model.set_attribute(MDICT, 'json', JSON.generate(brief))
        model.set_attribute(MDICT, 'schema', SCHEMA)
        model.commit_operation

        # The survey's own commit bumps the edit counter, so the seq captured
        # while building is already one behind by the time we get here — the
        # brief would declare itself stale the moment it was written. Record
        # the post-commit value, and suppress the bump on THAT write only (see
        # Versioning.without_bump for why it is scoped this tightly).
        final_seq = Versioning.seq
        brief['edit_seq'] = final_seq
        Versioning.without_bump do
          model.start_operation('Archie survey bookkeeping', true)
          model.set_attribute(MDICT, 'json', JSON.generate(brief))
          model.set_attribute(MDICT, 'edit_seq', final_seq)
          model.commit_operation
        end
        brief.merge('named_entities' => write_names)
      rescue StandardError => e
        model.abort_operation
        raise e
      end
    end

    # Read-only findings an architect would want to know about his own file.
    # This is the demo that cannot corrupt anything: telling someone something
    # true about their model that they did not know.
    def self.anomalies_of(elements, rooms, slab_list)
      out = []
      seen = {}
      slab_list.each do |s|
        next unless s['x_min']
        key = [Util.r(s['x_min'], 1), Util.r(s['y_min'], 1),
               Util.r(s['x_max'], 1), Util.r(s['y_max'], 1), Util.r(s['z_top'], 2)]
        if seen[key]
          out << { 'kind' => 'duplicate_slab', 'pids' => [seen[key], s['pid']],
                   'detail' => 'two slabs with identical footprint and height are ' \
                               'stacked on each other — one is probably a leftover' }
        else
          seen[key] = s['pid']
        end
      end
      elements.each do |e|
        next unless e['anomalies']
        out << { 'kind' => e['anomalies'].first, 'slug' => e['slug'],
                 'pid' => e['pid'], 'detail' => "#{e['kind']} #{e['slug']}" }
      end
      rooms.each do |r|
        next unless r['area_m2'] < 3.0
        out << { 'kind' => 'tiny_enclosed_space', 'slug' => r['slug'],
                 'detail' => "#{r['area_m2']} m2 enclosed space — a duct, a closet, " \
                             'or a modelling gap that should not be sealed' }
      end
      out
    end

    # --- resolution ---------------------------------------------------------
    # The single entry point every tool uses to turn "whatever the user said"
    # into a concrete target. Accepts a slug, a pid, an opening id, or a phrase.
    def self.resolve(ref, brief = nil)
      model = Sketchup.active_model
      brief ||= read_brief(model)
      r = ref.to_s.strip
      return nil if r.empty?
      if brief
        all = brief['elements'] + brief['rooms']
        hit = all.find { |e| e['slug'].to_s.casecmp(r).zero? }
        return hit if hit
        hit = all.find { |e| e['opening_id'].to_s == r }
        return hit if hit
      end
      if r =~ /\A\d+\z/ && brief
        hit = brief['elements'].find { |e| e['pid'].to_s == r }
        return hit if hit
      end
      nil
    end

    # Exposed so the invariant suite can assert that every name Archie issued
    # actually resolves — the promise the whole slug system rests on.
    def self.resolve_tool(params)
      ref = params.fetch('ref', '')
      el = resolve(ref)
      { 'ref' => ref, 'found' => !el.nil?, 'element' => el }
    end

    # Spanish ordinals -> level ids. "Segundo piso" is genuinely ambiguous in
    # Mexico (it can mean the second level counting the ground floor, or the
    # level named N2), so both readings are returned and the caller is told to
    # ask rather than pick. Confirmed once, it belongs in the project brief.
    ORDINALS = { 'planta baja' => ['PB'], 'pb' => ['PB'], 'baja' => ['PB'],
                 'primer' => %w[N1], 'primero' => %w[N1], 'primera' => %w[N1],
                 'segundo' => %w[N1 N2], 'segunda' => %w[N1 N2],
                 'tercer' => %w[N2 N3], 'tercero' => %w[N2 N3],
                 'azotea' => ['AZ'], 'techo' => ['AZ'], 'cubierta' => ['AZ'],
                 'sotano' => ['S1'] }.freeze

    def self.level_hints(tokens)
      hits = []
      ambiguous = false
      tokens.each do |t|
        next unless ORDINALS.key?(t)
        ids = ORDINALS[t]
        ambiguous = true if ids.length > 1
        hits.concat(ids)
      end
      [hits.uniq, ambiguous]
    end

    # Spanish and English function words carry no search signal. Left in, they
    # matched everything: "de" prefix-matched "derecha" and dragged every
    # exterior wall to the top of "el cuarto más grande de arriba".
    STOP_WORDS = %w[
      el la los las un una unos unas lo al de del a y o u en con por para
      que se es son este esta estos estas ese esa mi tu su sus mas menos
      the of and or in on at is are this that these those my your its a an
    ].freeze

    # "arriba" / "abajo" are relative to the building, not to a storey number,
    # so they cannot live in the ordinal table - they need the level list.
    UP_WORDS   = %w[arriba alta alto superior upstairs upper].freeze
    DOWN_WORDS = %w[abajo baja bajo inferior downstairs lower].freeze

    # "el cuarto MÁS GRANDE" is a real request and cheap to honour: rank by
    # size instead of pretending every candidate is equally likely.
    BIGGEST  = %w[grande grandes mayor mayores amplio amplia principal
                  master biggest largest main].freeze
    SMALLEST = %w[chico chica chicas pequeno pequena menor smallest].freeze

    # One matching rule, used by both the scorer and the kind detector: exact,
    # or a prefix long enough to carry meaning. This is also what makes plurals
    # work ("ventanas" -> "ventana") without a stemmer.
    def self.token_match?(tok, word)
      word == tok || (tok.length >= 4 && word.start_with?(tok)) ||
        (word.length >= 4 && tok.start_with?(word))
    end

    # Word -> kinds, built from the Spanish vocabulary plus the kind names
    # themselves, so "ventanas" narrows to WINDOW and "muros" to the wall
    # kinds. Without this, "ventanas de la planta baja" scored every wall on
    # that level as highly as the actual windows.
    KIND_WORDS = KIND_ES.each_with_object({}) do |(kind, words), acc|
      (words.split(' ') + kind.downcase.split('_')).each do |w|
        (acc[w] ||= []) << kind
      end
    end.freeze

    # El espanol marca el TAMANO dentro de la palabra: un "ventanal" es grande
    # y una "ventanita" es chica. Tratarlos como sinonimos neutros hacia que
    # "el ventanal que da al jardin" devolviera una ventana de 0.8 x 0.27.
    #
    # Se resuelve por sufijo y no por lista para que valga en cualquier
    # sustantivo del vocabulario: se recorta el sufijo y, si la raiz (o la
    # raiz + a/o) es una palabra que Archie conoce, se acepta. El minimo de
    # largo protege palabras cortas que TERMINAN igual sin ser derivadas -
    # "salon" no es un aumentativo de "sal", y "principal" no lo es de nada.
    DIMIN  = %w[ito ita itos itas illo illa cito cita].freeze
    AUGMEN = %w[on ona ones azo aza al ales].freeze

    def self.known_word?(w)
      KIND_WORDS.key?(w) || ROOM_WORDS.include?(w)
    end

    # -> [raiz, :big/:small] o [nil, nil]
    def self.desize(tok)
      DIMIN.each do |suf|
        next unless tok.end_with?(suf) && tok.length > suf.length + 3
        stem = tok[0...-suf.length]
        %W[#{stem} #{stem}a #{stem}o].each { |c| return [c, :small] if known_word?(c) }
      end
      AUGMEN.each do |suf|
        next unless tok.end_with?(suf) && tok.length > suf.length + 3
        stem = tok[0...-suf.length]
        %W[#{stem} #{stem}a #{stem}o].each { |c| return [c, :big] if known_word?(c) }
      end
      [nil, nil]
    end

    SIDE_WORDS = { 'atras' => 'back', 'trasero' => 'back', 'trasera' => 'back',
                   'posterior' => 'back', 'fondo' => 'back',
                   'frente' => 'front', 'frontal' => 'front', 'delantero' => 'front',
                   'acceso' => 'front', 'calle' => 'front',
                   'izquierda' => 'left', 'izquierdo' => 'left',
                   'derecha' => 'right', 'derecho' => 'right' }.freeze

    # Natural language -> ranked candidates WITH REASONS. Never a silent single
    # answer: the agent has to be able to tell the user why it thinks this is
    # the one, and to ask when the model genuinely cannot tell.
    def self.find(params)
      model = Sketchup.active_model
      brief = read_brief(model)
      unless brief
        return { 'matches' => [], 'surveyed' => false,
                 'error' => 'this model has not been surveyed yet — call ' \
                            'survey_model first, everything else depends on it' }
      end
      q = fold(params.fetch('query', ''))
      raw = q.split(' ').reject { |t| t.length < 2 }
      tokens = raw.reject { |t| STOP_WORDS.include?(t) }
      limit = params.fetch('limit', 5).to_i
      lvl_hits, lvl_ambiguous = level_hints(raw)
      side_hits = raw.map { |t| SIDE_WORDS[t] }.compact.uniq

      candidates = brief['elements'] + brief['rooms']
      level_name = {}
      brief['levels'].each { |l| level_name[l['id']] = l['name'] }

      # "arriba" means any level above the ground floor, whatever it is called
      # in this particular building.
      ground_ffl = (brief['levels'].find { |l| l['id'] == 'PB' } ||
                    brief['levels'].first)['ffl'].to_f
      if raw.any? { |t| UP_WORDS.include?(t) }
        lvl_hits |= brief['levels'].select { |l| l['ffl'].to_f > ground_ffl }
                                   .map { |l| l['id'] }
      end
      if raw.any? { |t| DOWN_WORDS.include?(t) }
        lvl_hits |= brief['levels'].select { |l| l['ffl'].to_f <= ground_ffl }
                                   .map { |l| l['id'] }
      end

      want_big   = raw.any? { |t| BIGGEST.include?(t) }
      want_small = raw.any? { |t| SMALLEST.include?(t) }

      # Aumentativos y diminutivos: se sustituye el token por su raiz para
      # que empareje, y el tamano que la palabra ya declaraba se conserva.
      tokens = tokens.map do |t|
        stem, size = desize(t)
        next t unless stem
        want_big = true if size == :big
        want_small = true if size == :small
        stem
      end

      # "Piso" en espanol es planta Y es suelo. Cuando el usuario nombra un
      # CUARTO, habla de un espacio, no de una losa: "el cuarto grande del
      # ultimo piso" devolvia una losa de 267 m2 porque "piso" emparejaba con
      # FLOOR_PLATE. Si hay intencion de cuarto, gana el cuarto.
      room_intent = (raw + tokens).any? do |t|
        ROOM_WORDS.include?(t) || %w[cuarto cuartos espacio espacios
                                     habitacion habitaciones recinto].include?(t)
      end
      # EL NUCLEO MANDA. En "el ventanal que da al jardin" el usuario pide un
      # ventanal; "jardin" dice donde esta, no que cosa es. Juntando todos los
      # sustantivos como si pesaran igual, la respuesta era el jardin de 426
      # m2 — y en "la ventana de la recamara" era la recamara.
      #
      # En espanol el nucleo es el primer sustantivo de la frase; lo que sigue
      # tras "de" o "que da a" es complemento. Asi que gana el primero que
      # emparejo, y los demas quedan como contexto.
      kind_hits = []
      tokens.each do |t|
        hits = []
        KIND_WORDS.each { |w, ks| hits.concat(ks) if token_match?(t, w) }
        next if hits.empty?
        kind_hits = hits.uniq
        break
      end
      kind_hits = ['ROOM'] if room_intent && kind_hits.include?('ROOM')

      # Un token consumido como pista -un superlativo, un nivel, un lado- SI
      # se entendio, aunque no empareje con el nombre de ningun elemento.
      # Listarlo en "no entendi" hace quedar a Archie mas perdido de lo que
      # esta y esconde las palabras que de verdad no supo leer.
      consumed = tokens.select do |t|
        BIGGEST.include?(t) || SMALLEST.include?(t) ||
          UP_WORDS.include?(t) || DOWN_WORDS.include?(t) ||
          SIDE_WORDS.key?(t) || ORDINALS.key?(t)
      end

      sizes = {}
      candidates.each do |e|
        sizes[e['slug']] = (e['area_m2'] ||
                            (e['width_m'] && e['height_m'] ? e['width_m'] * e['height_m'] : nil) ||
                            e['length_m'] || 0).to_f
      end
      max_size = sizes.values.max.to_f

      scored = candidates.map do |e|
        why = []
        score = 0.0
        hay = fold([e['slug'], e['kind'], KIND_ES[e['kind']], e['name'],
                    level_name[e['level']], e['level'],
                    e['side_es'], e['side']].compact.join(' '))
        hay_tokens = hay.split(' ')
        # Exact match, or a prefix long enough to mean something. Unrestricted
        # prefix matching let the two-letter "de" match "derecha".
        matched = tokens.select { |t| hay_tokens.any? { |h| token_match?(t, h) } }
        score += matched.length * 1.0
        why << "matches #{matched.join(', ')}" unless matched.empty?
        matched_here = matched
        # Pistas que el usuario dio y este candidato NO cumple. Contarlas
        # aparte es lo que evita el "1.00 de confianza" sobre el jardin del
        # frente cuando preguntaron por el de atras.
        unmet = 0

        if kind_hits.any?
          if kind_hits.include?(e['kind'])
            score += 2.0
          else
            score -= 1.5
          end
        end

        # A hit on the thing's own NAME beats a hit on its kind vocabulary.
        # Every outdoor area answers to "jardin" through KIND_ES, so without
        # this "el jardín" tied them all and returned the front access court.
        if e['name']
          nm = fold(e['name']).split(' ')
          extra = tokens.count { |t| nm.any? { |h| token_match?(t, h) } }
          if extra.positive?
            score += extra * 1.0
            why << "named #{e['name']}"
          end
        end

        if (want_big || want_small) && max_size.positive?
          rel = sizes[e['slug']].to_f / max_size
          rel = 1.0 - rel if want_small
          score += rel * 1.5
          if score > 0.5
            why << (want_big ? "largest of its kind (#{sizes[e['slug']].round(1)})"
                             : "smallest of its kind (#{sizes[e['slug']].round(1)})")
          end
        end

        if lvl_hits.any?
          if lvl_hits.include?(e['level'])
            score += 2.0
            why << "on #{level_name[e['level']] || e['level']}"
          else
            score -= 1.5
            unmet += 1
          end
        end
        if side_hits.any?
          if side_hits.include?(e['side'])
            score += 2.0
            why << "on the #{e['side']} side"
          else
            score -= 1.5
            unmet += 1
            why << "NO on the side you asked for — this one is #{e['side']}"
          end
        end
        { 'e' => e, 'score' => score, 'why' => why,
          'used' => [(matched_here + consumed).uniq.length - unmet, 0].max,
          'missed' => tokens - matched_here - consumed }
      end

      # Si el usuario NOMBRO un tipo, no se le contesta con otro. Antes era
      # una penalizacion blanda, y "el jardin de atras" -que en este modelo no
      # existe, el unico exterior esta al frente- devolvia una ventana con
      # media confianza. Vale mucho mas decir "no hay jardin atras, el que
      # tengo esta al frente" que entregar algo del tipo equivocado.
      pool = kind_hits.any? ? scored.select { |x| kind_hits.include?(x['e']['kind']) } : scored
      best = pool.select { |s| s['score'] > 0.5 }.sort_by { |s| -s['score'] }

      # Nada del tipo pedido paso los filtros, pero el tipo SI existe en el
      # modelo: eso no es "no encontre nada", es "no hay uno asi" — y lo util
      # es ofrecer los que si hay.
      if best.empty? && kind_hits.any?
        same_kind = candidates.select { |e| kind_hits.include?(e['kind']) }
        unless same_kind.empty?
          alt = same_kind.sort_by { |e| -(e['area_m2'] || 0).to_f }.first(3).map do |e|
            { 'slug' => e['slug'], 'kind' => e['kind'], 'level' => e['level'],
              'side_es' => e['side_es'], 'name' => e['name'],
              'area_m2' => e['area_m2'] }.compact
          end
          return { 'query' => params['query'], 'surveyed' => true,
                   'stale' => brief['edit_seq'] != Versioning.seq,
                   'matches' => [], 'ambiguous' => false,
                   'found_of_this_kind' => same_kind.length,
                   'alternatives' => alt,
                   'ask' => "no hay ninguno que cumpla toda la descripcion, pero " \
                            "si hay #{same_kind.length} de ese tipo en el modelo. " \
                            'Ofrecele estos y pregunta cual queria.' }
        end
      end
      top_score = best.empty? ? 0.0 : best.first['score'].to_f
      top = best.first(limit).map do |s|
        e = s['e']
        {
          'slug' => e['slug'], 'kind' => e['kind'], 'level' => e['level'],
          'level_name' => level_name[e['level']],
          'side' => e['side'], 'side_es' => e['side_es'],
          'name' => e['name'],
          # B4: find devolvia el ancho pero no el alto, asi que no podia
          # contestar "cual es la mas grande Y cuanto mide" sin una segunda
          # llamada. Va la medida completa.
          'area_m2' => e['area_m2'] || (e['width_m'] && e['height_m'] ?
                        Util.r(e['width_m'] * e['height_m'], 2) : nil),
          'width_m' => e['width_m'], 'height_m' => e['height_m'],
          'sill_m' => e['sill_m'],
          'pid' => e['pid'], 'opening_id' => e['opening_id'],
          'point' => e['point'], 'z' => e['z'],
          # La confianza mezcla DOS cosas, y antes solo miraba una: que tan
          # arriba quedo respecto del resto, y QUE PARTE DE LA PREGUNTA se
          # llego a usar. Solo con lo primero, el mejor resultado siempre
          # salia en 1.00 — "la ventana de la recamara de mi hija" contestaba
          # con seguridad total habiendo entendido una palabra de tres. En una
          # junta con cliente ese es el error que cuesta caro: no es no saber,
          # es no avisar que no se sabe.
          'confidence' => Util.r(
            (top_score.positive? ? s['score'] / top_score : 0) *
            (tokens.empty? ? 1.0 : s['used'].to_f / tokens.length), 2),
          'not_understood' => (s['missed'].empty? ? nil : s['missed']),
          'why' => s['why'].join('; ')
        }.compact
      end

      tie = top.length > 1 && (best[0]['score'] - best[1]['score']).abs < 0.6

      # "Ambiguous" is the wrong word for six exterior walls on Nivel 1. They
      # are not rival interpretations of the question - they are the answer,
      # and the user probably wants all of them. Say how many there are and
      # let the agent ask whether it is one or the set, instead of flagging
      # uncertainty it does not actually have.
      kinds  = top.map { |m| m['kind'] }.uniq
      lvls   = top.map { |m| m['level'] }.uniq
      homogeneous = top.length > 1 && kinds.length == 1 && lvls.length == 1

      res = { 'query' => params['query'], 'surveyed' => true,
              'stale' => brief['edit_seq'] != Versioning.seq,
              'matches' => top,
              'ambiguous' => (tie && !homogeneous) || lvl_ambiguous }
      if homogeneous
        total = best.count { |s| s['e']['kind'] == kinds[0] && s['e']['level'] == lvls[0] }
        res['group'] = { 'kind' => kinds[0], 'level' => lvls[0], 'count' => total }
        res['ask'] = "#{total} #{kinds[0]} on #{level_name[lvls[0]] || lvls[0]} match. " \
                     'Ask whether the user means all of them or one in particular; ' \
                     'locate(ref:) shows any single one.'
      end
      if lvl_ambiguous
        res['ask'] = 'In Mexico "segundo piso" can mean the level above the ground ' \
                     'floor (N1) or the one above that (N2). Both are offered — ask ' \
                     'the user which they mean, then store it in the project brief.'
      elsif tie && !homogeneous
        res['ask'] = 'Two candidates score almost the same. Use locate() to show ' \
                     'the top one and ask the user to confirm before editing.'
      elsif top.empty?
        res['ask'] = 'Nothing matched. describe_building() lists what this model ' \
                     'actually contains, in the names Archie assigned.'
      end
      res
    end

    # The compact orientation an agent reads at the start of a session, in
    # place of an unfiltered list_openings dump (DESIGN-01: one such call
    # returned ~180 verbose objects and swallowed the context window).
    def self.describe(params = {})
      model = Sketchup.active_model
      brief = read_brief(model)
      unless brief
        return { 'surveyed' => false,
                 'note' => 'no survey stored in this model — call survey_model first' }
      end
      out = {
        'model' => brief['model'],
        'levels' => brief['levels'].map do |l|
          { 'id' => l['id'], 'name' => l['name'], 'ffl' => l['ffl'],
            'rooms' => brief['rooms'].count { |r| r['level'] == l['id'] } }
        end,
        'orientation' => brief['orientation'],
        'built_area_m2' => brief['built_area_m2'],
        'outdoor' => brief['outdoor']['areas'],
        'counts' => brief['counts'],
        'anomalies' => brief['anomalies'].length,
        'coverage' => (brief['coverage'] || {}).reject { |k, _| k == 'unclassified_objects' },
        'stale' => brief['edit_seq'] != Versioning.seq
      }
      if params.fetch('include_rooms', true)
        out['rooms'] = brief['rooms'].map do |r|
          { 'slug' => r['slug'], 'level' => r['level'], 'name' => r['name'],
            'area_m2' => r['area_m2'], 'confidence' => r['confidence'] }.compact
        end
      end
      out['note'] = 'names like VENT-N1-03 work anywhere a pid or opening_id ' \
                    'does; locate(ref:) points the camera at one'
      out
    end

    def self.audit(_params = {})
      model = Sketchup.active_model
      brief = read_brief(model)
      unless brief
        return { 'surveyed' => false,
                 'note' => 'no survey stored — call survey_model first' }
      end
      # B8: antes devolvia la lista de anomalias tal cual, con un `detail` que
      # solo repetia el kind y el slug — no aportaba nada sobre survey_model, y
      # perdia el `why` legible que el propio survey si tenia. Ahora agrupa por
      # tipo, recupera la explicacion del elemento, y dice explicitamente
      # "sin hallazgos" en las categorias que reviso y salieron limpias:
      # callar una categoria se lee como que no se reviso.
      by_slug = {}
      (brief['elements'] + brief['rooms']).each { |e| by_slug[e['slug']] = e }

      findings = brief['anomalies'].map do |a|
        el = by_slug[a['slug']]
        a.merge('why' => el && el['why'],
                'kind_of_element' => el && el['kind'],
                'level' => el && el['level'],
                'size' => el && (el['area_m2'] || el['width_m'])).compact
      end
      groups = findings.group_by { |f| f['kind'] }
                       .transform_values(&:length)

      checked = { 'duplicate_slab' => 'losas duplicadas encimadas',
                  'negative_sill' => 'antepechos por debajo del piso',
                  'zero_thickness' => 'geometria degenerada',
                  'thin_host' => 'huecos en un soporte muy delgado',
                  'tiny_enclosed_space' => 'recintos sellados demasiado chicos' }
      clean = checked.reject { |k, _| groups.key?(k) }.values

      { 'findings' => findings,
        'count' => findings.length,
        'by_kind' => groups,
        'checked_and_clean' => clean,
        'stale' => brief['edit_seq'] != Versioning.seq,
        'note' => 'solo lectura. Cada hallazgo nombra su elemento; locate(ref:) ' \
                  'lo pone en pantalla. `checked_and_clean` son las categorias ' \
                  'que se revisaron y salieron limpias.' }
    end

    # Remove exactly the names Archie wrote, and nothing the architect wrote.
    def self.unname(_params = {})
      model = Sketchup.active_model
      n = 0
      model.start_operation('Archie: remove assigned names', true)
      begin
        Util.containers(model).each do |c|
          next if c[:root]
          e = c[:entity]
          next unless e.get_attribute(EDICT, 'named_by_archie')
          # Belt and braces on top of the flag: only remove the EXACT string
          # Archie wrote. If the name differs, someone renamed it since and
          # that name is theirs to keep.
          written = (e.get_attribute(EDICT, 'archie_name') ||
                     e.get_attribute(EDICT, 'slug')).to_s
          next if written.empty? || e.name.to_s != written
          e.name = ''
          e.set_attribute(EDICT, 'named_by_archie', false)
          e.set_attribute(EDICT, 'archie_name', '')
          n += 1
        end
        model.commit_operation
        Versioning.bump!
      rescue StandardError => err
        model.abort_operation
        raise err
      end
      { 'removed' => n,
        'note' => 'attribute data kept; only the visible Outliner names Archie ' \
                  'added were cleared' }
    end
  end
end
