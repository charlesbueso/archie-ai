# Instalador de Archie (Windows).
#
# Se ejecuta con doble clic en "Instalar Archie (Windows).bat".
#
# Nota de diseno: NO se le pregunta nada al usuario. Los usuarios beta son
# arquitectos, no programadores; una pregunta tipo [y/N] en una consola negra
# es donde se abandona la instalacion. Si hizo doble clic en el instalador,
# ya dijo que si.
param([Parameter(ValueFromRemainingArguments = $true)] $Extra)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

Write-Host ""
Write-Host "  ARCHIE - instalacion" -ForegroundColor Cyan
Write-Host "  --------------------"
Write-Host ""

if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    Write-Host "  Preparando el motor interno (1 de 2)... " -NoNewline
    try {
        Invoke-RestMethod https://astral.sh/uv/install.ps1 | Invoke-Expression | Out-Null
        $env:Path = "$env:USERPROFILE\.local\bin;$env:Path"
        Write-Host "listo" -ForegroundColor Green
    } catch {
        Write-Host "fallo" -ForegroundColor Red
        Write-Host ""
        Write-Host "  No se pudo descargar el motor interno." -ForegroundColor Red
        Write-Host "  Casi siempre es la conexion a internet o un antivirus."
        Write-Host "  Vuelve a intentarlo; si sigue fallando, mandale esta"
        Write-Host "  ventana completa a Carlos."
        Write-Host ""
        Read-Host "  Presiona Enter para cerrar"
        exit 1
    }
} else {
    Write-Host "  Motor interno (1 de 2)... " -NoNewline
    Write-Host "ya estaba" -ForegroundColor Green
}

Write-Host "  Conectando Archie con Claude (2 de 2)..."
Write-Host ""

$py = Get-Command python -ErrorAction SilentlyContinue
if ($py) {
    python install.py @Extra
} else {
    uv run --no-project python install.py @Extra
}
