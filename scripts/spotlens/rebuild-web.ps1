$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot 'apps/parking_web')
try {
    & flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency resolution failed.' }
    & flutter build web --no-web-resources-cdn
    if ($LASTEXITCODE -ne 0) { throw 'Flutter build failed.' }
    Copy-Item -Path 'build/web/*' -Destination (Join-Path $PSScriptRoot 'public') -Recurse -Force
} finally { Pop-Location }
