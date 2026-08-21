# 2-D occupancy grid: the one primitive the whole semantic layer stands on.
#
# Rasterise a floor's walls into plan-view cells, flood-fill from outside, and
# four things fall out of the same pass:
#
#   * cells the flood cannot reach are ENCLOSED   -> rooms
#   * a wall cell touching flooded air is outside -> exterior wall
#   * enclosed + wall cells                       -> building footprint
#   * site cells the footprint does not cover     -> garden / patio / access
#
# Deliberately free of any SketchUp dependency: everything here is arithmetic
# on numbers, so `ruby tools/test_grid.rb` exercises it in milliseconds with no
# SketchUp running and no model open. The heuristics deciding what a room IS
# are the part most likely to be wrong on a stranger's model, so they are also
# the part that has to be testable away from the machine holding the model.
#
# Two properties worth knowing before changing anything here:
#
# 1. Cells are marked by RECTANGLE OVERLAP, not centre-in-rectangle. A wall
#    thinner than one cell would otherwise leave diagonal pinholes at corners,
#    the flood would leak through them, and every room in the house would merge
#    into one. Overlap-marking over-thickens walls slightly (rooms read a few
#    percent small) and that is the right trade: the job is identifying which
#    room, not quantity surveying.
#
# 2. A door is a hole in ELEVATION, not in plan, so a wall containing a door is
#    still continuous when projected to plan. Doorways seal themselves and
#    rooms come out as rooms rather than one connected blob. Cased openings cut
#    to the underside of the slab are the exception; they read as one space,
#    which is usually what an architect means anyway.
module Archie
  module Grid
    EMPTY   = 0
    WALL    = 1
    OUTSIDE = 2

    # Ruby walks every cell several times, so cap the total rather than fixing
    # the resolution: a 12 m2 bathroom and a 200 m site want very different
    # cell sizes and both have to stay responsive.
    MAX_CELLS = 400_000
    MIN_CELL  = 0.08 # m - finer than this buys nothing at building scale

    def self.cell_size_for(width, depth, want = MIN_CELL)
      return want if width <= 0 || depth <= 0
      return want if (width / want) * (depth / want) <= MAX_CELLS
      Math.sqrt((width * depth) / MAX_CELLS.to_f)
    end

    class Raster
      attr_reader :nx, :ny, :cell, :min_x, :min_y

      # bounds = [min_x, min_y, max_x, max_y] in metres. A margin ring of empty
      # cells is added on every side so the exterior flood always has somewhere
      # to start - without it a building whose wall sits exactly on the bounds
      # would have no outside at all and every room would read as exterior.
      def initialize(bounds, cell, margin = 3)
        @cell = cell
        @min_x = bounds[0] - cell * margin
        @min_y = bounds[1] - cell * margin
        @nx = (((bounds[2] + cell * margin) - @min_x) / cell).ceil + 1
        @ny = (((bounds[3] + cell * margin) - @min_y) / cell).ceil + 1
        @nx = 1 if @nx < 1
        @ny = 1 if @ny < 1
        @g = Array.new(@nx * @ny, EMPTY)
      end

      def size
        @nx * @ny
      end

      def cell_area
        @cell * @cell
      end

      def at(ix, iy)
        return nil if ix.negative? || iy.negative? || ix >= @nx || iy >= @ny
        @g[iy * @nx + ix]
      end

      def set(ix, iy, v)
        return if ix.negative? || iy.negative? || ix >= @nx || iy >= @ny
        @g[iy * @nx + ix] = v
      end

      # Cell index of a coordinate.
      #
      # The snap is not defensive padding, it is load-bearing. Architecture is
      # full of coordinates that land exactly on a cell boundary, and in binary
      # (6.0 + 0.3) / 0.1 evaluates to 62.999999999999996, which floors to the
      # cell BELOW the one it belongs to. Unsnapped, every wall lost a cell and
      # a 44.08 m2 room reported 42.75.
      BOUNDARY_TOL = 1e-9

      def snapped(t)
        r = t.round
        (t - r).abs < BOUNDARY_TOL ? r.to_f : t
      end

      def ix_of(x)
        snapped((x - @min_x) / @cell).floor
      end

      def iy_of(y)
        snapped((y - @min_y) / @cell).floor
      end

      # Index of the LAST cell a rectangle ending here occupies. A rect ending
      # exactly on a boundary stops at the previous cell — it does not overlap
      # the next one at all, and claiming it is what made every wall one cell
      # too fat.
      def ix_hi(x)
        t = snapped((x - @min_x) / @cell)
        t == t.floor ? t.to_i - 1 : t.floor
      end

      def iy_hi(y)
        t = snapped((y - @min_y) / @cell)
        t == t.floor ? t.to_i - 1 : t.floor
      end

      def centre_of(ix, iy)
        [@min_x + (ix + 0.5) * @cell, @min_y + (iy + 0.5) * @cell]
      end

      # Mark every cell the rectangle touches (see note 1 in the file header).
      # `grow` fattens the rectangle first, which is how a zero-thickness
      # surface-modelled wall still becomes a sealed barrier.
      def mark_rect(x0, y0, x1, y1, value = WALL, grow = 0.0)
        ax, bx = [x0, x1].minmax
        ay, by = [y0, y1].minmax
        ax -= grow
        ay -= grow
        bx += grow
        by += grow
        # Half-open on the far edge (see ix_hi). A wall running 0.00 -> 0.20 on
        # a 0.10 grid overlaps exactly two cells; treating the far edge as
        # inclusive claimed a third, so every wall was a cell too fat and every
        # room measured short. Partial overlaps still round outward, so a thin
        # wall never loses its seal.
        i0 = ix_of(ax)
        i1 = ix_hi(bx)
        j0 = iy_of(ay)
        j1 = iy_hi(by)
        # A rect thinner than one cell still has to mark the cell it sits in.
        i1 = i0 if i1 < i0
        j1 = j0 if j1 < j0
        return if i1.negative? || j1.negative? || i0 >= @nx || j0 >= @ny
        i0 = 0 if i0.negative?
        j0 = 0 if j0.negative?
        i1 = @nx - 1 if i1 >= @nx
        j1 = @ny - 1 if j1 >= @ny
        (j0..j1).each do |j|
          row = j * @nx
          (i0..i1).each { |i| @g[row + i] = value }
        end
      end

      # A wall given as a centreline segment rather than a box. Diagonal walls
      # are common enough - and the bbox of a diagonal wall would black out the
      # whole room - that stepping along the line is worth it.
      def mark_segment(x0, y0, x1, y1, thickness, value = WALL)
        half = [thickness, @cell].max / 2.0
        len = Math.sqrt(((x1 - x0)**2) + ((y1 - y0)**2))
        steps = [(len / (@cell * 0.5)).ceil, 1].max
        (0..steps).each do |s|
          t = s.to_f / steps
          px = x0 + ((x1 - x0) * t)
          py = y0 + ((y1 - y0) * t)
          mark_rect(px, py, px, py, value, half)
        end
      end

      # Flood EMPTY cells inward from the border. 4-connected on purpose:
      # 8-connected leaks through the diagonal pinhole where two walls meet at
      # a corner, which merges a room with the garden.
      def flood_outside!
        stack = []
        (0...@nx).each do |i|
          stack << [i, 0] if at(i, 0) == EMPTY
          stack << [i, @ny - 1] if at(i, @ny - 1) == EMPTY
        end
        (0...@ny).each do |j|
          stack << [0, j] if at(0, j) == EMPTY
          stack << [@nx - 1, j] if at(@nx - 1, j) == EMPTY
        end
        until stack.empty?
          ix, iy = stack.pop
          next unless at(ix, iy) == EMPTY
          set(ix, iy, OUTSIDE)
          stack << [ix - 1, iy] if at(ix - 1, iy) == EMPTY
          stack << [ix + 1, iy] if at(ix + 1, iy) == EMPTY
          stack << [ix, iy - 1] if at(ix, iy - 1) == EMPTY
          stack << [ix, iy + 1] if at(ix, iy + 1) == EMPTY
        end
        self
      end

      # Connected runs of `value`, largest first. Each carries enough geometry
      # for the caller to name it and point a camera at it.
      def components(value = EMPTY, min_area = 0.0)
        seen = Array.new(@nx * @ny, false)
        out = []
        (0...@ny).each do |j|
          (0...@nx).each do |i|
            k0 = (j * @nx) + i
            next if seen[k0] || @g[k0] != value
            cells = []
            stack = [[i, j]]
            seen[k0] = true
            until stack.empty?
              cx, cy = stack.pop
              cells << [cx, cy]
              [[cx - 1, cy], [cx + 1, cy], [cx, cy - 1], [cx, cy + 1]].each do |(ax, ay)|
                next if ax.negative? || ay.negative? || ax >= @nx || ay >= @ny
                k = (ay * @nx) + ax
                next if seen[k] || @g[k] != value
                seen[k] = true
                stack << [ax, ay]
              end
            end
            area = cells.length * cell_area
            next if area < min_area
            xs = cells.map { |c| c[0] }
            ys = cells.map { |c| c[1] }
            lo = centre_of(xs.min, ys.min)
            hi = centre_of(xs.max, ys.max)
            cix = (xs.sum.to_f / xs.length).round
            ciy = (ys.sum.to_f / ys.length).round
            out << {
              cells: cells, area: area,
              bbox: [lo[0] - (@cell / 2), lo[1] - (@cell / 2),
                     hi[0] + (@cell / 2), hi[1] + (@cell / 2)],
              centroid: centre_of(cix, ciy)
            }
          end
        end
        out.sort_by { |c| -c[:area] }
      end

      # Deepest interior point of a component - where a camera should aim, and
      # a point guaranteed to be inside an L-shaped room whose centroid is not.
      #
      # Two-pass Chebyshev distance transform: forward pass takes the best of
      # the already-visited neighbours, backward pass does the same in reverse,
      # and every cell then holds its true distance to the nearest cell outside
      # the component. LINEAR in the number of cells.
      #
      # The obvious implementation - for each cell, grow a square ring until it
      # stops fitting - is O(cells x radius^2), which is fine for a bathroom and
      # catastrophic for a big open region. It froze SketchUp outright on a
      # 100k-cell region and had to be force-quit. Any per-cell scan that grows
      # with room size belongs nowhere near this file.
      def inner_point(cells)
        return nil if cells.empty?
        xs = cells.map { |c| c[0] }
        ys = cells.map { |c| c[1] }
        ox = xs.min - 1
        oy = ys.min - 1
        w = xs.max - ox + 2
        h = ys.max - oy + 2
        dist = Array.new(w * h, 0) # 0 = outside the component
        cells.each { |(ix, iy)| dist[((iy - oy) * w) + (ix - ox)] = Float::INFINITY }

        (0...h).each do |j|
          (0...w).each do |i|
            k = (j * w) + i
            next if dist[k].zero?
            best = Float::INFINITY
            best = dist[k - 1] if i.positive?
            up = j.positive? ? dist[k - w] : 0
            best = up if up < best
            diag = (i.positive? && j.positive?) ? dist[k - w - 1] : 0
            best = diag if diag < best
            # Chessboard distance needs the WHOLE half-mask, including the
            # up-right neighbour. Dropping it overestimates clearance on
            # diagonals and can put the camera nearer a wall than reported.
            tr = (i < w - 1 && j.positive?) ? dist[k - w + 1] : 0
            best = tr if tr < best
            dist[k] = best + 1
          end
        end
        best_k = nil
        best_d = -1
        (h - 1).downto(0) do |j|
          (w - 1).downto(0) do |i|
            k = (j * w) + i
            next if dist[k].zero?
            best = dist[k]
            right = i < w - 1 ? dist[k + 1] + 1 : 1
            best = right if right < best
            down = j < h - 1 ? dist[k + w] + 1 : 1
            best = down if down < best
            diag = (i < w - 1 && j < h - 1) ? dist[k + w + 1] + 1 : 1
            best = diag if diag < best
            bl = (i.positive? && j < h - 1) ? dist[k + w - 1] + 1 : 1
            best = bl if bl < best
            dist[k] = best
            if best > best_d
              best_d = best
              best_k = k
            end
          end
        end
        ix = (best_k % w) + ox
        iy = (best_k / w) + oy
        { point: centre_of(ix, iy), clearance: (best_d - 1) * @cell }
      end

      # Does this wall rectangle touch flooded-outside air? That is the whole
      # definition of an exterior wall, and it needs no perimeter polygon, no
      # convex hull, and no assumption that the building is rectangular.
      def touches_outside?(x0, y0, x1, y1, pad = 1)
        i0 = ix_of([x0, x1].min) - pad
        i1 = ix_of([x0, x1].max) + pad
        j0 = iy_of([y0, y1].min) - pad
        j1 = iy_of([y0, y1].max) + pad
        (j0..j1).each do |j|
          (i0..i1).each do |i|
            return true if at(i, j) == OUTSIDE
          end
        end
        false
      end

      def count(value)
        @g.count(value)
      end

      # Debug aid: render as text so a failing fixture is readable in a diff.
      def to_s
        (0...@ny).to_a.reverse.map do |j|
          (0...@nx).map do |i|
            case at(i, j)
            when WALL then '#'
            when OUTSIDE then '.'
            else ' '
            end
          end.join
        end.join("\n")
      end
    end

    # Which side of the building an outdoor region sits on, in the architect's
    # terms rather than world axes. `front_axis` is the direction the main
    # entrance faces, established once per project and stored in the brief.
    SIDE_ES = { 'front' => 'frente', 'back' => 'atras',
                'left' => 'izquierda', 'right' => 'derecha' }.freeze

    def self.side_of(centroid, footprint, front_axis)
      fx = (footprint[0] + footprint[2]) / 2.0
      fy = (footprint[1] + footprint[3]) / 2.0
      dx = centroid[0] - fx
      dy = centroid[1] - fy
      # Rotate the world delta into front-relative space, so the same code
      # serves a house facing any of the four ways.
      f, s = case front_axis
             when '+Y' then [dy, dx]
             when '-Y' then [-dy, -dx]
             when '+X' then [dx, -dy]
             else [-dx, dy] # '-X'
             end
      if f.abs >= s.abs
        f >= 0 ? 'front' : 'back'
      else
        s >= 0 ? 'right' : 'left'
      end
    end
  end
end
