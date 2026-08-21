# Offline tests for the semantic layer's REASONING — no SketchUp, no model.
#
#   ruby tools/test_survey.rb
#
# The geometry half needs SketchUp. The judgement half does not, and the
# judgement half is what decides whether Omar's sentence finds the right wall:
# how storeys get named, how Spanish is matched, and when Archie should admit
# it does not know and ask instead of guessing.
#
# A minimal SketchUp stub stands in for the API so the real survey.rb loads
# unmodified — these are the shipping code paths, not copies of them.
module Sketchup
  class ModelObserver; end
  class AppObserver; end
  class Face; end
  class Group; end
  class ComponentInstance; end
  class Edge; end
  def self.active_model
    @model
  end

  def self.active_model=(m)
    @model = m
  end
end

module Geom
  class Transformation; end
  class Point3d; end
  class Vector3d; end
end

require 'json'
require_relative '../extension/archie_mcp/survey'

FAILS = []

def check(label, cond, detail = '')
  puts format('[%s] %s %s', cond ? 'PASS' : 'FAIL', label, detail)
  FAILS << label unless cond
end

S = Archie::Survey

# --- accent folding: a Mexican product cannot be accent-sensitive -----------
# BUG-11 was this same failure on the Python side. Ruby has no unicodedata, so
# the Ruby half needs its own fold or "recamara" never finds "RECÁMARA".
check('accents fold', S.fold('RECÁMARA') == 'recamara', "-> #{S.fold('RECÁMARA')}")
check('ñ folds', S.fold('Baño Niño') == 'bano nino', "-> #{S.fold('Baño Niño')}")
check('punctuation and case normalise',
      S.fold('  Sala-Comedor!! ') == 'sala comedor', "-> '#{S.fold('  Sala-Comedor!! ')}'")

# --- names SketchUp invented carry no meaning and must not be adopted -------
check('Group#212 is generic', S.generic_name?('Group#212'))
check('empty is generic', S.generic_name?(''))
check('Layer0 is generic', S.generic_name?('Layer0'))
check('RECAMARA 1 is NOT generic', !S.generic_name?('RECAMARA 1'))
check("an architect's own name is NOT generic", !S.generic_name?('Muro fachada norte'))

# --- a name is only adopted if it NAMES A ROOM -----------------------------
# Live on modern-house.skp a lounge was labelled "RPS_lamp_glow": the glow
# volume really did fill the room, so size alone could not reject it. A
# confidently wrong room name is worse than none — the geometric slug is
# honest, a lamp masquerading as a bedroom is not.
check('RECÁMARA 1 names a room', S.room_word?('RECÁMARA 1'))
check('accented and unaccented both count', S.room_word?('recamara principal'))
check('BAÑO names a room', S.room_word?('BAÑO 2'))
check('English labels count too', S.room_word?('Master Bedroom'))
check('a product name does NOT name a room', !S.room_word?('RPS_lamp_glow'))
check('a furniture part does NOT name a room', !S.room_word?('Door Architrave#1'))
check('a material name does NOT name a room', !S.room_word?('Glass_Clear_02'))
check('a room word must be a whole word, not a substring',
      !S.room_word?('salamander'), '-> "salamander" must not match "sala"')
check('assemblies get a meaningful slug, not ELEM',
      S.slug_for('ASSEMBLY', 'PB', 6) == 'VANO-PB-06',
      "-> #{S.slug_for('ASSEMBLY', 'PB', 6)}")

# --- storey naming ---------------------------------------------------------
# The real failure this fixes: the test house reports seven raw z-levels, three
# of which are the same ground floor with interior steps. "Segundo piso" then
# points confidently at the wrong place.
module Archie
  module Introspect
    def self.floor_levels_detail(_model, _conts = nil)
      @stub
    end

    def self.stub=(v)
      @stub = v
    end
  end
end

Archie::Introspect.stub = [
  { z: 0.0, run: 90.0 }, { z: 0.32, run: 40.0 }, { z: 0.62, run: 25.0 },
  { z: 3.57, run: 88.0 }, { z: 6.487, run: 12.0 }
]
levels = S.human_levels(nil, nil)
check('three raw ground levels collapse into one Planta Baja',
      levels.length == 3, "-> #{levels.map { |l| l['id'] }.join(', ')}")
check('ground floor is PB', levels[0]['id'] == 'PB' && levels[0]['name'] == 'Planta Baja')
check('PB keeps its sub-levels as variants',
      levels[0]['ffl_variants'] == [0.0, 0.32, 0.62],
      "-> #{levels[0]['ffl_variants']}")
check('first floor is N1 at 3.57', levels[1]['id'] == 'N1' && levels[1]['ffl'] == 3.57)
check('the near-empty top level is named Azotea',
      levels[2]['id'] == 'AZ' && levels[2]['name'] == 'Azotea',
      "-> #{levels[2]['id']}")

# A level carrying as much wall as the one below is a real storey, not a roof.
Archie::Introspect.stub = [{ z: 0.0, run: 90.0 }, { z: 3.0, run: 85.0 }]
l2 = S.human_levels(nil, nil)
check('a fully-walled top level stays a storey, not an Azotea',
      l2[1]['id'] == 'N1', "-> #{l2[1]['id']}")

# A basement reads as negative, not as the ground floor.
Archie::Introspect.stub = [{ z: -2.8, run: 40.0 }, { z: 0.0, run: 90.0 }, { z: 3.0, run: 85.0 }]
l3 = S.human_levels(nil, nil)
check('a level below grade becomes S1, and PB stays at 0.0',
      l3[0]['id'] == 'S1' && l3[1]['id'] == 'PB',
      "-> #{l3.map { |l| l['id'] }.join(', ')}")

# A low kerb or planter edge is an FFL candidate but NOT a storey. Admitting
# one steals the name "Planta Baja" and shifts every storey the user names by
# one - the exact failure seen live on modern-house.skp, where a 12m run at
# z=0.15 sat under two floors carrying ~98m each.
Archie::Introspect.stub = [
  { z: 0.15, run: 12.3 }, { z: 1.95, run: 98.5 }, { z: 4.95, run: 96.0 }
]
lk = S.human_levels(nil, nil)
check('a low kerb does not become the ground floor',
      lk.length == 2 && lk[0]['ffl'] == 1.95 && lk[0]['id'] == 'PB',
      "-> #{lk.map { |l| "#{l['id']}@#{l['ffl']}" }.join(', ')}")
check('the rejected level is reported, not hidden',
      lk[0]['minor_levels'] && lk[0]['minor_levels'][0]['z'] == 0.15,
      "-> #{lk[0]['minor_levels'].inspect}")

# --- level_for -------------------------------------------------------------
check('an opening at 3.9m belongs to N1',
      S.level_for(3.9, l3)['id'] == 'N1')
check('an opening at 0.1m belongs to PB',
      S.level_for(0.1, l3)['id'] == 'PB')

# --- slugs -----------------------------------------------------------------
check('window slug reads like a name', S.slug_for('WINDOW', 'N1', 3) == 'VENT-N1-03')
check('balcony slug reads like a name', S.slug_for('BALCONY', 'PB', 1) == 'BALC-PB-01')
check('both wall kinds share the MURO prefix',
      S.slug_for('EXTERIOR_WALL', 'AZ', 12) == 'MURO-AZ-12' &&
      S.slug_for('INTERIOR_WALL', 'AZ', 12) == 'MURO-AZ-12')

# --- the Mexican ordinal problem, stated rather than guessed ---------------
hits, ambiguous = S.level_hints(%w[el segundo piso])
check('"segundo piso" offers BOTH readings', hits.sort == %w[N1 N2],
      "-> #{hits.sort.join(', ')}")
check('"segundo piso" is flagged ambiguous', ambiguous)
hits2, amb2 = S.level_hints(%w[planta baja])
check('"planta baja" is unambiguous', hits2 == ['PB'] && !amb2)

# --- find(): ranking, reasons, and knowing when to ask ---------------------
BRIEF = {
  'schema' => 1, 'edit_seq' => 7, 'model' => 'casa',
  'levels' => [{ 'id' => 'PB', 'name' => 'Planta Baja', 'ffl' => 0.0 },
               { 'id' => 'N1', 'name' => 'Nivel 1', 'ffl' => 3.57 }],
  'orientation' => { 'front_axis' => '-Y' },
  'outdoor' => { 'areas' => [] },
  'counts' => {},
  'anomalies' => [],
  'rooms' => [
    { 'slug' => 'ESP-N1-01', 'kind' => 'ROOM', 'level' => 'N1',
      'name' => 'RECÁMARA PRINCIPAL', 'area_m2' => 24.0, 'point' => [3.0, 4.0], 'z' => 3.57 },
    { 'slug' => 'ESP-PB-01', 'kind' => 'ROOM', 'level' => 'PB',
      'name' => 'COCINA', 'area_m2' => 12.0, 'point' => [8.0, 2.0], 'z' => 0.0 }
  ],
  'elements' => [
    { 'slug' => 'BALC-N1-01', 'key' => 's1', 'kind' => 'BALCONY', 'level' => 'N1',
      'side' => 'back', 'side_es' => 'atras', 'pid' => 111, 'point' => [5.0, 12.0], 'z' => 3.57 },
    { 'slug' => 'BALC-N1-02', 'key' => 's2', 'kind' => 'BALCONY', 'level' => 'N1',
      'side' => 'front', 'side_es' => 'frente', 'pid' => 222, 'point' => [5.0, 0.0], 'z' => 3.57 },
    { 'slug' => 'VENT-PB-01', 'key' => 'o1', 'kind' => 'WINDOW', 'level' => 'PB',
      'side' => 'back', 'side_es' => 'atras', 'opening_id' => '80482:1,2,3',
      'pid' => 333, 'width_m' => 1.2, 'point' => [1.0, 12.0], 'z' => 1.5 }
  ]
}.freeze

class FakeModel
  def initialize(brief)
    @brief = brief
  end

  def get_attribute(dict, key)
    return JSON.generate(@brief) if dict == 'archie_survey' && key == 'json'
    nil
  end

  def title
    'casa'
  end
end
Sketchup.active_model = FakeModel.new(BRIEF)

res = S.find('query' => 'el balcon de atras')
top = res['matches'].first
check('"el balcón de atrás" finds the BACK balcony, not the front one',
      top && top['slug'] == 'BALC-N1-01', "-> #{top && top['slug']}")
check('the match explains itself', top && !top['why'].to_s.empty?,
      "-> #{top && top['why']}")
check('the front balcony is ranked below it',
      res['matches'].none? { |m| m['slug'] == 'BALC-N1-02' } ||
      res['matches'].index { |m| m['slug'] == 'BALC-N1-01' } <
      res['matches'].index { |m| m['slug'] == 'BALC-N1-02' })

check('accents are optional in a query',
      S.find('query' => 'balcón atrás')['matches'].first['slug'] == 'BALC-N1-01')

r2 = S.find('query' => 'la recamara principal')
check('"la recamara principal" finds the named room',
      r2['matches'].first && r2['matches'].first['slug'] == 'ESP-N1-01',
      "-> #{r2['matches'].first && r2['matches'].first['slug']}")

r3 = S.find('query' => 'ventana de atras de la planta baja')
check('a window query narrowed by level and side resolves',
      r3['matches'].first && r3['matches'].first['slug'] == 'VENT-PB-01',
      "-> #{r3['matches'].first && r3['matches'].first['slug']}")

r4 = S.find('query' => 'el balcon del segundo piso')
check('an ambiguous storey is reported, not guessed away', r4['ambiguous'])
check('and it tells the agent what to ask', !r4['ask'].to_s.empty?)

r5 = S.find('query' => 'la alberca olimpica')
check('a query matching nothing returns nothing, with guidance',
      r5['matches'].empty? && !r5['ask'].to_s.empty?)

# --- resolve(): one handle for slugs, opening ids and pids -----------------
check('resolve finds a slug', S.resolve('BALC-N1-01')['pid'] == 111)
check('resolve is case-insensitive', S.resolve('balc-n1-01')['pid'] == 111)
check('resolve finds an opening id',
      S.resolve('80482:1,2,3')['slug'] == 'VENT-PB-01')
check('resolve finds a bare pid', S.resolve('333')['slug'] == 'VENT-PB-01')
check('resolve returns nil for nonsense, so callers can say so',
      S.resolve('NOPE-99').nil?)
check('resolve reaches rooms too', S.resolve('ESP-PB-01')['name'] == 'COCINA')

# --- staleness must be visible --------------------------------------------
# A cached answer that quietly outlives its geometry is the BUG-01 failure
# mode. find() has to say so rather than answer confidently from stale data.
check('find reports staleness when the model has moved on',
      S.find('query' => 'balcon')['stale'] == true)

puts
if FAILS.empty?
  puts 'ALL PASS'
else
  puts "FAILURES (#{FAILS.length}):"
  FAILS.each { |f| puts "  - #{f}" }
  exit 1
end
