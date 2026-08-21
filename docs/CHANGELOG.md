# Changelog

All notable changes to Archie. Each release records not just what changed but
*what went wrong that made it necessary* — the SketchUp traps are not
discoverable from the docs and cost days each.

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
