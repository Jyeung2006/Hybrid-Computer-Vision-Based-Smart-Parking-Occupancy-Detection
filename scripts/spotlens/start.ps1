param([int]$Port = 8765)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    if (-not (Test-Path '.venv/Scripts/python.exe')) {
        & py -3.12 -m venv .venv
        if ($LASTEXITCODE -ne 0) { throw 'Install Python 3.12, then run start.ps1 again.' }
        & ./.venv/Scripts/python.exe -m pip install -r requirements-runtime.txt
        if ($LASTEXITCODE -ne 0) { throw 'Dependency installation failed.' }
    }
    & ./.venv/Scripts/python.exe serve.py --port $Port
    if ($LASTEXITCODE -ne 0) { throw 'Spotlens exited with an error.' }
} finally { Pop-Location }
