# Runs every check that works on Windows, in the order CI runs them.
#
#   powershell -ExecutionPolicy Bypass -File tool\check.ps1
#
# What this cannot do: compile Swift, build the iOS app or run the native
# tests. Those need macOS and run in GitHub Actions (.github/workflows/ci.yml).

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

$failures = @()

function Invoke-Check {
    param([string] $Title, [scriptblock] $Action)
    Write-Host ''
    Write-Host "==> $Title"
    & $Action
    if ($LASTEXITCODE -ne 0) {
        $script:failures += $Title
        Write-Host "FAILED: $Title" -ForegroundColor Red
    }
}

# Checks that need only Python.
Invoke-Check 'Source structure' { python tool/check/lint_structure.py }
Invoke-Check 'Offline guard' { python tool/check/offline_guard.py }
Invoke-Check 'Bridge consistency (Pigeon contract, Swift, Dart)' { python tool/check/bridge_consistency.py }
Invoke-Check 'Xcode project is up to date' { python tool/xcodeproj/generate.py --check }

# Checks that need the Flutter SDK.
if (Get-Command flutter -ErrorAction SilentlyContinue) {
    if (-not (Test-Path 'lib/core/platform/generated/protection_api.g.dart')) {
        Write-Host 'Generated code is missing. Run tool\bootstrap.ps1 first.' -ForegroundColor Yellow
        $failures += 'Generated code'
    } else {
        Invoke-Check 'Formatting' { dart format --output=none --set-exit-if-changed lib test pigeons integration_test }
        Invoke-Check 'Static analysis' { flutter analyze --no-fatal-infos }
        Invoke-Check 'Unit and widget tests' { flutter test }
        # The same guard again, this time over every package the app really ships.
        Invoke-Check 'Offline guard (resolved dependencies)' {
            dart pub deps --json | python tool/check/offline_guard.py --deps-json -
        }
    }
} else {
    Write-Host ''
    Write-Host 'Flutter SDK not found: formatting, analysis and tests were skipped.' -ForegroundColor Yellow
    $failures += 'Flutter SDK not installed (Dart checks skipped)'
}

Write-Host ''
if ($failures.Count -eq 0) {
    Write-Host 'All checks passed.' -ForegroundColor Green
    exit 0
}
Write-Host 'Checks that did not pass:' -ForegroundColor Red
$failures | ForEach-Object { Write-Host "  - $_" }
exit 1
