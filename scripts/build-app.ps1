# Builds the Serene APK with the Supabase project built in.
#
# The project URL and anon key come from .env at the repo root (gitignored):
#   SUPABASE_URL=https://xxxx.supabase.co
#   SUPABASE_ANON_KEY=eyJ...
# They are passed to Flutter with --dart-define-from-file through a file in
# app\build (also gitignored), so they are never committed. The app reads
# them with String.fromEnvironment and sets up sync silently at start
# (app/lib/core/start_core.dart); users only ever see "Sign in".
# Without .env the app builds fine, just without sync.
#
# Usage (from anywhere):
#   powershell -ExecutionPolicy Bypass -File scripts\build-app.ps1            # debug APK
#   powershell -ExecutionPolicy Bypass -File scripts\build-app.ps1 -Release   # release APK
# Hold app\.build-lock while it runs (see plans/fix-round-1.md).
param(
    [switch]$Release,
    # Extra arguments for flutter build apk, e.g. --target-platform android-arm64
    [string[]]$Extra = @()
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$app = Join-Path $repo "app"

$env:JAVA_HOME = Join-Path $repo "tools\jdk17"
$env:GRADLE_USER_HOME = Join-Path $repo "tools\gradle-home"
$flutter = Join-Path $repo "tools\flutter\bin\flutter.bat"

# .env -> defines file (only the two keys the app needs).
$defines = @{}
$envFile = Join-Path $repo ".env"
if (Test-Path $envFile) {
    foreach ($line in Get-Content $envFile) {
        if ($line -match '^\s*(SUPABASE_URL|SUPABASE_ANON_KEY)\s*=\s*(.*?)\s*$') {
            $value = $Matches[2].Trim('"', "'")
            $name = if ($Matches[1] -eq "SUPABASE_URL") { "SERENE_SUPABASE_URL" } else { "SERENE_SUPABASE_ANON_KEY" }
            $defines[$name] = $value
        }
    }
}
$buildDir = Join-Path $app "build"
New-Item -ItemType Directory -Force $buildDir | Out-Null
$definesFile = Join-Path $buildDir "serene-defines.json"
# UTF-8 without a BOM (Flutter's JSON reader refuses a BOM).
[System.IO.File]::WriteAllText($definesFile, ($defines | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
if ($defines.Count -eq 2) {
    Write-Host "Supabase project built in from .env"
} else {
    Write-Warning "No SUPABASE_URL / SUPABASE_ANON_KEY in .env: building without sync"
}

$mode = if ($Release) { "--release" } else { "--debug" }
Push-Location $app
try {
    & $flutter build apk $mode "--dart-define-from-file=$definesFile" @Extra
    if ($LASTEXITCODE -ne 0) { throw "flutter build failed ($LASTEXITCODE)" }
} finally {
    Pop-Location
}
