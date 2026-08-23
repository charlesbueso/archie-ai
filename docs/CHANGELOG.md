# Changelog

All notable changes to Archie. Each release records not just what changed but
*what went wrong that made it necessary* — the SketchUp traps are not
discoverable from the docs and cost days each.

---

## v0.5.2 — que entienda como habla un cliente

La versión que se le entrega a los beta. El foco cambió de *"que el modelo
esté bien leído"* a *"que entienda la frase que dice el cliente en la junta"*,
que es lo que la herramienta siempre quiso ser.

### Corregido — lenguaje

- **El español marca el tamaño dentro de la palabra.** *"El ventanal que da al
  jardín"* devolvía una ventana de 0.8 × 0.27 porque *ventanal* se trataba
  como sinónimo neutro. Se resuelve por sufijo —no por lista— recortando y
  comprobando que la raíz sea una palabra conocida, así vale para cualquier
  sustantivo del vocabulario. El mínimo de largo protege palabras que terminan
  igual sin ser derivadas: *salón* no es aumentativo de *sal*.
- **"Piso" en español es planta y es suelo.** *"El cuarto grande del último
  piso"* devolvía una losa de 267 m². Si el usuario nombra un cuarto, habla de
  un espacio.
- **La confianza siempre salía 1.00** en el primer resultado, porque sólo
  medía posición relativa. *"La ventana de la recámara de mi hija"* contestaba
  con seguridad total habiendo entendido una palabra de tres. Ahora mezcla
  posición con **qué parte de la pregunta se usó**, y reporta lo que no
  entendió. En una junta con cliente, no avisar que no sabes es el error que
  cuesta caro.
- **El núcleo manda.** En *"el ventanal que da al jardín"* el usuario pide un
  ventanal; *jardín* dice dónde. Juntando todos los sustantivos como si
  pesaran igual, la respuesta era el jardín de 426 m². En español el núcleo es
  el primer sustantivo; lo que sigue tras *"de"* o *"que da a"* es complemento.
- **Si el usuario nombra un tipo, no se le contesta con otro.** *"El jardín de
  atrás"* —que en el modelo de prueba no existe, el único exterior está al
  frente— devolvía una ventana. Ahora se ofrece lo que sí hay de ese tipo. Y
  si un candidato no cumple una pista que el usuario dio, la confianza baja y
  se dice por qué.

### Documentación

- La guía se reescribió alrededor del **flujo real de trabajo**: conectar un
  modelo de cliente, pegar la transcripción de la junta, ejecutar los cambios
  de la minuta, y experimentar. Con ligas de descarga y una sección de **cómo
  volver a Archie** al día siguiente, que faltaba por completo.
- Se documenta que **Claude Desktop puede pedir activar Archie por
  conversación** — la causa número uno de *"no me funciona"*, y no estaba
  escrita en ningún lado.

---

## v0.5.1 — lo que enseñó una casa de ladera

Primera prueba beta real sobre `hill-house.skp`: un modelo de tres plantas en
pendiente, con terreno modelado y **el 86% de sus muros como caras sueltas en
la raíz**. Produjo un reporte de 17 bugs que resultaron ser **6 causas**.

### Corregido

- **El datum se elegía por encima del vano.** `ffl_for` aceptaba como
  referencia un piso hasta 35 cm *más alto* que el hueco, así que la
  tolerancia puesta para absorber antepechos negativos era la que los
  fabricaba. Ahora el datum tiene que estar a la altura del vano o por debajo,
  y las superficies pisables sueltas (decks, explanadas) cuentan como datum —
  en un modelo de caras sueltas son las únicas superficies que existen.
  *`negative_sill` 15 → 0 · anomalías 25 → 7 · `DOOR` 4 → 18.* La cadena que
  esto rompía: sin puertas en planta baja la orientación caía a su valor por
  defecto y erraba la fachada 90°, arrastrando toda la nomenclatura de lados.
- **Un marco se leía como sistema de parteluces.** La detección de conjuntos
  contaba como "luces internas" a los hermanos casi tan anchos como el propio
  vano, que no son luces: son el mismo hueco visto en otro plano paralelo (la
  cara frontal del marco, la trasera, el vidrio). *`ASSEMBLY` 32 → 15, con 17
  vanos devueltos a `resize_opening`.*
- **El terreno se clasificaba como losa de piso.** Un plano de 431.7 m² que
  ocupaba el 100% del predio entraba como `FLOOR_PLATE`, y de ahí salían una
  planta fantasma a la cota del talud, un "cuarto" de 426 m² apoyado en ella,
  y la ausencia total de jardín — porque el jardín ya estaba contado como
  piso. Nada dentro de un edificio abarca el predio entero.
- **`find` no veía los conjuntos**, y ahí viven todos los paños grandes: *"la
  ventana más grande"* contestaba 1.5 m². Ahora contesta 26.46 m². Además
  devuelve alto, antepecho y área, no sólo el ancho.
- **Dos vocabularios de niveles colisionaban.** `get_model_info` decía `N1`
  para z=0.0 mientras `survey_model` decía `N1` para z=3.10. Las alturas
  crudas pasan a `Z0..Zn`; el vocabulario de plantas es del survey y de nadie
  más.
- **`get_model_info.slabs` venía vacío** en modelos de caras sueltas, y
  `set_slab_thickness` documenta que su pid sale de ahí: la herramienta era
  inalcanzable sin decir por qué. Ahora se listan, marcadas `editable: false`
  con su motivo.
- **Los rechazos salían por excepción antes de calcular remedios**,
  saltándose el contrato que la propia herramienta promete. `resize_opening`
  sobre un conjunto devuelve ahora las medidas y los ids de las hojas que sí
  aceptan edición individual — o admite que no hay ninguna. `merge_openings`
  pre-chequea el host en vez de intentar, fallar y revertir.
- **`locate` moría en geometría suelta** (`undefined method 'definition' for
  nil`): un vano alojado por la raíz del modelo no tiene entidad. En
  hill-house los 39 vanos están sueltos, o sea que `locate` era inservible en
  el archivo entero.
- **`audit_model` no aportaba nada** sobre el survey. Ahora agrupa por tipo,
  recupera la explicación del elemento, y nombra las categorías que revisó y
  salieron limpias — callar una categoría se lee como que no se revisó.

### Instalación

- **El entorno se prepara al instalar, no en el primer arranque de Claude.**
  `uv` construye el entorno la primera vez que corre; si eso ocurre dentro del
  arranque que lanza Claude Desktop, Claude se cansa de esperar y muestra
  *"Server disconnected"*. La primerísima experiencia del arquitecto era un
  error de conexión.
- **`tools/dev_install.py`** instala la versión de trabajo sin reiniciar nada,
  borra los `.rb` sobrantes de archivos renombrados, y **comprueba que Claude
  Desktop lance este servidor y no otra copia** — una sesión entera de pruebas
  se midió contra la versión anterior por eso.

### Pruebas

- Nueva invariante: **un cuarto no puede ser más grande que el piso sobre el
  que se para.** Reemplaza a "los cuartos caben en la huella", que pasaba con
  un cuarto de 426 m² porque la huella venía inflada por el mismo error. Una
  invariante medida contra un valor derivado del propio fallo no vale nada.
- Tres aserciones atadas a un modelo concreto (`18 tools`, el vano `PB-W1`,
  `containers > 900`) marcaban como error el dato correcto en cuanto se abría
  otro archivo. En un smoke se afirma la *forma* de la respuesta y se imprimen
  los números.

---

## v0.5.0 — the semantic layer

Archie now understands the building before it touches it, and says so in the
architect's words instead of in persistent ids.

### Added

- **`survey_model`** — reads the whole model once and writes its understanding
  *into the `.skp`*. Human storeys, rooms, exterior vs interior walls, site
  and outdoor areas, stable names, anomalies, coverage. Every other tool reads
  this one derivation instead of re-deriving the building per call.
- **`describe_building`** — the compact orientation an agent reads at the start
  of a session. A few hundred tokens, where an unfiltered `list_openings` was
  ~180 verbose objects.
- **`find(query)`** — natural language, Spanish or English, accents optional:
  *"el balcón de atrás"*, *"el cuarto más grande de arriba"*, *"ventanas del
  primer piso"*. Returns ranked candidates **with the reason each matched**,
  never a silent single answer. Handles superlatives, `arriba`/`abajo`,
  kind narrowing, and the Mexican "segundo piso" ambiguity (offers both
  readings and says to ask).
- **`audit_model`** — read-only findings about the model itself: duplicate
  stacked slabs, degenerate geometry, sills below floor level.
- **`survey_state`** / **`unname`** — staleness reporting, and reversal of
  exactly the names Archie wrote.
- **`ref` on every geometry tool** — a survey name works anywhere a `pid` or
  `opening_id` does, resolved once at the dispatch boundary.
- **Coverage accounting** — every survey reports how much of the model it
  placed and *names what it could not*. On the test house this went from
  3.6% to 96.1% within the release.
- **`grid.rb`** — 2-D occupancy grid with no SketchUp dependency. One
  rasterise-and-flood pass per floor yields rooms, exterior-vs-interior walls
  and the footprint.
- **`loose_surfaces`** — horizontal planes built from loose faces at the model
  root, which the container-only slab scan could never see.
- **Offline test suites** (`tools/test_grid.rb`, `tools/test_survey.rb`) —
  plain `ruby`, no SketchUp, no model, milliseconds. The survey suite stubs
  the SketchUp API so the *shipping* code loads unmodified.
- **Invariant suite** (`tools/check_survey.py`) — properties true of any
  building, so it runs on a beta user's file the first time we see it.

### Fixed

- **`Introspect.slabs` was blind to loose root geometry** — the third
  appearance of the same bug class (openings in v0.4.1, floor levels earlier
  in this release). On the test model it meant 1665 m² of terrain and both
  floor plates simply did not exist, so no site, no outdoor areas, and
  "el jardín" could never resolve.
- **Floor-level detection ignored root geometry** — saw 27 m of wall run where
  97 m existed. It got the right answer by luck on the test model and would
  have found nothing at all on a fully face-modelled house.
- **`Server#apply_ref` ran on every dispatch method**, stripping `ref` before
  `resolve`/`find` could read it, so every issued name reported as
  unresolvable. Caught by the invariant suite on its first run.
- **`Grid#inner_point` froze SketchUp.** It was O(cells × radius²); fine on
  test rooms, fatal on a ~100k-cell region. Now a two-pass distance transform:
  156,816 cells in 0.15 s. A perf regression test now hangs the *suite*
  instead of the application.
- **Grid coordinates lost a cell to floating point.** `(6.0 + 0.3) / 0.1` is
  `62.999999999999996`, so every wall ate one cell and a 44.08 m² room
  reported 42.75. Areas are now exact.
- **Room naming adopted furniture names** — a lounge was labelled
  "RPS_lamp_glow", a bedroom "Door Architrave#1". A name must now actually
  name a room; unrecognised names leave the room honestly unnamed.
- **A detached platform 20 m from the house was classified BALCONY**, and
  `locate` flew the camera into empty site. A balcony must also *touch* the
  building.
- **Every loose root face became its own named wall** — 141 on a small house.
  They remain barriers (they shape the rooms) but are reported per level
  rather than polluting `find()`.
- **Outdoor areas were not findable** — they lived in their own section of the
  brief, so *"el jardín de atrás"* matched a wall whose side happened to be
  `atras`.
- **A weak level below the main floors stole the name "Planta Baja"**, shifting
  every storey the user could name by one.
- **`find()` ranking** — the two-letter stop-word "de" prefix-matched
  "derecha" and dragged every exterior wall to the top of every query.
- **The survey declared itself stale the instant it was written**, because its
  own commit bumped the edit counter.
- **`Array#>` does not exist in Ruby.** Runtime error a syntax check cannot
  catch.

### Known gaps

- `write_names: true` has not been exercised on a real file.
- Slug stability across an edit is unverified.
- No pool concept — the test model has a visible pool Archie cannot name.
- Upper terraces are not yet classified as balconies.
- The Python MCP layer has not been exercised end to end; all live testing so
  far went through the raw TCP bridge.

---

## v0.4.1 — root geometry, selection bridge, merge_openings

- **The model root is now a pseudo-container.** A downloaded house kept 658
  faces loose at the root, including whole second-floor walls — none of it
  existed as far as Archie was concerned. Probably the single biggest coverage
  gap found to that point: a model can be substantially invisible with no
  error raised anywhere.
- **`get_selection` resolves to something editable.** Selecting a window
  yields loose `Face` entities, and every edit tool takes a container pid, so
  *"resize the window I selected"* — the headline use case — could never work.
- **`merge_openings`** — combine adjacent openings by cutting the mullions
  between them, reusing the verified cut path so the schema stays closed.

## v0.4.0 — build geometry, unblock instanced models, propose options

- **`transform_component`** with a per-axis anchor — the general-purpose editor
  for anything that is neither an opening nor a slab.
- **`make_unique`**, including nested children, so downloaded models made
  entirely of component instances become editable at all.
- **Creation primitives**: `create_box`, `create_slab`, `create_wall`,
  `create_opening`. Primitives rather than generators — a pool is a
  composition of these, so the agent can improvise arrangements nobody
  hard-coded.
- **Remedies on blocked edits** — real limits and numbered options instead of
  a refusal.
- Traps found: `definition.bounds` is stale inside an open operation (it was
  rolling back *correct* edits); `transform!` invalidates a captured world
  transform; a selection tolerance wider than the feature selects both faces.

## v0.3.0 — 19 of 20 reported bugs fixed

- **The snapshot safety net had been dead.** `add_observer(Foo.new)` let the
  observer be garbage collected, so the edit counter froze at 1 and every
  snapshot deduped against the first one.
- **Verification moved inside the undo operation** with `abort_operation`, so
  a failed edit is never left in the model.
- **One canonical clustering threshold** — two call sites using different
  minimums had the tools disagreeing about whether the same hole was a WINDOW
  or an ASSEMBLY.
- **`locate`** — point the camera and select. Finding one window had taken a
  non-expert six orbit-and-click attempts.
- Anomalies are flagged, never omitted.

## v0.2.0 — own extension, versioning, project database

- Replaced the vendored upstream bridge with Archie's own Ruby extension:
  NDJSON over TCP with persistent connections, autostart, typed handlers.
- Snapshot-on-write versioning with a manifest, keyed on a transaction
  counter.
- SQLite substrate for clients and projects.
- `eval_ruby` gated behind `dev_mode`.
