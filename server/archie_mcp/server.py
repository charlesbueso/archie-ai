"""Archie MCP server — the tool surface Claude Desktop / Claude Code sees.

Every tool works in METERS. Every mutating tool auto-snapshots the model
first (sha256-deduped), so one bad edit is never more than one restore away.
"""
from __future__ import annotations

import functools
import inspect

from mcp.server.fastmcp import FastMCP

from . import __version__, calllog, projects, versioning
from .bridge import BridgeDown, bridge
from .config import CFG

mcp = FastMCP("archie")


def logged(fn):
    sig = inspect.signature(fn)

    @functools.wraps(fn)
    def wrapper(*args, **kwargs):
        try:
            bound = sig.bind(*args, **kwargs)
            bound.apply_defaults()
            arg_view = {k: v for k, v in bound.arguments.items()}
        except TypeError:
            arg_view = {}
        calllog.log_call(fn.__name__, arg_view)
        try:
            result = fn(*args, **kwargs)
            calllog.log_result(fn.__name__, result)
            return result
        except Exception as e:  # noqa: BLE001 — logged then re-raised for MCP
            calllog.log_error(fn.__name__, e)
            raise

    return wrapper


def _target(params: dict, key: str, value, ref: str) -> None:
    """Put whichever handle the caller gave us into the request.

    `ref` (a survey name like VENT-N1-03) is resolved on the SketchUp side, at
    the dispatch boundary, so every tool resolves names identically instead of
    each one growing its own lookup — which is how two tools ended up
    disagreeing about the same object in the first place.
    """
    if ref:
        params["ref"] = ref
    elif value:
        params[key] = value
    else:
        raise ValueError(
            f"pass {key} or ref (a survey name from find() / describe_building())")


# --------------------------------------------------------------- system ----

@mcp.tool()
@logged
def health_check() -> dict:
    """Check the whole Archie chain: is SketchUp reachable, which model is
    open, where snapshots and the project database live. Call this first in a
    session, and whenever another tool reports a connection problem."""
    out = {"archie_mcp": __version__, "port": CFG["port"],
           "home": str(__import__("pathlib").Path(CFG["db_path"]).parent),
           "autosnapshot": bool(CFG.get("autosnapshot", True)),
           "dev_mode": bool(CFG.get("dev_mode", False))}
    try:
        info = bridge().send("archie_info")
        out.update({"sketchup_connected": True,
                    "extension_version": info.get("version"),
                    "sketchup": info.get("sketchup")})
        out["model"] = bridge().send("get_model_ref")
    except (BridgeDown, Exception) as e:  # noqa: BLE001
        out.update({"sketchup_connected": False, "error": str(e)})
    try:
        out["clients"] = len(projects.list_clients())
        out["projects"] = len(projects.list_projects())
    except Exception as e:  # noqa: BLE001
        out["db_error"] = str(e)
    return out


# --------------------------------------------------------- introspection ---

# ---------------------------------------------------------------- survey ---
# The semantic layer. Everything below reads ONE derivation of what the
# building is, stored inside the .skp, instead of each tool re-deriving floors
# and classifications from raw geometry with its own thresholds — which is how
# two tools ended up disagreeing about whether the same hole was a window.


@mcp.tool()
@logged
def survey_model(force: bool = False, front_axis: str = "",
                 write_names: bool = True) -> dict:
    """Analyse the whole building ONCE and remember it. Run this first on any
    model — describe_building, find, audit_model and every `ref` name depend
    on it.

    It works out the human storeys (Planta Baja / Nivel 1 / Azotea, not raw
    z-heights), flood-fills each floor in plan to find ROOMS, decides which
    walls are exterior, locates the garden and other outdoor areas, and gives
    every element a stable name like VENT-N1-03 or BALC-PB-01 that you can
    pass as `ref` to any other tool.

    It writes those names into the model: groups SketchUp left unnamed get
    the Archie name so the architect can find them in his own Outliner, while
    any group he named himself is left untouched. `unname` reverses exactly
    what Archie wrote. Pass write_names=false to store the survey without
    touching names at all.

    `front_axis` ('+X', '-X', '+Y', '-Y') is which way the house faces the
    street. Archie proposes one from the main entrance; once the user
    confirms it, pass it here and it is never re-guessed — it is what makes
    'the back garden' and 'the front facade' mean anything.

    Auto-snapshots first. Re-running is cheap: unchanged models return the
    stored survey unless force=true."""
    snap = versioning.auto_snapshot("survey_model")
    params: dict = {"force": force, "write_names": write_names}
    if front_axis:
        params["front_axis"] = front_axis
    result = bridge().send("survey_model", params, timeout=900)
    if snap:
        result["snapshot"] = snap
    return result


@mcp.tool()
@logged
def describe_building(include_rooms: bool = True) -> dict:
    """The compact picture of the model: storeys, orientation, room list,
    built area, outdoor areas, element counts, anomaly count.

    Read this at the START of a session instead of dumping list_openings —
    it is a few hundred tokens rather than ~180 verbose objects, and it is
    phrased the way an architect talks. Needs survey_model to have run."""
    return bridge().send("describe_building", {"include_rooms": include_rooms})


@mcp.tool()
@logged
def find(query: str, limit: int = 5) -> dict:
    """Find elements by DESCRIPTION, in Spanish or English: "el balcón de
    atrás", "ventanas del primer piso", "la recámara principal", "back
    garden".

    Returns ranked candidates, each with the reason it matched — never a
    silent single answer. When `ambiguous` is true, SHOW the top candidate
    with locate(ref=...) and ask the user to confirm before editing anything.

    Note it handles the Mexican "segundo piso" ambiguity explicitly (second
    level counting the ground floor, or the one above?) by offering both and
    telling you to ask. Accents are optional. Needs survey_model first."""
    return bridge().send("find", {"query": query, "limit": limit})


@mcp.tool()
@logged
def audit_model() -> dict:
    """Read-only findings about the model itself: duplicate slabs stacked on
    each other, degenerate geometry, openings with sills below floor level,
    sealed spaces that should not be sealed.

    Safe on any model — it changes nothing. This is often the most valuable
    thing Archie can do on a first look at a real project: tell the architect
    something true about his own file that he did not know."""
    return bridge().send("audit_model")


@mcp.tool()
@logged
def survey_state() -> dict:
    """Whether this model has been surveyed, and whether the survey is still
    current. `stale: true` means geometry changed since — re-run
    survey_model before trusting names or room areas."""
    return bridge().send("survey_state")


@mcp.tool()
@logged
def unname() -> dict:
    """Remove the Outliner names Archie assigned, and only those — any name
    the architect wrote himself is left alone. The stored survey data is
    kept."""
    snap = versioning.auto_snapshot("unname")
    result = bridge().send("unname", {})
    if snap:
        result["snapshot"] = snap
    return result


@mcp.tool()
@logged
def reportar_problema(que_paso: str, que_esperaba: str = "") -> dict:
    """Empaqueta un reporte de problema para mandarle a Carlos.

    OFRECE ESTA HERRAMIENTA POR TU CUENTA cuando algo falle: si otra
    herramienta devuelve un error, si el arquitecto dice que algo salió mal,
    que un número no cuadra, o que esperaba otra cosa. No esperes a que la
    pida — un beta user no sabe que existe.

    Recoge solo lo necesario para reproducir el problema: versiones, qué
    modelo está abierto, el resumen del survey (niveles, conteos, cobertura) y
    las últimas llamadas con sus errores. NO incluye el modelo ni su
    geometría. Escribe un archivo de texto y devuelve su ruta: dile al
    arquitecto que se lo mande a Carlos por correo o WhatsApp.

    `que_paso` — con las palabras del arquitecto, tal cual las dijo.
    `que_esperaba` — qué creía que iba a pasar, si lo dijo."""
    import datetime
    import pathlib as _pl

    def _try(fn, default=None):
        try:
            return fn()
        except Exception as e:  # noqa: BLE001 — un reporte tiene que salir SIEMPRE
            return default if default is not None else f"(no disponible: {e})"

    ahora = datetime.datetime.now()
    salud = _try(lambda: health_check(), {})
    modelo = _try(lambda: bridge().send("get_model_ref"), {})
    estado = _try(lambda: bridge().send("survey_state"), {})
    resumen = _try(lambda: bridge().send("describe_building",
                                         {"include_rooms": False}), {})

    # Las últimas llamadas, con los errores primero: es donde está la pista.
    lineas = []
    try:
        log = _pl.Path(CFG["log_dir"]) / "mcp_calls.jsonl"
        crudas = log.read_text(encoding="utf-8").splitlines()[-40:]
        for ln in crudas:
            d = __import__("json").loads(ln)
            pay = d.get("payload", {})
            if "error" in pay:
                lineas.append(f"  ERROR en {pay['error'].get('tool')}: "
                              f"{str(pay['error'].get('message'))[:200]}")
            elif pay.get("method") == "tools/call":
                lineas.append(f"  llamada: {pay['params']['name']}")
    except Exception:  # noqa: BLE001
        lineas = ["  (no se pudo leer el registro)"]

    destino = _pl.Path(CFG["db_path"]).parent / "reportes"
    destino.mkdir(parents=True, exist_ok=True)
    archivo = destino / f"reporte-{ahora:%Y%m%d-%H%M%S}.txt"

    cuerpo = [
        "REPORTE DE PROBLEMA — ARCHIE",
        f"Fecha: {ahora:%Y-%m-%d %H:%M}",
        "",
        "QUE PASO (en palabras del arquitecto)",
        f"  {que_paso}",
        "",
        "QUE ESPERABA",
        f"  {que_esperaba or '(no lo dijo)'}",
        "",
        "VERSIONES",
        f"  archie_mcp: {salud.get('archie_mcp')}",
        f"  extension:  {salud.get('extension_version')}",
        f"  sketchup:   {salud.get('sketchup')}",
        f"  conectado:  {salud.get('sketchup_connected')}",
        "",
        "MODELO",
        f"  archivo:   {modelo.get('title')}",
        f"  guardado:  {not modelo.get('modified', True)}",
        f"  estudiado: {estado.get('surveyed')}  (desactualizado: {estado.get('stale')})",
        "",
        "LO QUE ARCHIE ENTENDIO DEL MODELO",
        f"  niveles:   {[lv.get('id') for lv in (resumen.get('levels') or [])]}",
        f"  conteos:   {resumen.get('counts')}",
        f"  cobertura: {(resumen.get('coverage') or {}).get('horizontal_accounted_pct')}%",
        f"  anomalias: {resumen.get('anomalies')}",
        "",
        "ULTIMAS LLAMADAS",
        *(lineas or ["  (ninguna)"]),
        "",
        "-" * 60,
        "Este archivo NO contiene tu modelo ni su geometria: solo medidas,",
        "versiones y que herramientas se llamaron. Puedes abrirlo y leerlo",
        "antes de mandarlo.",
    ]
    archivo.write_text(chr(10).join(cuerpo), encoding="utf-8")

    return {
        "archivo": str(archivo),
        "que_hacer": f"Mandale este archivo a Carlos (charlesbueso@gmail.com). "
                     f"Esta en: {archivo}",
        "contiene": "versiones, que modelo esta abierto, el resumen del survey "
                    "y las ultimas llamadas. NO incluye el modelo.",
    }


@mcp.tool()
@logged
def get_model_info(include_top_level: bool = True) -> dict:
    """Survey the open SketchUp model: slabs (losas) with thicknesses,
    storey/finished-floor levels, container counts, top-level structure.
    Call this before any editing session on a model you have not inspected
    yet — it is the map every other tool's output is relative to. All values
    in meters."""
    return bridge().send("get_model_info", {"include_top_level": include_top_level})


@mcp.tool()
@logged
def list_openings(container_pid: int = 0, min_width: float = 0.5,
                  min_height: float = 0.5, kind: str = "",
                  summary: bool = False, limit: int = 60, offset: int = 0,
                  include_furniture: bool = False) -> dict:
    """List door/window openings with classification. Doors and windows in
    real models are often just holes in wall solids; this classifies by
    geometry: DOOR = sill <=0.10m above finished floor AND head >=1.95m;
    WINDOW = sill >0.15m; AMBIGUOUS = between (reported honestly, not
    guessed); ASSEMBLY = a spanning recess around a multi-light unit (resize
    its lights individually, never the assembly).

    START WITH summary=true on an unfamiliar model — a full listing can be
    ~180 entries and will crowd out your context. Then narrow with
    kind='WINDOW' / container_pid / limit+offset.

    Each entry's `id` is the handle resize_opening takes; ids change whenever
    geometry moves, so re-list after an edit. `shared: true` cannot be edited
    (instanced geometry). `anomalies` flags things like negative sills.
    Openings inside furniture-sized containers are excluded unless
    include_furniture=true, and the count is reported. Sizes in meters."""
    params: dict = {"min_width": min_width, "min_height": min_height,
                    "summary": summary, "limit": limit, "offset": offset,
                    "include_furniture": include_furniture}
    if container_pid:
        params["container_pid"] = container_pid
    if kind:
        params["kind"] = kind.upper()
    return bridge().send("list_openings", params)


@mcp.tool()
@logged
def get_selection() -> dict:
    """What the user has selected in SketchUp right now — use it when they
    say 'this wall' or 'the window I selected'. Returns pids you can feed to
    other tools."""
    return bridge().send("get_selection")


@mcp.tool()
@logged
def locate(ref: str = "", pid: int = 0, opening_id: str = "",
           select: bool = True, zoom: bool = True) -> dict:
    """Point SketchUp's camera at an element and select it, so the user can
    SEE which one you mean.

    `ref` is the easy way: a survey name from find() or describe_building()
    (VENT-N1-03, BALC-PB-02, ESP-N1-04). It also accepts a raw opening_id or
    pid, so one parameter covers everything. Rooms and gardens are areas
    rather than objects — the camera flies there but nothing gets selected.

    Use this before editing anything the user described in words ("the window
    on the back wall"): locate it, ask them to confirm what is now on screen,
    then edit. Models have unnamed groups, so without this the user has to
    hunt by orbiting and clicking — which in testing took six attempts to
    find one window."""
    params: dict = {"select": select, "zoom": zoom}
    if ref:
        params["ref"] = ref
    elif opening_id:
        params["opening_id"] = opening_id
    elif pid:
        params["pid"] = pid
    else:
        raise ValueError("pass ref (a survey name), pid, or opening_id")
    return bridge().send("locate", params)


# ----------------------------------------------------------------- edits ---

@mcp.tool()
@logged
def make_unique(pid: int = 0, deep: bool = True, ref: str = "") -> dict:
    """Make instanced geometry independently editable.

    Downloaded and library models are almost entirely component instances —
    editing one would change every copy, so Archie refuses until it is made
    unique. This does that: it uniquifies the whole ancestor chain AND the
    nested geometry inside, then returns the element's NEW pid (copying a
    definition re-issues persistent ids, so the old pid is dead — always use
    `new_pid` afterwards).

    The edit tools call this automatically when needed, so reach for it
    directly only when the user wants to detach something up front. Tell the
    user afterwards how many sibling copies were left untouched."""
    params = {"deep": deep}
    _target(params, "pid", pid, ref)
    return bridge().send("make_unique", params, timeout=600)


@mcp.tool()
@logged
def transform_component(pid: int = 0, move: list = [], scale: list = [],
                        set_size: list = [], anchor: str = "center",
                        auto_unique: bool = True, ref: str = "") -> dict:
    """Move, scale or resize ANY container — including WALLS. The
    general-purpose editor for geometry that is neither an opening nor a slab:
    walls, ledges, sills, parapets, furniture, massing blocks.

    THIS IS THE TOOL FOR "recorre ese muro medio metro". It works when the wall
    is a group or component (pass its `ref` or `pid`). Two honest limits to
    relay before doing it: a wall built from loose faces at the model root has
    no container to move — say so instead of trying; and moving a wall moves
    ONLY that wall, so adjacent walls, the floor slab and anything butting into
    it do not follow. Offer to locate() it first so the architect sees which
    wall, and warn that the junctions will need fixing.

    - `move`: [dx, dy, dz] metres.
    - `set_size`: [x, y, z] target size in metres; pass null for axes to leave
      alone (e.g. [null, 0.6, null] sets only the Y extent).
    - `scale`: [sx, sy, sz] multipliers, as an alternative to set_size.
    - `anchor`: which part stays put — "min", "center" or "max", or a
      per-axis list like ["center", "min", "center"].

    ANCHOR IS THE IMPORTANT ONE. "Make this ledge stick out 20cm further"
    means: anchor the edge that meets the wall and grow the other. Get the
    current bounds from get_model_info or locate first, decide which end must
    not move, and anchor there — otherwise the element grows in both
    directions and detaches from the building.

    Shared geometry is made unique automatically (reported in `made_unique`);
    say so to the user, since the other copies keep their original form."""
    params: dict = {"pid": pid, "anchor": anchor, "auto_unique": auto_unique}
    if move:
        params["move"] = move
    if scale:
        params["scale"] = scale
    if set_size:
        params["set_size"] = set_size
    _target(params, "pid", pid, ref)
    return bridge().send("transform_component", params, timeout=600)


@mcp.tool()
@logged
def resize_opening(width: float, height: float, opening_id: str = "",
                   sill: float = -1.0, dry_run: bool = False,
                   auto_unique: bool = True, ref: str = "") -> dict:
    """Resize a door or window opening to width x height metres, keeping it
    centred on its current position. `opening_id` comes from list_openings.
    `sill` = bottom height above that storey's finished floor (pass -1 to
    keep the current sill; doors want sill 0).

    WHEN IT DOESN'T FIT, DO NOT STOP THERE. The result carries `limits`
    (max_width_here, max_height_here, limited_by, free_span) and a `remedies`
    list of concrete options — accept the maximum, extend the host wall, move
    a neighbouring opening, or slide this one along the wall. Present those
    options with their real numbers and consequences and ask the user which
    they want. An architect expects "here's what we'd have to change", not
    "can't do it".

    Auto-snapshots first, verifies INSIDE the undo operation, and rolls the
    model back if the result doesn't match — so a failure leaves nothing
    half-applied. Use dry_run=true to preview; the preview reports the same
    clamped numbers the real edit would produce. Always relay `achieved` and
    `verified`."""
    snap = versioning.auto_snapshot("resize_opening") if not dry_run else None
    params = {"width": width, "height": height,
              "dry_run": dry_run, "auto_unique": auto_unique}
    _target(params, "id", opening_id, ref)
    if sill is not None and sill >= 0:
        params["sill"] = sill
    result = bridge().send("resize_opening", params, timeout=600)
    if snap:
        result["snapshot"] = snap
    return result


@mcp.tool()
@logged
def merge_openings(opening_ids: list = [], auto_unique: bool = True,
                   refs: list = []) -> dict:
    """Combine two or more adjacent openings in the SAME wall into one, by
    cutting away the mullion strips between them. `opening_ids` come from
    list_openings or get_selection.

    This is the tool for "join these two windows into one long one" — and the
    honest answer when a window cannot simply be widened because a mullion is
    in the way. Openings must share a wall; merging across separate walls is
    not possible.

    Auto-snapshots first, verifies inside the undo operation, rolls back on
    mismatch."""
    snap = versioning.auto_snapshot("merge_openings")
    params: dict = {"auto_unique": auto_unique}
    if refs:
        params["refs"] = refs
    elif opening_ids:
        params["opening_ids"] = opening_ids
    else:
        raise ValueError("pass refs (survey names) or opening_ids")
    result = bridge().send("merge_openings", params, timeout=600)
    if snap:
        result["snapshot"] = snap
    return result


@mcp.tool()
@logged
def set_slab_thickness(thickness: float, slab_pid: int = 0, datum: str = "top",
                       auto_unique: bool = True, ref: str = "") -> dict:
    """Change a slab (losa) to `thickness` metres. `slab_pid` comes from
    get_model_info's slabs list. datum='top' keeps the finished-floor level
    fixed and moves the soffit (almost always what an architect means —
    walls, doors and stairs keep their levels); datum='bottom' keeps the
    soffit and moves the top.

    Shared slabs are made unique automatically so they become editable;
    mention that to the user, since other copies keep their original
    thickness — and offer to apply the change to those too if that's what
    they meant. Auto-snapshots first, verifies inside the undo operation and
    rolls back on mismatch."""
    snap = versioning.auto_snapshot("set_slab_thickness")
    params = {"thickness": thickness, "datum": datum,
              "auto_unique": auto_unique}
    _target(params, "pid", slab_pid, ref)
    result = bridge().send("set_slab_thickness", params, timeout=600)
    if snap:
        result["snapshot"] = snap
    return result


# ------------------------------------------------------------- creation ----
# Primitives rather than high-level generators: a pool, planter, parapet or
# massing study is a composition of these, so the agent can improvise shapes
# nobody hard-coded.

@mcp.tool()
@logged
def create_box(origin: list, size: list, name: str = "") -> dict:
    """Create a rectangular solid. `origin` = [x, y, z] of its lowest corner,
    `size` = [dx, dy, dz], all in metres. The building block for anything
    without a dedicated tool — pool basins, planters, steps, massing studies,
    counters.

    Before placing anything, get the model's bounds from get_model_info so it
    lands in a sensible spot, and CONFIRM the position and size with the user
    rather than guessing — 'in the back garden' needs a coordinate before it
    means anything. Afterwards, call locate() so they can see where it went."""
    return bridge().send("create_box", {"origin": origin, "size": size,
                                        "name": name}, timeout=600)


@mcp.tool()
@logged
def create_slab(origin: list, size: list, thickness: float, z_level: float,
                datum: str = "top", name: str = "") -> dict:
    """Create a horizontal slab (losa). `origin` = [x, y] of a corner,
    `size` = [dx, dy], all metres. `z_level` with datum='top' means z_level is
    the finished floor and the slab hangs below it (the usual architectural
    reading); datum='bottom' means it sits on z_level.

    Use get_model_info's `storeys` to match an existing finished-floor level
    rather than inventing one."""
    return bridge().send("create_slab", {"origin": origin, "size": size,
                                         "thickness": thickness, "z_level": z_level,
                                         "datum": datum, "name": name}, timeout=600)


@mcp.tool()
@logged
def create_wall(start: list, end: list, height: float, thickness: float = 0.15,
                z_base: float = 0.0, name: str = "") -> dict:
    """Create a wall running between two plan points, centred on that line.
    `start`/`end` = [x, y] in metres; any orientation works, not just
    axis-aligned. `z_base` is the level it stands on — match an existing
    finished floor from get_model_info's `storeys`.

    Cut doors and windows into it afterwards with create_opening."""
    return bridge().send("create_wall", {"start": start, "end": end, "height": height,
                                         "thickness": thickness, "z_base": z_base,
                                         "name": name}, timeout=600)


@mcp.tool()
@logged
def create_opening(wall_pid: int, width: float, height: float, sill: float = 0.0,
                   position: float = -1.0, auto_unique: bool = True) -> dict:
    """Cut a NEW door or window through an existing wall (resize_opening only
    changes ones that already exist). `sill` is measured from the WALL'S OWN
    BASE, and `position` is the opening's centre measured along the wall from
    its lower-coordinate end (omit to centre it).

    Works on axis-aligned walls. If the opening cannot fit, the error states
    the widest/tallest that would — offer that to the user instead of
    stopping. Verifies the hole really cut through and rolls back if not."""
    params: dict = {"wall_pid": wall_pid, "width": width, "height": height,
                    "sill": sill, "auto_unique": auto_unique}
    if position is not None and position >= 0:
        params["position"] = position
    snap = versioning.auto_snapshot("create_opening")
    result = bridge().send("create_opening", params, timeout=600)
    if snap:
        result["snapshot"] = snap
    return result


# ------------------------------------------------------------ versioning ---

@mcp.tool()
@logged
def create_snapshot(label: str) -> dict:
    """Save a named version of the model's CURRENT state (including unsaved
    changes) into its .archie/versions folder. Use before risky operations
    and at milestones ('propuesta v1 enviada a Omar'). Byte-identical
    snapshots are deduped automatically."""
    return versioning.create_snapshot(label)


@mcp.tool()
@logged
def list_versions() -> dict:
    """List the open model's saved versions (newest last) with labels,
    timestamps, sizes and which tool created them. Use this before
    restore_version."""
    return versioning.list_versions()


@mcp.tool()
@logged
def restore_version(version_file: str, confirm: bool = False) -> dict:
    """Restore the model to a saved version (file name from list_versions).
    Replaces the working .skp on disk and reopens it in SketchUp; a safety
    snapshot of the current state is taken first, so a restore is itself
    undoable. Requires confirm=true — always ask the user before passing it."""
    return versioning.restore_version(version_file, confirm)


@mcp.tool()
@logged
def save_model() -> dict:
    """Save the open model to its .skp file (like Ctrl+S in SketchUp). The
    previous on-disk state is preserved as a version first, so saving never
    destroys history."""
    prior = versioning.snapshot_disk_state("auto disk state before save", "save_model")
    result = bridge().send("save_model", timeout=900)
    if prior:
        result["previous_disk_state"] = prior
    return result


# --------------------------------------------------------------- projects --

@mcp.tool()
@logged
def create_client(name: str, contact_email: str = "", notes: str = "") -> dict:
    """Register a client (upserts by name; accent- and case-insensitive, so
    'Juarez' finds 'Juárez'). Clients own projects; create the client before
    their first project."""
    return projects.create_client(name, contact_email, notes)


@mcp.tool()
@logged
def delete_client(name: str, delete_projects: bool = False) -> dict:
    """Remove a client from the database. Refuses if they still have projects
    unless delete_projects=true. Never touches any .skp file or its versions —
    only the Archie registry. Confirm with the user before calling."""
    return projects.delete_client(name, delete_projects)


@mcp.tool()
@logged
def delete_project(project_name: str) -> dict:
    """Remove a project from the database. The .skp file and its
    .archie/versions folder are left untouched. Confirm with the user first."""
    return projects.delete_project(project_name)


@mcp.tool()
@logged
def list_clients() -> list:
    """All registered clients with their project counts."""
    return projects.list_clients()


@mcp.tool()
@logged
def create_project(client_name: str, project_name: str, model_path: str,
                   brief: str = "", allow_repoint: bool = False) -> dict:
    """Register a project: a client + a name + the absolute path to its .skp
    model + an optional brief (goals, constraints, agreed changes). The .skp
    must already exist — this is checked now, not later.

    If the project already exists and you pass a DIFFERENT model_path, the
    call is refused unless allow_repoint=true, because silently repointing a
    project sends every later edit and save at the wrong file."""
    return projects.create_project(client_name, project_name, model_path, brief,
                                   allow_repoint)


@mcp.tool()
@logged
def list_projects(client_name: str = "") -> list:
    """All projects (optionally for one client), with model paths and whether
    each model file exists."""
    return projects.list_projects(client_name)


@mcp.tool()
@logged
def open_project(project_name: str) -> dict:
    """Open a project's model in SketchUp by project name — use when the user
    says 'open the Juarez house' / 'abre el proyecto de Omar'. If the current
    model has unsaved changes they are snapshotted first. Returns the
    project brief so you start with its context."""
    return projects.open_project(project_name)


@mcp.tool()
@logged
def get_project_brief(project_name: str) -> dict:
    """Read a project's brief (goals, constraints, agreed changes)."""
    return projects.get_project_brief(project_name)


@mcp.tool()
@logged
def set_project_brief(project_name: str, brief: str) -> dict:
    """Overwrite a project's brief. Keep it current after client meetings —
    the brief is what makes 'apply what we agreed with the client' work in a
    fresh conversation."""
    return projects.set_project_brief(project_name, brief)


# ------------------------------------------------------------- dev escape --

@mcp.tool()
@logged
def eval_ruby(code: str) -> dict:
    """DEVELOPER ESCAPE HATCH — runs arbitrary Ruby inside SketchUp with no
    sandbox. Disabled unless dev_mode is true in ~/Archie/config.json (off
    for beta users). Prefer the typed tools; reach for this only when no
    typed tool can express the operation, and auto-snapshot still runs
    first."""
    # BUG-17: this used to RETURN the error as a successful result, so a
    # caller checking only for exceptions read it as success. Every other
    # tool raises; this one now does too.
    if not CFG.get("dev_mode"):
        raise PermissionError(
            "eval_ruby is disabled (dev_mode=false in ~/Archie/config.json). "
            "Use the typed tools; enable dev_mode only for development.")
    snap = versioning.auto_snapshot("eval_ruby")
    result = bridge().send("eval_ruby", {"code": code}, timeout=600)
    if snap:
        result["snapshot"] = snap
    return result


def main() -> None:
    mcp.run()


if __name__ == "__main__":
    main()
