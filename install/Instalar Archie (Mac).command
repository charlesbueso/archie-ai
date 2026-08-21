#!/bin/bash
# Doble clic para instalar Archie. macOS abre este archivo en la Terminal
# automaticamente, asi que el arquitecto nunca tiene que abrirla el mismo.
# Vive en la RAIZ del zip: si esta enterrado en una subcarpeta, no se
# encuentra y no se usa.
cd "$(dirname "$0")"
bash ./install/install-mac.sh
echo ""
echo "  Ya puedes cerrar esta ventana."
echo ""
