# Archie

**Talk to your SketchUp model.** Archie lets an architect drive real edits on a
real `.skp` from a Claude conversation — in their own words, in Spanish or
English, on the file they are actually delivering.

```
"¿qué tiene de raro este modelo?"
  → two slabs with identical footprints stacked on each other, and 4 openings
    with sills below the finished floor

"haz más grande el balcón de atrás"
  → BALC-N1-01, back side, 12.4 m². Camera moves. "This one?"

"sube 20cm todas las ventanas del poniente del primer piso"
  → 6 windows, snapshot taken, each verified, one undo step
```

Not a text-to-3D generator. Archie's job is the model you already have:
understand it, find things in it, change them safely, and never lie about what
it did.

---

## What makes it different

**It surveys the building before it touches anything.** `survey_model` reads
the whole model once and writes its understanding *into the `.skp`* — human
storeys, rooms, exterior vs interior walls, the garden, and a stable name for
every element. Everything else reads that one derivation instead of
re-deriving the building on every call.

**It gives everything a name you can say.** `BALC-N1-01`, `VENT-PB-03`,
`ESP-N1-04`. The name is stored on the entity, written into the SketchUp
Outliner where the group had no name of its own, and accepted by every tool.
Claude, the developer and the architect all use the same word for the same
thing.

**It tells you what it could not understand.** Every survey reports its own
coverage — how much of the model it managed to place, and what it could not.
Silence never means "there was nothing there".

**It cannot quietly corrupt your file.** Every mutating tool snapshots first,
verifies the result *inside* the undo operation, and rolls back if the
geometry does not match what was asked. Blocked edits come back with the real
limit and concrete options, not a refusal.

---

## Architecture

```
Claude Desktop / Claude Code
        │  MCP (stdio)
        ▼
archie-mcp (Python, server/)          ~/Archie/archie.db   clients & projects
        │  NDJSON over TCP 127.0.0.1:9876                  <model>/.archie/   versions
        ▼
Archie extension (Ruby, extension/)   runs inside SketchUp, autostarts
```

All I/O is in **meters**. SketchUp's Ruby API is inches internally; the
extension converts at the boundary.

### The semantic layer

Every tool used to re-derive the building from raw geometry on each call, each
with its own thresholds. That is why `list_openings` once said WINDOW while
`resize_opening` said ASSEMBLY about the same hole. Patching each pair of tools
that disagree is endless — there has to be one derivation everything reads.

`survey_model` builds it once and stores it in the model:

| | |
|---|---|
| **Storeys** | Planta Baja / Nivel 1 / Azotea, clustered from raw z-levels, so "el segundo piso" stops pointing at the ground floor |
| **Rooms** | each floor's walls are rasterised in plan and flood-filled from outside; what the flood cannot reach is an enclosed space |
| **Walls** | the same pass answers "does this wall touch outside air?" — no perimeter polygon, no assumption the building is rectangular |
| **Site** | horizontal planes below the building, minus its footprint, segmented into *jardín trasero* / *acceso frontal* by the front you confirm once |
| **Names** | issued once, re-matched on re-survey, resolvable from any tool |
| **Coverage** | how much of the model was placed, and what was not |

Openings are collected **only from containers classified as walls**, which is
why a 2 cm part of a chandelier can no longer be reported as a window: a
chandelier is not a wall.

---

## Layout

| Path | What |
|---|---|
| `extension/` | SketchUp Ruby extension: NDJSON-TCP server, survey, typed geometry ops |
| `extension/archie_mcp/grid.rb` | 2-D occupancy grid — rooms, exterior walls, footprint. No SketchUp dependency |
| `extension/archie_mcp/survey.rb` | The semantic layer |
| `server/` | Python MCP server (`archie-mcp`): 34 tools, versioning, projects DB |
| `tools/test_*.rb` | **Offline** suites — plain `ruby`, no SketchUp, no model, milliseconds |
| `tools/check_survey.py` | Invariants against whatever model is open — needs no ground truth |
| `tools/smoke_*.py` | Live suites (raw TCP, in-process, full MCP stdio) |
| `tools/build.py` | Builds `dist/`: `.rbz`, `.mcpb`, beta zip |
| `docs/` | `INSTALL_BETA.md` (user guide EN/ES), `RUNBOOK.md` (operator guide) |
| `test/` | Validation assets: models, protocols, knowledge bases |
| `vendor/`, `setup.ps1`, `SETUP.md` | **Legacy** validation rig — superseded |

---

## The 34 tools

- **Survey** — run `survey_model` first on any model; everything below depends
  on it: `survey_model`, `describe_building`, `find`, `audit_model`,
  `survey_state`, `unname`
- **Read**: `get_model_info`, `list_openings`, `get_selection`, `locate`
- **Edit** (auto-snapshot, verified *inside* the undo operation, rolled back on
  mismatch): `resize_opening`, `merge_openings`, `set_slab_thickness`,
  `transform_component`, `make_unique`
- **Create** (primitives, not generators — a pool is a composition of these):
  `create_box`, `create_slab`, `create_wall`, `create_opening`
- **Versions**: `create_snapshot`, `list_versions`, `restore_version`,
  `save_model`
- **Projects**: clients and projects CRUD, `open_project`, project briefs
- **Dev-only** (off unless `dev_mode: true`): `eval_ruby`

Anywhere a tool takes a `pid` or an `opening_id`, it also takes `ref` — a
survey name from `find()` or `describe_building()`.

---

## Testing

Three tiers, cheapest first. **The offline tiers need no SketchUp and no
model**, which is what makes it possible to fix a beta user's bug without
their file open.

```bash
# 1. offline — pure arithmetic, milliseconds
ruby tools/test_grid.rb        # occupancy grid: rooms, exterior walls, leaks
ruby tools/test_survey.rb      # storey naming, Spanish matching, find() ranking

# 2. invariants — against whatever model is open, no labels required
.venv/Scripts/python.exe tools/check_survey.py           # + determinism
.venv/Scripts/python.exe tools/check_survey.py --quick

# 3. live smoke — SketchUp open with a saved model
.venv/Scripts/python.exe tools/smoke_bugs.py             # regression, read-only
.venv/Scripts/python.exe tools/smoke_bugs.py --full      # + mutation & rollback
.venv/Scripts/python.exe tools/smoke_mcp_stdio.py        # full MCP protocol
```

Tier 2 is the interesting one: it asserts things true of *any* building —
slugs unique and resolvable, rooms fitting inside their footprint, openings
inside their own storey, two surveys of an unchanged model being identical. It
found a real resolution bug the first time it ran, on a property nobody had
thought to write an example for.

---

## Engineering rules the code encodes

Learned the hard way against real client models — see `docs/CHANGELOG.md` and
`test/CASA_CUMBRES_KB.md` for the war stories.

### SketchUp API traps

1. Move vertices with **one `transform_by_vectors`** call; sequential
   transforms let SketchUp split transiently-non-planar faces and destroy
   openings.
2. Select vertices by **region**, not loop membership — stepped window frames
   carry vertices between the loops.
3. Clamp region margins against **sibling openings** and clamp deltas to the
   wall shell.
4. Target by **persistent id + position**, never by name (`make_unique`
   renames definitions) and never `entityID` (doesn't survive reload).
5. **Keep Ruby references to observers.** `add_observer(Foo.new)` lets the
   instance be garbage collected and callbacks stop firing *silently and
   permanently*. This disabled the entire snapshot safety net in v0.2.
   Anything safety-critical must also work without the observer.
6. **`definition.bounds` is stale until the operation commits.** Anything
   measured between `start_operation` and `commit_operation` must read actual
   vertex positions — the cached bbox reports pre-edit geometry and rolls back
   correct edits.
7. `transform!` changes the entity's own transformation, so a world transform
   captured before it is stale. Re-resolve before measuring.
8. A selection tolerance must be **smaller than the feature it selects**. A
   20 mm plane tolerance on a 14 mm slab grabs both faces and moves them
   together, changing nothing.
9. `make_unique` does **not** uniquify nested children — detaching for editing
   means walking the subtree.
10. Never rely on `Sketchup.send_action("editUndo:")` — queued and silently
    unreliable. Restores are file-level.
11. `Array#>` does not exist in Ruby. Compare with `<=>`. (A syntax check will
    not save you; only running it will.)

### Safety

12. Verify a mutation *inside* its undo operation and `abort_operation` when
    verification fails, so a bad edit is never left in the model.
13. Snapshot dedup keys on a **transaction counter**, never bytes: `save_copy`
    re-serializes and embeds a timestamp, and `Model#guid` does not change on
    edits.
14. **Flag anomalies, never omit them.** A degenerate slab dropped from an
    inventory became invisible orphaned geometry the user could not find.
15. When an edit can't be done, return the limit and concrete remedies. An
    architect expects "here's what we'd have to change", not "can't do it".

### The semantic layer

16. **One derivation, read by everything.** Two tools computing the same truth
    separately will disagree, and the disagreement will be silent.
17. **Anything a user can name must be findable, resolvable and locatable
    through the same path as everything else.** Outdoor areas lived in their
    own corner of the brief, so "el jardín de atrás" matched a *wall* whose
    side happened to be `atras`.
18. **Report what you could not place.** Three separate times a container-only
    walker silently missed loose geometry at the model root, and every time a
    human found it by noticing an absence. Coverage turns a blind spot into a
    number that shows up on a stranger's model with nobody labelling it first.
19. **Prefer invariants over expected values.** Properties true of any
    building catch bugs nobody thought to write an example for.
20. **A derivation must not invalidate itself.** The survey's own commit bumps
    the edit counter, so a brief stamped with the seq it was built at declares
    itself stale the instant it is written.

### Geometry

21. **Snap grid coordinates to cell boundaries before flooring.** In binary
    `(6.0 + 0.3) / 0.1` is `62.999999999999996`. Unsnapped, every wall lost a
    cell and a 44.08 m² room reported 42.75. Architecture is full of
    boundary-aligned coordinates — this is the common case.
22. **Flood-fill room detection must be 4-connected.** 8-connected leaks
    through the diagonal pinhole where two walls meet at a corner, and every
    room merges into one. Relatedly, a door is a hole in *elevation*, not in
    plan, so doorways seal themselves for free.
23. **No per-cell scan whose cost grows with room size.** A ring-growing
    `inner_point` was O(cells × radius²) — fine on test rooms, and it froze
    SketchUp solid on a 100k-cell region. Use a distance transform.
24. **Fusing two planes into one slab requires a threshold below a storey
    height.** At 3.0 m a floor plate and the roof above it were congruent and
    fused into one imaginary slab; the floor vanished from the survey.

---

## Dev quickstart

```powershell
# Python side (editable)
uv pip install -e ./server --python .venv/Scripts/python.exe

# Ruby side: copy extension/ into SketchUp's Plugins dir
.venv/Scripts/python.exe tools/build.py    # also makes the .rbz / .mcpb / beta zip

# dashboard for the tool-call log
.venv/Scripts/python.exe -m http.server 8000   # then open /dashboard/
```

Config lives in `~/Archie/config.json` (port, autostart, `dev_mode` gating
`eval_ruby`, snapshot budget). Both halves read the same file.

Ruby 3.4 (`winget install RubyInstallerTeam.Ruby.3.4`) runs the offline suites.
SketchUp embeds its own Ruby 3.2 and does not expose it on PATH.

## Beta distribution

`tools/build.py` → `dist/archie-beta-<v>.zip` → send to the user → they follow
`INSTALL_BETA.md` inside it. Details in `docs/RUNBOOK.md`.

## Licence

None yet — this repository is private. A licence must be chosen before any
public release.
