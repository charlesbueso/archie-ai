"""Full-protocol smoke: spawn archie-mcp over stdio exactly as Claude Desktop
does (MCP initialize / tools list / tools call), including one real mutation
round-trip through the tool layer so auto-snapshot is exercised.
Run: .venv/Scripts/python.exe tools/smoke_mcp_stdio.py
"""
import asyncio
import json
import sys

sys.stdout.reconfigure(encoding="utf-8")

from mcp import ClientSession, StdioServerParameters  # noqa: E402
from mcp.client.stdio import stdio_client  # noqa: E402

EXE = r"B:\repos\archie-ai\.venv\Scripts\archie-mcp.exe"
FAILURES = []


def check(label, cond, detail=""):
    print(f"[{'PASS' if cond else 'FAIL'}] {label} {detail}")
    if not cond:
        FAILURES.append(label)


def payload(res):
    text = res.content[0].text if res.content else "{}"
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return {"_raw": text}


async def main():
    params = StdioServerParameters(command=EXE, args=[])
    async with stdio_client(params) as (read, write):
        async with ClientSession(read, write) as s:
            init = await s.initialize()
            check("initialize", init.serverInfo.name == "archie",
                  f"{init.serverInfo.name} proto={init.protocolVersion}")

            tools = await s.list_tools()
            names = sorted(t.name for t in tools.tools)
            # Assert the tools that must EXIST, not a count - a hardcoded
            # number goes stale on every release and says nothing about
            # whether the tool Claude Desktop needs is actually reachable.
            required = {"health_check", "survey_model", "describe_building",
                        "find", "audit_model", "survey_state", "locate",
                        "get_model_info", "list_openings", "resize_opening",
                        "create_snapshot", "restore_version"}
            missing = sorted(required - set(names))
            check("every required tool is exposed over MCP", not missing,
                  f"{len(names)} tools, missing {missing}")

            # The semantic layer, exercised through the real protocol rather
            # than the raw bridge - this is the path Claude Desktop uses.
            sv = payload(await s.call_tool("survey_model",
                                           {"write_names": False}))
            check("survey_model via MCP", bool(sv.get("levels")),
                  f"{len(sv.get('levels', []))} levels, "
                  f"{len(sv.get('rooms', []))} rooms, "
                  f"{len(sv.get('elements', []))} elements")
            cov = sv.get("coverage") or {}
            check("survey reports coverage via MCP",
                  "horizontal_accounted_pct" in cov,
                  f"{cov.get('horizontal_accounted_pct')}%")

            db = payload(await s.call_tool("describe_building", {}))
            check("describe_building via MCP", bool(db.get("levels")),
                  f"levels={[lv['id'] for lv in db.get('levels', [])]}")
            check("describe_building stays compact",
                  len(json.dumps(db)) < 6000, f"{len(json.dumps(db))} chars")

            fd = payload(await s.call_tool("find", {"query": "el cuarto mas grande"}))
            check("find via MCP returns explained matches",
                  bool(fd.get("matches")) and
                  all(m.get("why") for m in fd["matches"]),
                  f"top={fd['matches'][0]['slug'] if fd.get('matches') else None}")

            au = payload(await s.call_tool("audit_model", {}))
            check("audit_model via MCP", "findings" in au,
                  f"{au.get('count')} findings")

            # A survey name must work as `ref` on a geometry tool over MCP -
            # that is the whole point of issuing names.
            if fd.get("matches"):
                lc = payload(await s.call_tool(
                    "locate", {"ref": fd["matches"][0]["slug"], "zoom": False}))
                check("a survey name works as ref over MCP",
                      "located" in lc, lc.get("located"))

            hc = payload(await s.call_tool("health_check", {}))
            check("health_check: sketchup connected",
                  hc.get("sketchup_connected") is True,
                  f"ext={hc.get('extension_version')} su={hc.get('sketchup')}")

            mi = payload(await s.call_tool("get_model_info",
                                           {"include_top_level": False}))
            # Forma, no una cifra de un modelo concreto. La version anterior
            # exigia containers > 900 -un numero de CASA CUMBRES- y fallaba en
            # hill-house, que tiene 2 porque es todo caras sueltas: el dato
            # correcto marcado como error. Una asercion atada a un modelo
            # miente en cuanto se abre otro.
            check("get_model_info via MCP",
                  isinstance(mi.get("containers"), int) and "storeys" in mi,
                  f"containers={mi.get('containers')} "
                  f"storeys={len(mi.get('storeys', []))} "
                  f"slabs={len(mi.get('slabs', []))}")

            ops = await s.call_tool("list_openings", {})
            data = json.loads(ops.content[0].text) if not ops.isError else []
            # FastMCP list-returning tools may deliver one content item per
            # element; normalize
            if isinstance(data, dict):
                data = [json.loads(c.text) for c in ops.content]
            w1 = [o for o in data
                  if "PROPUESTA" in o.get("container_path", "")
                  and abs(o.get("width", 0) - 1.50) < 0.02
                  and abs(o.get("height", 0) - 1.80) < 0.02
                  and o.get("center", [0, 0, 9])[2] < 3.0]
            # This mutation round-trip is written against CASA CUMBRES and
            # its PROPUESTA copy. Skip it on any other model rather than
            # reporting a failure that only means "different file open".
            if not w1:
                print("[SKIP] mutation round-trip - needs the CASA CUMBRES "
                      "model with its PROPUESTA copy open")
            else:
                check("PB-W1 found via MCP", len(w1) == 1, w1[0]["id"])

            if w1:
                r1 = payload(await s.call_tool("resize_opening", {
                    "opening_id": w1[0]["id"], "width": 1.2, "height": 1.0,
                    "sill": 0.9}))
                check("MCP resize verified", r1.get("verified") is True,
                      r1.get("achieved"))
                check("auto-snapshot fired", bool(r1.get("snapshot")),
                      (r1.get("snapshot") or {}).get("file",
                                                     r1.get("snapshot")))
                r2 = payload(await s.call_tool("resize_opening", {
                    "opening_id": r1.get("new_id", w1[0]["id"]),
                    "width": 1.5, "height": 1.8, "sill": 0.5}))
                check("MCP resize back verified", r2.get("verified") is True,
                      r2.get("achieved"))

            vs = payload(await s.call_tool("list_versions", {}))
            check("versions listed via MCP",
                  len(vs.get("versions", [])) >= 3, len(vs.get("versions", [])))

    print()
    if FAILURES:
        print("FAILURES:", FAILURES)
        sys.exit(1)
    print("ALL PASS (stdio)")


if __name__ == "__main__":
    asyncio.run(main())
