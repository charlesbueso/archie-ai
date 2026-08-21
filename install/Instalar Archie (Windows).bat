@echo off
rem Doble clic para instalar Archie. Este archivo solo lanza el instalador
rem real sin que nadie tenga que hacer clic derecho ni saber que es
rem PowerShell. Vive en la RAIZ del zip a proposito.
title Instalar Archie
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install\install-windows.ps1"
echo.
pause
