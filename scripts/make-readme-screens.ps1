# Makes the phone and Windows screenshots for the public README, from made-up test data only
# (Mara Ellis, Drift Line ... never a real phone capture).
#
# Run from anywhere:  powershell -File scripts\make-readme-screens.ps1
#
# What it does:
#   1. Runs app/test/readme/readme_screens_test.dart with SERENE_README_RENDER=1
#      (the test is skipped otherwise, so CI never runs it).
#   2. The test draws every screen at 1080 x 1920 with the mockup fixtures and the
#      same status bar, downscales it to 540 x 960, clips it to a rounded phone
#      frame (48 px corners, thin light border, transparent outside) and writes
#      docs/readme/screens/<name>.png.
#   3. Lists the files and warns about any PNG over 400 KB.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$env:JAVA_HOME = Join-Path $root 'tools\jdk17'
$env:SERENE_README_RENDER = '1'
$flutter = Join-Path $root 'tools\flutter\bin\flutter.bat'

Push-Location (Join-Path $root 'app')
try {
    & $flutter test test/readme/readme_screens_test.dart
    if ($LASTEXITCODE -ne 0) { throw "render test failed ($LASTEXITCODE)" }
} finally {
    Pop-Location
}

$out = Join-Path $root 'docs\readme\screens'
Get-ChildItem $out -Filter *.png | ForEach-Object {
    $kb = [math]::Round($_.Length / 1KB)
    $flag = if ($kb -gt 400) { '  <-- over 400 KB' } else { '' }
    '{0,-18} {1,5} KB{2}' -f $_.Name, $kb, $flag
}
