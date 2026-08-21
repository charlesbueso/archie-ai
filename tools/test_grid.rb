# Offline tests for the occupancy grid — no SketchUp, no model, no socket.
#
#   ruby tools/test_grid.rb
#
# Room detection is the part of the semantic layer most likely to be wrong on
# a model we have never seen, so it is the part that must be testable without
# that model open. Every case here is a house drawn in numbers.
require_relative '../extension/archie_mcp/grid'

FAILS = []

def check(label, cond, detail = '')
  puts format('[%s] %s %s', cond ? 'PASS' : 'FAIL', label, detail)
  FAILS << label unless cond
end

def near(a, b, tol)
  (a - b).abs <= tol
end

G = Archie::Grid

# A 10 x 8 m house, 0.2 m walls, split by one interior partition at x = 6.
# Rooms should come out ~6x8 and ~4x8 less wall thickness.
def house(cell = 0.1, wall = 0.2)
  r = G::Raster.new([0.0, 0.0, 10.0, 8.0], cell)
  r.mark_rect(0, 0, 10, wall)            # south
  r.mark_rect(0, 8 - wall, 10, 8)        # north
  r.mark_rect(0, 0, wall, 8)             # west
  r.mark_rect(10 - wall, 0, 10, 8)       # east
  r.mark_rect(6, 0, 6 + wall, 8)         # partition
  r.flood_outside!
  r
end

r = house
rooms = r.components(G::EMPTY, 1.0)
check('two rooms found in a two-room house', rooms.length == 2,
      "-> #{rooms.map { |x| x[:area].round(1) }}")

big, small = rooms
# Exact geometry: clear span 5.8 x 7.6 = 44.08 and 3.6 x 7.6 = 27.36. The
# tolerance is deliberately tight — a room area that drifts is how an
# architect loses trust in the whole survey, and the grid is capable of
# getting within a few percent, so it should be held to that.
check('big room area matches the real 44.08 m2', near(big[:area], 44.08, 0.9),
      "-> #{big[:area].round(2)}")
check('small room area matches the real 27.36 m2', near(small[:area], 27.36, 0.9),
      "-> #{small[:area].round(2)}")

check('outside was flooded', r.count(G::OUTSIDE) > 0)
check('rooms are NOT connected to outside',
      rooms.none? { |x| x[:area] > 60 })

# Exterior vs interior wall: the whole distinction, with no perimeter polygon.
check('south wall reads as exterior', r.touches_outside?(0, 0, 10, 0.2))
check('partition reads as interior', !r.touches_outside?(6, 0.5, 6.2, 7.5))

# --- the corner pinhole: the bug that would merge every room into one -------
# Two walls meeting at a corner leave a diagonal gap between cell centres. An
# 8-connected flood squeezes through it; a 4-connected one cannot.
tight = G::Raster.new([0.0, 0.0, 4.0, 4.0], 0.1)
tight.mark_rect(0, 0, 4, 0.1)
tight.mark_rect(0, 3.9, 4, 4)
tight.mark_rect(0, 0, 0.1, 4)
tight.mark_rect(3.9, 0, 4, 4)
tight.flood_outside!
inner = tight.components(G::EMPTY, 0.5)
check('a sealed box stays sealed (no diagonal leak)', inner.length == 1,
      "-> #{inner.length} region(s), #{inner.first && inner.first[:area].round(2)} m2")
check('sealed box area matches the real 14.44 m2',
      inner.first && near(inner.first[:area], 14.44, 0.5),
      "-> #{inner.first && inner.first[:area].round(2)}")

# --- zero-thickness walls (surface-modelled houses) ------------------------
# modern-house.skp models a wall as a single plane with no thickness at all.
# Marked without growth it cannot seal; mark_segment pads to one cell.
flat = G::Raster.new([0.0, 0.0, 6.0, 6.0], 0.1)
flat.mark_segment(0, 0, 6, 0, 0.0)
flat.mark_segment(0, 6, 6, 6, 0.0)
flat.mark_segment(0, 0, 0, 6, 0.0)
flat.mark_segment(6, 0, 6, 6, 0.0)
flat.flood_outside!
sealed = flat.components(G::EMPTY, 0.5)
check('zero-thickness walls still seal a room', sealed.length == 1,
      "-> #{sealed.length} region(s)")

# --- diagonal wall ---------------------------------------------------------
diag = G::Raster.new([0.0, 0.0, 6.0, 6.0], 0.1)
diag.mark_segment(0, 0, 6, 0, 0.2)
diag.mark_segment(0, 0, 0, 6, 0.2)
diag.mark_segment(0, 6, 6, 0, 0.2) # hypotenuse
diag.flood_outside!
tri = diag.components(G::EMPTY, 0.5)
check('a diagonal wall encloses a triangle', tri.length == 1,
      "-> #{tri.length} region(s), #{tri.first && tri.first[:area].round(1)} m2")
check('triangle area is about half the square',
      tri.first && near(tri.first[:area], 16.0, 4.0),
      "-> #{tri.first && tri.first[:area].round(1)}")

# --- inner_point must land INSIDE an L-shaped room -------------------------
# The centroid of an L falls in the notch, outside the room. A camera aimed
# there looks at a wall, which is exactly the "six clicks to find a window"
# failure we are trying to end.
l = G::Raster.new([0.0, 0.0, 10.0, 10.0], 0.2)
l.mark_rect(0, 0, 10, 0.2)
l.mark_rect(0, 0, 0.2, 10)
l.mark_rect(0, 9.8, 10, 10)
l.mark_rect(9.8, 0, 10, 10)
l.mark_rect(4, 4, 10, 10)              # the bite out of the square
l.flood_outside!
lroom = l.components(G::EMPTY, 1.0).first
pt = l.inner_point(lroom[:cells])
inside = lroom[:cells].include?([l.ix_of(pt[:point][0]), l.iy_of(pt[:point][1])])
check('inner_point lands inside an L-shaped room', inside,
      "-> #{pt[:point].map { |v| v.round(2) }} clearance #{pt[:clearance].round(2)}m")

# --- inner_point must stay LINEAR ------------------------------------------
# The naive version (grow a square ring per cell until it stops fitting) is
# O(cells x radius^2). It ran fine on small test rooms and then froze SketchUp
# solid on a ~100k-cell open region, which had to be force-quit. Any regression
# to a per-cell scan that grows with room size will hang here instead of on a
# user's machine.
big = G::Raster.new([0.0, 0.0, 40.0, 40.0], 0.1)
big.mark_rect(0, 0, 40, 0.2)
big.mark_rect(0, 39.8, 40, 40)
big.mark_rect(0, 0, 0.2, 40)
big.mark_rect(39.8, 0, 40, 40)
big.flood_outside!
hall = big.components(G::EMPTY, 1.0).first
t0 = Time.now
bp = big.inner_point(hall[:cells])
elapsed = Time.now - t0
check('inner_point on a 150k-cell region stays fast', elapsed < 3.0,
      "-> #{hall[:cells].length} cells in #{elapsed.round(2)}s")
# The deepest point of a 39.6 x 39.6 room is its middle, ~19.8m from any wall.
check('inner_point finds the true centre of a big open room',
      near(bp[:point][0], 20.0, 0.6) && near(bp[:point][1], 20.0, 0.6),
      "-> #{bp[:point].map { |v| v.round(2) }}")
check('reported clearance is honest', near(bp[:clearance], 19.8, 0.6),
      "-> #{bp[:clearance].round(2)}m")

# Clearance must never overstate how far the point is from a wall - a corridor
# is the case where a dropped mask neighbour shows up.
corr = G::Raster.new([0.0, 0.0, 12.0, 3.0], 0.1)
corr.mark_rect(0, 0, 12, 0.2)
corr.mark_rect(0, 2.8, 12, 3)
corr.mark_rect(0, 0, 0.2, 3)
corr.mark_rect(11.8, 0, 12, 3)
corr.flood_outside!
cp = corr.inner_point(corr.components(G::EMPTY, 1.0).first[:cells])
check('a 2.6m-wide corridor reports ~1.3m clearance, not more',
      cp[:clearance] <= 1.35, "-> #{cp[:clearance].round(2)}m")

# --- sides are relative to the front, not to world axes --------------------
fp = [0.0, 0.0, 10.0, 10.0]
check('with front -Y, a region to the south is the front',
      G.side_of([5.0, -5.0], fp, '-Y') == 'front')
check('with front -Y, a region to the north is the back',
      G.side_of([5.0, 15.0], fp, '-Y') == 'back')
check('with front +X, a region to the east is the front',
      G.side_of([15.0, 5.0], fp, '+X') == 'front')
check('with front +X, a region to the north is the left',
      G.side_of([5.0, 15.0], fp, '+X') == 'left')
check('with front +Y, a region to the south is the back',
      G.side_of([5.0, -5.0], fp, '+Y') == 'back')

# --- resolution guard ------------------------------------------------------
c = G.cell_size_for(200.0, 200.0)
check('cell size grows on a huge site to stay under the cell cap',
      c > G::MIN_CELL && (200.0 / c) * (200.0 / c) <= G::MAX_CELLS + 1,
      "-> #{c.round(3)}m")
check('cell size stays fine on a normal house',
      G.cell_size_for(20.0, 15.0) == G::MIN_CELL)

puts
if FAILS.empty?
  puts 'ALL PASS'
else
  puts "FAILURES (#{FAILS.length}):"
  FAILS.each { |f| puts "  - #{f}" }
  exit 1
end
