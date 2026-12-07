# Builds the Rust core (crate serene-api -> libserene_api.so) for Android
# and copies the libraries into app/android/app/src/main/jniLibs/<abi>/.
#
# Usage (from anywhere):
#   powershell -ExecutionPolicy Bypass -File scripts\build-android-core.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\build-android-core.ps1 -TargetDir core\target\join -Abis arm64-v8a
#
# Then build the app:  cd app; flutter build apk --release
param(
    # Cargo build folder. Each chat uses its own (core\target\<chat>).
    [string]$TargetDir = "core\target\wave0",
    # Android ABIs to build. arm64-v8a is what real phones need.
    [string[]]$Abis = @("arm64-v8a", "armeabi-v7a", "x86_64"),
    # Must match minSdk in app/android/app/build.gradle.kts.
    [int]$Platform = 24,
    # Build profile: release (default) or dev.
    [switch]$Debug
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot

if (-not [System.IO.Path]::IsPathRooted($TargetDir)) {
    $TargetDir = Join-Path $repo $TargetDir
}
$env:CARGO_TARGET_DIR = $TargetDir

if (-not $env:ANDROID_NDK_HOME -or -not (Test-Path $env:ANDROID_NDK_HOME)) {
    $env:ANDROID_NDK_HOME = Join-Path $env:LOCALAPPDATA "Android\Sdk\ndk\28.2.13676358"
}
if (-not (Test-Path $env:ANDROID_NDK_HOME)) {
    throw "Android NDK not found at $env:ANDROID_NDK_HOME"
}

$cargoBin = Join-Path $env:USERPROFILE ".cargo\bin"
if (($env:PATH -split ';') -notcontains $cargoBin) { $env:PATH = "$cargoBin;$env:PATH" }

$jniLibs = Join-Path $repo "app\android\app\src\main\jniLibs"

$cargoArgs = @("ndk", "--platform", "$Platform")
foreach ($abi in $Abis) { $cargoArgs += @("-t", $abi) }
$cargoArgs += @("-o", $jniLibs, "build", "-p", "serene-api")
if (-not $Debug) { $cargoArgs += "--release" }

Write-Host "CARGO_TARGET_DIR = $env:CARGO_TARGET_DIR"
Write-Host "ANDROID_NDK_HOME = $env:ANDROID_NDK_HOME"
Write-Host "cargo $($cargoArgs -join ' ')"

$start = Get-Date
Push-Location (Join-Path $repo "core")
try {
    & cargo @cargoArgs
    if ($LASTEXITCODE -ne 0) { throw "cargo ndk failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}
$elapsed = (Get-Date) - $start
Write-Host ("Done in {0:mm\:ss}. Libraries:" -f $elapsed)
Get-ChildItem $jniLibs -Recurse -Filter *.so | ForEach-Object {
    Write-Host ("  {0}  {1:N1} MB" -f $_.FullName.Substring($repo.Length + 1), ($_.Length / 1MB))
}
