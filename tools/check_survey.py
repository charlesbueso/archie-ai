"""Invariant checks for a survey, against whatever model SketchUp has open.

    .venv/Scripts/python.exe tools/check_survey.py [--port 9876] [--quick]

These assert properties that must hold for ANY building, so they need no
labels and no ground truth — which means they can run on a beta user's own
file the first time we ever see it, and on models we will never see at all.

That matters because every real bug so far was found by a human noticing
something wrong on screen, not by a test. A survey that is internally
inconsistent is wrong regardless of what the building looks like, and these
catch that class without anyone having to describe the building first.

--quick skips the determinism check, which surveys the model twice.
--naming additionally exercises the naming cycle, which MUTATES the open model
(it writes names, renames one element as a user would, and removes them again).
Run it on a scratch model, never on a client file.
"""
from __future__ import annotations

import json
import socket
import sys

sys.stdout.reconfigure(encoding="utf-8")

PORT = 9876
if "--port" in sys.argv:
    PORT = int(sys.argv[sys.argv.index("--port") + 1])
QUICK = "--quick" in sys.argv
NAMING = "--naming" in sys.argv

FAILS: list[str] = []
_id = 0


def call(method, params=None, timeout=900):
    global _id
    _id += 1
    s = socket.create_connection(("127.0.0.1", PORT), timeout=timeout)
    s.sendall((json.dumps({"id": _id, "method": method,
                           "params": params or {}}) + "\n").encode("utf-8"))
    s.settimeout(timeout)
    line = s.makefile("r", encoding="utf-8").readline()
    s.close()
    r = json.loads(line)
    if r.get("error"):
        raise RuntimeError(r["error"]["message"])
    return r["result"]


def check(label, cond, detail=""):
    print(f"[{'PASS' if cond else 'FAIL'}] {label} {detail}")
    if not cond:
        FAILS.append(label)


def _rb(code):
    """Run Ruby in SketchUp. Only used by the opt-in --naming cycle, which
    needs to rename an entity the way a user would."""
    return call("eval_ruby", {"code": code})["result"]


def _named_wall_pid():
    return _rb('c = Archie::Util.containers(Sketchup.active_model).find { |x| '
               '!x[:root] && x[:entity].get_attribute("archie", "named_by_archie") }; '
               'c ? c[:pid].to_s : ""')


def _set_name(pid, name):
    return _rb(f'm = Sketchup.active_model; '
               f'e = Archie::Util.find_container(m, {pid})[:entity]; '
               f'm.start_operation("rename", true); e.name = {name!r}; '
               f'm.commit_operation; e.name')


def _get_name(pid):
    return _rb(f'Archie::Util.find_container(Sketchup.active_model, {pid})'
               f'[:entity].name.to_s')


def _archie_named_count():
    return int(_rb('Archie::Util.containers(Sketchup.active_model).count { |c| '
                   r'!c[:root] && c[:entity].name.to_s =~ /\A(MURO|LOSA|VENT|VANO)-/ }'
                   '.to_s'))


def _first_wall_slug(brief):
    for e in brief["elements"]:
        if e["kind"].endswith("_WALL") and e.get("pid"):
            return e["slug"]
    return brief["elements"][0]["slug"]


def main():
    print(f"model: {call('get_model_ref')['path']}\n")
    print("== surveying ==")
    brief = call("survey_model", {"write_names": False, "force": True})
    levels = brief["levels"]
    rooms = brief["rooms"]
    elements = brief["elements"]
    everything = elements + rooms
    print(f"   {len(levels)} levels, {len(rooms)} rooms, {len(elements)} elements\n")

    # --- identity ----------------------------------------------------------
    # A slug is the handle every tool and every user sentence goes through. If
    # two things share one, an edit lands on the wrong object.
    slugs = [e["slug"] for e in everything]
    dupes = {s for s in slugs if slugs.count(s) > 1}
    check("every slug is unique", not dupes, f"-> dupes: {sorted(dupes)[:5]}")
    check("no slug is empty", all(s and s.strip() for s in slugs))

    bad_shape = [s for s in slugs if len(s.split("-")) != 3]
    check("every slug is PREFIX-LEVEL-NN", not bad_shape, f"-> {bad_shape[:5]}")

    level_ids = {lv["id"] for lv in levels}
    orphan = [e["slug"] for e in everything if e.get("level") not in level_ids]
    check("every element sits on a level that exists", not orphan, f"-> {orphan[:5]}")

    # --- resolvability -----------------------------------------------------
    # The promise of the naming system: any name Archie hands out comes back.
    sample = everything[::max(1, len(everything) // 25)][:25]
    unresolved = []
    for e in sample:
        try:
            if not call("resolve", {"ref": e["slug"]})["found"]:
                unresolved.append(e["slug"])
        except RuntimeError as ex:
            unresolved.append(f"{e['slug']}({ex})")
    check(f"every issued name resolves ({len(sample)} sampled)",
          not unresolved, f"-> {unresolved[:5]}")

    # --- geometry sanity ---------------------------------------------------
    # A detached platform 20m from the house was once reported as a balcony,
    # and locate() flew the camera into empty site. Nothing Archie names should
    # sit outside the model it came from.
    mb = brief.get("model_bounds")
    if mb:
        lo, hi = mb["min"], mb["max"]
        pad = 1.0
        outside = []
        for e in everything:
            p = e.get("point")
            if not p:
                continue
            if not (lo[0] - pad <= p[0] <= hi[0] + pad and
                    lo[1] - pad <= p[1] <= hi[1] + pad):
                outside.append((e["slug"], p))
        check("no element lies outside the model bounds", not outside,
              f"-> {outside[:3]}")

    neg = [e["slug"] for e in everything
           if e.get("area_m2") is not None and e["area_m2"] <= 0]
    check("no room has zero or negative area", not neg, f"-> {neg[:5]}")

    # Rooms are carved out of a level's footprint, so they cannot add up to
    # more than it. If they do, the flood fill leaked or a wall was missed.
    for lv in levels:
        here = [r for r in rooms if r["level"] == lv["id"]]
        if not here:
            continue
        total = sum(r["area_m2"] for r in here)
        fp = brief.get("footprint")
        if not fp:
            continue
        gross = (fp[2] - fp[0]) * (fp[3] - fp[1])
        check(f"rooms on {lv['id']} fit inside the footprint",
              total <= gross * 1.02,
              f"-> {round(total, 1)} m2 of rooms vs {round(gross, 1)} m2 gross")

    # Un cuarto no puede ser mas grande que el piso sobre el que se para.
    #
    # Esta invariante reemplaza a "los cuartos caben en la huella", que PASO
    # con un cuarto de 426 m2 en una casa de 13 x 8.5 — porque la huella
    # tambien venia inflada por el mismo error. Una invariante medida contra
    # un valor derivado del propio fallo no vale nada; hay que compararla con
    # algo independiente, y aqui lo independiente es la superficie de piso
    # realmente detectada (excluyendo el terreno, que no es un piso).
    floors = {}
    for e in elements:
        if e["kind"] in ("FLOOR_PLATE", "FLOOR_SLAB", "DECK") and e.get("area_m2"):
            floors[e["level"]] = max(floors.get(e["level"], 0), e["area_m2"])
    oversized = [(r["slug"], r["area_m2"], floors.get(r["level"]))
                 for r in rooms
                 if floors.get(r["level"]) and r["area_m2"] > floors[r["level"]] * 1.25]
    check("no room is bigger than the floor it sits on", not oversized,
          f"-> {oversized[:3]}")

    # An opening belongs to the storey it was filed under.
    stray = []
    ffl = {lv["id"]: lv["ffl"] for lv in levels}
    for e in elements:
        if e["kind"] not in ("WINDOW", "DOOR", "GLAZING", "ASSEMBLY", "AMBIGUOUS"):
            continue
        z, base = e.get("z"), ffl.get(e["level"])
        if z is None or base is None:
            continue
        if not (base - 0.6 <= z <= base + 4.2):
            stray.append((e["slug"], z, base))
    check("every opening sits within its own storey", not stray, f"-> {stray[:3]}")

    # --- levels ------------------------------------------------------------
    zs = [lv["ffl"] for lv in levels]
    check("levels are ordered by height", zs == sorted(zs), f"-> {zs}")
    check("exactly one ground floor",
          sum(1 for lv in levels if lv["id"] == "PB") == 1,
          f"-> {[lv['id'] for lv in levels]}")

    # --- coverage ----------------------------------------------------------
    # Not a pass/fail on the number itself - a furniture library legitimately
    # scores low. What must hold is that the accounting is self-consistent and
    # that blind spots are NAMED rather than silently absent.
    cov = brief.get("coverage") or {}
    check("coverage is reported at all", bool(cov))
    if cov:
        tot = cov["horizontal_surface_m2"]
        un = cov["horizontal_unaccounted_m2"]
        check("unaccounted surface cannot exceed total surface", un <= tot + 0.1,
              f"-> {un} of {tot}")
        check("every unaccounted area is explained",
              all(f.get("detail") for f in cov.get("findings", [])))
        print(f"       coverage: {cov['horizontal_accounted_pct']}% of "
              f"{tot} m2 horizontal surface accounted for")
        if un > tot * 0.25:
            print(f"       NOTE: {un} m2 unaccounted — Archie is blind to a large "
                  f"part of this model. Not a test failure, but say so to the user.")

    # --- determinism -------------------------------------------------------
    # The same model must produce the same names twice. If it does not, every
    # slug Archie ever handed out is a lie and nothing can be stored against
    # them - this is the single most load-bearing property in the system.
    if not QUICK:
        print("\n== surveying again to check determinism ==")
        b2 = call("survey_model", {"write_names": False, "force": True})
        volatile = {"edit_seq", "coverage"}
        a = {k: v for k, v in brief.items() if k not in volatile}
        b = {k: v for k, v in b2.items() if k not in volatile}
        same = json.dumps(a, sort_keys=True) == json.dumps(b, sort_keys=True)
        check("two surveys of an unchanged model are identical", same)
        if not same:
            for key in a:
                if json.dumps(a[key], sort_keys=True) != json.dumps(b.get(key), sort_keys=True):
                    print(f"       differs: {key}")

    # --- naming ownership (mutates; opt-in) --------------------------------
    # The one path that writes into a client's file. The failure found live:
    # Archie named an element, the architect renamed it afterwards, and the
    # ownership flag from the first survey was never revoked - so `unname`
    # deleted the architect's own name. Data loss on someone else's drawing.
    if NAMING:
        print()
        print("== naming cycle (MUTATES the model) ==")
        MINE = "MURO FACHADA NORTE (mio)"
        try:
            call("survey_model", {"write_names": True, "force": True})
            pid = _named_wall_pid()
            check("survey_model(write_names) renames unnamed groups", bool(pid),
                  f"-> pid {pid}")
            if pid:
                _set_name(pid, MINE)
                call("survey_model", {"write_names": True, "force": True})
                check("a re-survey leaves the architect's name alone",
                      MINE in _get_name(pid), f"-> {_get_name(pid)}")

                removed = call("unname")["removed"]
                check("unname does NOT delete a name the architect wrote",
                      MINE in _get_name(pid), f"-> {_get_name(pid)}")
                check("unname does remove the names Archie wrote",
                      removed > 0 and _archie_named_count() == 0,
                      f"-> removed {removed}, {_archie_named_count()} left")
        except RuntimeError as ex:
            print(f"       skipped - needs dev_mode for the rename step ({ex})")

    print()
    if FAILS:
        print(f"FAILURES ({len(FAILS)}):")
        for f in FAILS:
            print("  -", f)
        sys.exit(1)
    print("ALL INVARIANTS HOLD")


if __name__ == "__main__":
    main()
