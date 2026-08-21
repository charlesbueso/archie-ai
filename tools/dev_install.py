"""Instala la version de trabajo de Archie en SketchUp, sin reiniciar nada.

    .venv/Scripts/python.exe tools/dev_install.py
    .venv/Scripts/python.exe tools/dev_install.py --watch
    .venv/Scripts/python.exe tools/dev_install.py --bump 0.5.1
    .venv/Scripts/python.exe tools/dev_install.py --claude

Por que existe
--------------
El ciclo a mano era: editar los .rb, acordarse de copiarlos a la carpeta
Plugins de SketchUp, acordarse de recargarlos dentro de SketchUp, y descubrir
media hora despues que se estaba probando la version anterior. Eso choca en
cada sesion y no deja rastro: los sintomas son "arregle el bug y sigue igual".

Lo que hace:

  1. copia extension/ -> la carpeta Plugins de SketchUp (detectada sola)
  2. BORRA los .rb que sobran alla y ya no existen aqui  — un archivo
     renombrado dejaba una copia vieja cargandose para siempre
  3. recarga los modulos DENTRO de SketchUp por el puente, en el orden de
     dependencias, sin cerrar SketchUp ni perder el modelo abierto
  4. comprueba que la version que responde el puente es la del repo
  5. comprueba que Claude Desktop lance ESTE servidor y no otra copia
     (--claude lo repunta al repo; hay que reiniciar Claude despues)

--bump X.Y.Z cambia las CUATRO cadenas de version a la vez (extension,
archie_mcp.rb, __init__.py, pyproject.toml). Se desincronizaban solas y
depurar una desincronizacion de version es tiempo tirado.
"""
from __future__ import annotations

import json
import platform
import re
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_ROOT_RB = ROOT / "extension" / "archie_mcp.rb"
SRC_DIR = ROOT / "extension" / "archie_mcp"

# Orden de dependencias: util no depende de nadie, server depende de todo.
# Cargar fuera de orden deja constantes a medias y errores que no dicen nada.
LOAD_ORDER = ["util", "grid", "config", "versioning", "introspect",
              "edit", "create", "survey", "server"]

PORT = 9876
if "--port" in sys.argv:
    PORT = int(sys.argv[sys.argv.index("--port") + 1])


def plugins_dir() -> Path:
    """Carpeta Plugins de SketchUp. Se elige la version mas reciente."""
    if platform.system() == "Darwin":
        base = Path.home() / "Library" / "Application Support" / "SketchUp"
    else:
        base = Path.home() / "AppData" / "Roaming" / "SketchUp"
    candidates = sorted(base.glob("SketchUp *"), reverse=True)
    for c in candidates:
        p = c / "SketchUp" / "Plugins"
        if p.is_dir():
            return p
    raise SystemExit(f"[X] no encuentro la carpeta Plugins de SketchUp bajo {base}")


def repo_version() -> str:
    txt = (ROOT / "server" / "archie_mcp" / "__init__.py").read_text(encoding="utf-8")
    return re.search(r'__version__ = "([^"]+)"', txt).group(1)


def bump(new: str) -> None:
    """Las cuatro cadenas de version, de una sola vez."""
    edits = [
        (ROOT / "server" / "archie_mcp" / "__init__.py",
         r'__version__ = "[^"]+"', f'__version__ = "{new}"'),
        (ROOT / "server" / "pyproject.toml",
         r'^version = "[^"]+"', f'version = "{new}"'),
        (ROOT / "extension" / "archie_mcp.rb",
         r"ex\.version     = '[^']+'", f"ex.version     = '{new}'"),
        (ROOT / "extension" / "archie_mcp" / "server.rb",
         r"VERSION = '[^']+'\.freeze", f"VERSION = '{new}'.freeze"),
    ]
    for path, pattern, repl in edits:
        text = path.read_text(encoding="utf-8")
        new_text, n = re.subn(pattern, repl, text, count=1, flags=re.M)
        if n != 1:
            raise SystemExit(f"[X] no pude cambiar la version en {path.name}")
        path.write_text(new_text, encoding="utf-8")
        print(f"  {path.name:20} -> {new}")


def call(method: str, params: dict | None = None, timeout: int = 60):
    s = socket.create_connection(("127.0.0.1", PORT), timeout=timeout)
    s.sendall((json.dumps({"id": 1, "method": method,
                           "params": params or {}}) + "\n").encode("utf-8"))
    s.settimeout(timeout)
    line = s.makefile("r", encoding="utf-8").readline()
    s.close()
    r = json.loads(line)
    if r.get("error"):
        raise RuntimeError(r["error"]["message"])
    return r["result"]


def copy_files(dest: Path) -> tuple[int, list[str]]:
    pkg = dest / "archie_mcp"
    pkg.mkdir(parents=True, exist_ok=True)
    shutil.copy2(SRC_ROOT_RB, dest / "archie_mcp.rb")

    ours = {f.name for f in SRC_DIR.glob("*.rb")}
    for f in sorted(SRC_DIR.glob("*.rb")):
        shutil.copy2(f, pkg / f.name)

    # Un .rb renombrado deja su copia vieja aqui, y SketchUp la sigue
    # cargando: se depura codigo que ya no existe en el repo.
    stale = []
    for f in sorted(pkg.glob("*.rb")):
        if f.name not in ours:
            f.unlink()
            stale.append(f.name)
    return len(ours) + 1, stale


def reload_in_sketchup() -> str:
    """Recarga en caliente. Necesita dev_mode; si no, hay que reiniciar."""
    base = (plugins_dir() / "archie_mcp").as_posix()
    code = "$VERBOSE=nil; " + "; ".join(
        f'load "{base}/{m}.rb"' for m in LOAD_ORDER) + '; "ok"'
    call("eval_ruby", {"code": code}, timeout=180)
    return call("archie_info")["version"]


def sync(verbose: bool = True) -> bool:
    dest = plugins_dir()
    n, stale = copy_files(dest)
    want = repo_version()
    if verbose:
        print(f"  copiados {n} archivos -> {dest}")
        for s in stale:
            print(f"  borrado sobrante: archie_mcp/{s}")

    try:
        got = reload_in_sketchup()
    except (ConnectionRefusedError, OSError):
        if verbose:
            print("  SketchUp no esta abierto — se cargara al abrirlo")
        return True
    except RuntimeError as e:
        if "dev_mode" in str(e):
            print("  [!] no se pudo recargar en caliente: dev_mode esta apagado")
            print("      pon dev_mode: true en ~/Archie/config.json, o reinicia")
            print("      SketchUp para tomar la copia nueva")
            return False
        raise

    ok = got == want
    mark = "OK" if ok else "DESINCRONIZADO"
    print(f"  recargado en SketchUp: extension {got} / repo {want}  [{mark}]")
    if verbose:
        check_claude(fix="--claude" in sys.argv)
    if not ok:
        print("      la extension responde otra version que el repo — casi")
        print("      siempre es una segunda copia instalada en Plugins")
    return ok


def claude_config_path() -> Path:
    if platform.system() == "Darwin":
        return (Path.home() / "Library" / "Application Support" / "Claude"
                / "claude_desktop_config.json")
    if platform.system() == "Windows":
        import os
        appdata = os.environ.get("APPDATA", Path.home() / "AppData" / "Roaming")
        return Path(appdata) / "Claude" / "claude_desktop_config.json"
    return Path.home() / ".config" / "Claude" / "claude_desktop_config.json"


def claude_server_dir() -> Path | None:
    """Que copia del servidor Python lanza Claude Desktop."""
    cc = claude_config_path()
    if not cc.exists():
        return None
    try:
        cfg = json.loads(cc.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        return None
    args = cfg.get("mcpServers", {}).get("archie", {}).get("args", [])
    for i, a in enumerate(args):
        if a == "--project" and i + 1 < len(args):
            return Path(args[i + 1])
    return None


def check_claude(fix: bool = False) -> bool:
    """La MITAD OLVIDADA del ciclo, y la que costo una sesion entera de pruebas.

    dev_install recarga la extension Ruby dentro de SketchUp, pero Claude
    Desktop lanza su PROPIA copia del servidor Python desde donde diga su
    configuracion. Estuvo apuntando a C:/Archie/archie-beta-0.4.1 mientras el
    repo iba en 0.5.0: la extension respondia 0.5.0, el servidor 0.4.1, y las
    seis herramientas nuevas sencillamente no existian en la conversacion.
    Nada falla — simplemente se prueba la version de hace dos semanas.
    """
    repo_server = (ROOT / "server").resolve()
    current = claude_server_dir()
    want = repo_version()

    if current is None:
        print("  Claude Desktop: no hay entrada 'archie' en su configuracion")
        return False

    if current.resolve() == repo_server:
        print(f"  Claude Desktop: apunta al repo  [OK {want}]")
        return True

    got = "?"
    init = current / "archie_mcp" / "__init__.py"
    if init.exists():
        m = re.search(r'__version__ = "([^"]+)"', init.read_text(encoding="utf-8"))
        got = m.group(1) if m else "?"

    print("  [!] Claude Desktop NO apunta al repo")
    print(f"      corre:  {current}   (version {got})")
    print(f"      repo:   {repo_server}   (version {want})")
    if not fix:
        print("      arreglalo con:  dev_install.py --claude")
        return False

    cc = claude_config_path()
    backup = cc.with_suffix(f".backup-{time.strftime('%Y%m%d-%H%M%S')}.json")
    shutil.copy2(cc, backup)
    cfg = json.loads(cc.read_text(encoding="utf-8"))
    cfg.setdefault("mcpServers", {})["archie"] = {
        "command": "uv",
        "args": ["run", "--project", str(repo_server), "archie-mcp"],
    }
    cc.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
    print(f"      respaldo: {backup.name}")
    print(f"      repuntado -> {repo_server}")

    # Construir el entorno YA. Si se deja para el primer arranque de Claude
    # Desktop, uv se pone a resolver dependencias, Claude se cansa de esperar
    # y muestra "Server disconnected" — que es justo lo que paso al repuntar
    # este config la primera vez.
    print("      preparando el entorno del servidor...", end=" ", flush=True)
    try:
        subprocess.run([shutil.which("uv") or "uv", "run", "--project",
                        str(repo_server), "python", "-c", "pass"],
                       check=True, capture_output=True, timeout=900)
        print("listo")
    except Exception as e:  # noqa: BLE001
        print(f"fallo ({type(e).__name__}) - el primer arranque sera lento")
    print("      REINICIA Claude Desktop por completo (icono junto al reloj -> Quit)")
    return True


def watch() -> None:
    print("  vigilando extension/ — Ctrl+C para salir")
    seen: dict[Path, float] = {}
    while True:
        files = list(SRC_DIR.glob("*.rb")) + [SRC_ROOT_RB]
        now = {f: f.stat().st_mtime for f in files}
        if seen and now != seen:
            changed = [f.name for f in now if seen.get(f) != now[f]]
            print(f"\n  cambio: {', '.join(changed)}")
            try:
                sync()
            except Exception as e:  # noqa: BLE001 — un watcher no debe morirse
                print(f"  [X] {type(e).__name__}: {e}")
        seen = now
        time.sleep(1.0)


def hook() -> None:
    """Modo gancho: lo llama Claude Code despues de cada edicion.

    Lee el JSON del gancho por stdin y decide solo. Se hace aqui y no en el
    comando del gancho porque asi no depende de jq (que no esta en esta
    maquina) y porque la logica queda versionada y se puede probar.

    Regla de oro de un gancho: NUNCA tumbar el turno. Cualquier fallo se
    reporta y se sale con 0. Solo habla cuando hay algo que decir; en el
    caso normal se queda callado para no llenar la sesion de ruido.
    """
    try:
        raw = sys.stdin.read()
        data = json.loads(raw) if raw.strip() else {}
    except (json.JSONDecodeError, OSError):
        return

    path = (data.get("tool_input", {}).get("file_path")
            or data.get("tool_response", {}).get("filePath") or "")
    norm = str(path).replace("\\", "/").lower()
    if "/extension/" not in norm or not norm.endswith(".rb"):
        return

    try:
        dest = plugins_dir()
        n, stale = copy_files(dest)
        want = repo_version()
    except Exception as e:  # noqa: BLE001
        print(json.dumps({"systemMessage": f"Archie: no se pudo copiar a SketchUp — {e}"}))
        return

    notes = [f"borrado sobrante {s}" for s in stale]
    try:
        got = reload_in_sketchup()
    except (ConnectionRefusedError, OSError):
        return  # SketchUp cerrado: se copio y se cargara al abrirlo. Sin ruido.
    except RuntimeError as e:
        msg = ("Archie: copiado, pero sin recarga en caliente (dev_mode apagado) — "
               "reinicia SketchUp") if "dev_mode" in str(e) else f"Archie: {e}"
        print(json.dumps({"systemMessage": msg}))
        return
    except Exception as e:  # noqa: BLE001
        print(json.dumps({"systemMessage": f"Archie: fallo la recarga — {e}"}))
        return

    if got != want:
        notes.append(f"DESINCRONIZADO: SketchUp responde {got}, el repo es {want}")
    if notes:
        print(json.dumps({"systemMessage": "Archie: " + "; ".join(notes)}))


def main() -> None:
    if "--hook" in sys.argv:
        hook()
        return
    if "--bump" in sys.argv:
        new = sys.argv[sys.argv.index("--bump") + 1]
        if not re.fullmatch(r"\d+\.\d+\.\d+", new):
            raise SystemExit("[X] la version debe ser X.Y.Z")
        print(f"subiendo version -> {new}")
        bump(new)
        print()

    print(f"instalando Archie {repo_version()} en SketchUp")
    if "--watch" in sys.argv:
        sync()
        watch()
    else:
        sys.exit(0 if sync() else 1)


if __name__ == "__main__":
    main()
