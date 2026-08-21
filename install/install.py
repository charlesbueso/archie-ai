"""Instalador de Archie — conecta Archie con Claude Desktop.

Lo lanzan los instaladores de doble clic; nadie deberia tener que ejecutarlo
a mano.

Todo lo que ve el usuario esta en espanol y sin jerga: los usuarios beta son
arquitectos, no programadores. Las unicas palabras en ingles que aparecen son
los nombres de los menus de SketchUp, porque asi es exactamente como los ve
en su pantalla.

Que hace:
  1. escribe ~/Archie/config.json con valores seguros si no existe
  2. respalda la configuracion de Claude Desktop y registra el servidor
  3. imprime los dos pasos que faltan, con lo que va a ver en cada uno

Nunca borra nada y se puede volver a correr sin problema.
"""
import json
import platform
import shutil
import subprocess
import sys
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
SERVER_DIR = (HERE.parent / "server").resolve()

# --probar: recorre todo sin escribir nada. Existe para poder verificar un
# release recien empaquetado sin repuntar la configuracion real de Claude
# Desktop de quien lo prueba - hacerlo desde una carpeta temporal dejaria a
# esa persona con Archie apuntando a una carpeta que ya no existe.
DRY = "--probar" in sys.argv or "--dry-run" in sys.argv


def fail(msg: str) -> None:
    print("")
    print("  ALGO SALIO MAL")
    print("  " + msg)
    print("")
    print("  Mandale una foto de esta ventana a Carlos y lo revisamos.")
    print("")
    sys.exit(1)


def claude_config_path() -> Path:
    sysname = platform.system()
    if sysname == "Darwin":
        return (Path.home() / "Library" / "Application Support" / "Claude"
                / "claude_desktop_config.json")
    if sysname == "Windows":
        import os
        appdata = os.environ.get("APPDATA", Path.home() / "AppData" / "Roaming")
        return Path(appdata) / "Claude" / "claude_desktop_config.json"
    return Path.home() / ".config" / "Claude" / "claude_desktop_config.json"


def main() -> None:
    if not SERVER_DIR.joinpath("pyproject.toml").exists():
        fail("No encuentro los archivos de Archie junto a este instalador."
             "\n  Suele pasar cuando se abre el instalador DENTRO del zip."
             "\n  Descomprime la carpeta primero y vuelve a intentarlo.")

    if not shutil.which("uv"):
        fail("No se instalo el motor interno."
             "\n  Cierra esta ventana y vuelve a abrir el instalador.")

    home = Path.home() / "Archie"
    home.mkdir(exist_ok=True)
    cfg_file = home / "config.json"
    if not cfg_file.exists():
        if not DRY:
            cfg_file.write_text(json.dumps({
                "port": 9876, "host": "127.0.0.1", "autostart": True,
                "dev_mode": False, "log_dir": None,
                "autosnapshot": True, "max_versions": 20,
            }, indent=2), encoding="utf-8")
        print("  Preferencias creadas." + ("  [prueba]" if DRY else ""))
    else:
        print("  Preferencias anteriores conservadas.")

    cc = claude_config_path()
    if not DRY:
        cc.parent.mkdir(parents=True, exist_ok=True)
    config = {}
    if cc.exists():
        backup = cc.with_suffix(f".backup-{datetime.now():%Y%m%d-%H%M%S}.json")
        if not DRY:
            shutil.copy2(cc, backup)
        print("  Respaldo de tu configuracion de Claude guardado."
              + ("  [prueba]" if DRY else ""))
        try:
            config = json.loads(cc.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            fail("La configuracion de Claude Desktop esta danada."
                 f"\n  Archivo: {cc}")
    config.setdefault("mcpServers", {})["archie"] = {
        "command": "uv",
        "args": ["run", "--project", str(SERVER_DIR), "archie-mcp"],
    }
    if not DRY:
        cc.write_text(json.dumps(config, indent=2), encoding="utf-8")
    print("  Archie quedo conectado con Claude." + ("  [prueba]" if DRY else ""))
    if DRY:
        print("")
        print("  MODO PRUEBA: no se escribio nada. Se habria registrado:")
        print("    " + json.dumps(config["mcpServers"]["archie"]))

    # Preparar el entorno AHORA y no en el primer arranque de Claude.
    #
    # `uv run` construye el entorno la primera vez que se ejecuta: descarga
    # unos 39 paquetes. Si eso pasa cuando Claude Desktop lanza el servidor,
    # Claude se cansa de esperar y muestra "Server disconnected" — y la
    # primerisima experiencia del arquitecto es un error. Le paso a Carlos en
    # su propia maquina, con la cache caliente; en una maquina nueva bajando
    # de internet es peor.
    #
    # Aqui el usuario ya sabe que esta instalando y una barra que tarda es
    # normal. Si falla, no se aborta: Claude lo reintentara solo, nada mas
    # que lento.
    if not DRY:
        print("  Preparando el entorno (puede tardar 1 o 2 minutos)...")
        try:
            subprocess.run(
                [shutil.which("uv") or "uv", "run", "--project", str(SERVER_DIR),
                 "python", "-c", "pass"],
                check=True, capture_output=True, timeout=900)
            print("  Entorno listo.")
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired,
                FileNotFoundError, OSError):
            print("  (se preparara solo la primera vez que abras Claude;")
            print("   si te dice que no puede conectar, cierra Claude y")
            print("   vuelve a abrirlo una vez mas)")

    rbz = sorted(HERE.parent.glob("archie_sketchup_v*.rbz"))
    nombre = rbz[-1].name if rbz else "archie_sketchup_....rbz"
    mac = platform.system() == "Darwin"

    print("")
    print("  ===================================================")
    print("   LISTO. Faltan 2 pasos que tienes que hacer tu.")
    print("  ===================================================")
    print("")
    print("  PASO 1 - Meter Archie dentro de SketchUp")
    print("")
    print("    Abre SketchUp y ve al menu de arriba:")
    print("")
    print("        Window  ->  Extension Manager")
    print("")
    print("    Abajo a la izquierda hay un boton azul:")
    print("")
    print("        Install Extension")
    print("")
    print("    Te va a pedir un archivo. Elige este, que esta")
    print("    en esta misma carpeta:")
    print("")
    print("        " + nombre)
    print("")
    print("    Si SketchUp lo rechaza por no estar firmado, ve a:")
    print("")
    print("        Window -> Preferences -> Extensions")
    print("")
    print("    y cambia la politica a  Unrestricted.  Luego")
    print("    vuelve a instalarlo.")
    print("")
    print("    (Los menus de SketchUp estan en ingles aunque")
    print("     tengas el sistema en espanol.)")
    print("")
    print("    Al terminar: cierra SketchUp y abrelo otra vez.")
    print("")
    print("  PASO 2 - Reiniciar Claude POR COMPLETO")
    print("")
    print("    Cerrar la ventana no basta. Busca el icono de Claude")
    if mac:
        print("    arriba a la derecha, en la barra de menus,")
    else:
        print("    abajo a la derecha, junto al reloj,")
    print("    dale clic y elige  Quit  (Salir).")
    print("")
    print("    Vuelve a abrir Claude.")
    print("")
    print("  ===================================================")
    print("   PARA PROBAR QUE FUNCIONA")
    print("  ===================================================")
    print("")
    print("    1. Abre en SketchUp un modelo TUYO que ya hayas")
    print("       guardado (mejor una copia).")
    print("")
    print("    2. En Claude, escribe tal cual:")
    print("")
    print("         Estudia el modelo que tengo abierto en SketchUp")
    print("")
    print("    3. Debe contestarte con los niveles y los cuartos")
    print("       que encontro. De ahi en adelante, preguntale")
    print("       lo que quieras sobre tu proyecto.")
    print("")


if __name__ == "__main__":
    main()
