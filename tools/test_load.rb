# ¿Carga la extensión? — sin SketchUp.
#
#   ruby tools/test_load.rb
#
# Por qué existe: `ruby -c` sólo comprueba sintaxis. Un error de CARGA —una
# constante usada antes de definirse, un require_relative mal puesto, un
# `include` de un módulo que no existe— pasa la sintaxis y revienta cuando
# SketchUp arranca. Y ahí el síntoma es el peor posible: la extensión
# simplemente no aparece en el menú, sin un error que alguien lea.
#
# Esto se descubrió al empaquetar la 0.5.1 con SketchUp ya cerrado: no había
# forma de saber si el .rbz que se estaba mandando arrancaba siquiera.
#
# El stub es deliberadamente mínimo. No simula SketchUp: sólo da los nombres
# que los archivos tocan EN TIEMPO DE CARGA (superclases de observadores,
# constantes de clase). Si un archivo necesita más que esto para cargar, está
# haciendo trabajo en la carga que debería hacer al llamarse.
# `load` vuelve a ejecutar archivos que `require_relative` ya trajo, y Ruby
# avisa de cada constante redefinida. Es ruido esperado de este metodo de
# prueba, no un problema del codigo.
$VERBOSE = nil

module Sketchup
  class ModelObserver; end
  class AppObserver; end
  class Face; end
  class Group; end
  class ComponentInstance; end
  class Edge; end
  class Vertex; end
  class Entities; end
  class Model; end
  class Selection; end
  def self.active_model; nil; end
  def self.version; '25.0'; end
  def self.add_observer(_o); end
end

module Geom
  class Transformation; end
  class Point3d; end
  class Vector3d; end
end

module UI
  def self.menu(_n); Menu.new; end
  def self.start_timer(_s, _r = false); 0; end
  def self.messagebox(_m); end
  class Menu
    def add_submenu(_n); Menu.new; end
    def add_item(_n); 0; end
  end
end

FAILS = []
ROOT = File.expand_path('../extension/archie_mcp', __dir__)

# En orden de dependencias. server.rb arrastra a todos los demás, así que si
# carga él, cargan todos — pero se prueban uno por uno para que el que falle
# se nombre solo en vez de esconderse detrás del último.
%w[util grid config versioning introspect edit create survey server].each do |m|
  path = File.join(ROOT, "#{m}.rb")
  begin
    load path
    puts format('[PASS] carga %s.rb', m)
  rescue ScriptError, StandardError => e
    puts format('[FAIL] carga %s.rb -> %s: %s', m, e.class, e.message)
    FAILS << m
  end
end

# Las constantes y métodos que el resto del sistema da por hechos. Que el
# archivo cargue no basta: si un módulo carga pero no define lo que otros
# llaman, el fallo aparece en la primera petición del usuario.
{
  'Archie::Server::VERSION' => -> { Archie::Server::VERSION },
  'Archie::Grid::Raster' => -> { Archie::Grid::Raster },
  'Archie::Survey::SCHEMA' => -> { Archie::Survey::SCHEMA },
  'Archie::Introspect.loose_surfaces' => -> { Archie::Introspect.method(:loose_surfaces) },
  'Archie::Introspect.ffl_for' => -> { Archie::Introspect.method(:ffl_for) },
  'Archie::Edit.resize_opening' => -> { Archie::Edit.method(:resize_opening) },
  'Archie::Edit.merge_openings' => -> { Archie::Edit.method(:merge_openings) },
  'Archie::Survey.build' => -> { Archie::Survey.build_placeholder rescue Archie::Survey.method(:build) },
  'Archie::Server#apply_ref' => -> { Archie::Server.instance_method(:apply_ref) }
}.each do |name, probe|
  begin
    probe.call
    puts format('[PASS] existe %s', name)
  rescue NameError => e
    puts format('[FAIL] falta %s -> %s', name, e.message)
    FAILS << name
  end
end

# Las dos versiones que tienen que ir juntas: la del .rbz y la del paquete
# Python. Se han desincronizado antes, y el síntoma es una sesión entera de
# pruebas midiendo la versión anterior sin que nada falle.
rb_v = Archie::Server::VERSION
py = File.read(File.expand_path('../server/archie_mcp/__init__.py', __dir__))
py_v = py[/__version__ = "([^"]+)"/, 1]
ok = rb_v == py_v
puts format('[%s] extensión %s == servidor %s', ok ? 'PASS' : 'FAIL', rb_v, py_v)
FAILS << 'versiones desincronizadas' unless ok

puts
if FAILS.empty?
  puts 'ALL PASS'
else
  puts "FALLOS (#{FAILS.length}):"
  FAILS.each { |f| puts "  - #{f}" }
  exit 1
end
