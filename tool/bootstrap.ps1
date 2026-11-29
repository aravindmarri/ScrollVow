# Prepares a fresh checkout on Windows: fetches packages and runs the two code
# generators (Pigeon for the native bridge, build_runner for the database).
#
#   powershell -ExecutionPolicy Bypass -File tool\bootstrap.ps1
#
# Requires the Flutter SDK (3.50 or later) on PATH. See docs/windows-development.md.

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Error 'The Flutter SDK was not found on PATH. See docs/windows-development.md.'
}

function Invoke-Step {
    param([string] $Title, [scriptblock] $Action)
    Write-Host ''
    Write-Host "==> $Title"
    & $Action
    if ($LASTEXITCODE -ne 0) {
        Write-Error "$Title failed with exit code $LASTEXITCODE."
    }
}

Invoke-Step 'Fetching packages' { flutter pub get }
Invoke-Step 'Generating the native bridge (Pigeon)' { dart run pigeon --input pigeons/protection_api.dart }
Invoke-Step 'Generating database code (Drift)' { dart run build_runner build --delete-conflicting-outputs }

Write-Host ''
Write-Host 'Done. Next: powershell -File tool\check.ps1'
