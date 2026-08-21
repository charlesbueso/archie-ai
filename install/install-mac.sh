#!/bin/bash
# Instalador de Archie (macOS).
#
# Se ejecuta con doble clic en "Instalar Archie (Mac).command".
#
# Nota de diseno: NO se le pregunta nada al usuario. Los usuarios beta son
# arquitectos, no programadores; una pregunta tipo [y/N] en una terminal
# negra es donde se abandona la instalacion. Si hizo doble clic en el
# instalador, ya dijo que si.
set -e
cd "$(dirname "$0")"

echo ""
echo "  ARCHIE - instalacion"
echo "  --------------------"
echo ""

if ! command -v uv >/dev/null 2>&1; then
  printf "  Preparando el motor interno (1 de 2)... "
  if curl -LsSf https://astral.sh/uv/install.sh | sh >/dev/null 2>&1; then
    export PATH="$HOME/.local/bin:$PATH"
    echo "listo"
  else
    echo "fallo"
    echo ""
    echo "  No se pudo descargar el motor interno."
    echo "  Casi siempre es la conexion a internet."
    echo "  Vuelve a intentarlo; si sigue fallando, mandale esta"
    echo "  ventana completa a Carlos."
    echo ""
    exit 1
  fi
else
  echo "  Motor interno (1 de 2)... ya estaba"
fi

echo "  Conectando Archie con Claude (2 de 2)..."
echo ""

if command -v python3 >/dev/null 2>&1; then
  python3 install.py
else
  uv run --no-project python install.py
fi
