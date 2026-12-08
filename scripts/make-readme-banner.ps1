# Builds the README banner (docs/readme/banner.webp, banner.gif, banner.png) from the
# app's real launch bloom. Needs the Flutter toolchain in tools\ and ffmpeg.
#   powershell -File scripts\make-readme-banner.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$ffmpeg = if ($env:FFMPEG) { $env:FFMPEG } else { 'C:\ffmpeg\ffmpeg.exe' }
$env:JAVA_HOME = Join-Path $root 'tools\jdk17'
$frames = Join-Path $root 'app\build\readme-banner\frames'
$out = Join-Path $root 'docs\readme'
New-Item -ItemType Directory -Force $out | Out-Null

$env:SERENE_README_RENDER = '1'
$env:SERENE_BANNER_FRAMES = $frames
Push-Location (Join-Path $root 'app')
try { & (Join-Path $root 'tools\flutter\bin\flutter.bat') test test/readme/banner_frames_test.dart; if ($LASTEXITCODE) { throw 'banner render failed' } }
finally { Pop-Location; Remove-Item Env:SERENE_README_RENDER, Env:SERENE_BANNER_FRAMES -ErrorAction SilentlyContinue }

$in = Join-Path $frames 'frame-%04d.png'
Copy-Item (Join-Path $frames 'still.png') (Join-Path $out 'banner.png') -Force

# Animated WebP, full size, 30 fps, looping.
& $ffmpeg -y -v error -framerate 30 -i $in -c:v libwebp_anim -quality 90 -compression_level 6 -loop 0 -an (Join-Path $out 'banner.webp')
if ($LASTEXITCODE) { throw 'webp failed' }

# GIF, 20 fps, 960 px wide, one shared palette.
$pal = Join-Path $frames 'palette.png'
$vf = 'fps=20,scale=960:-1:flags=lanczos'
& $ffmpeg -y -v error -framerate 30 -i $in -vf "$vf,palettegen=stats_mode=full" $pal
& $ffmpeg -y -v error -framerate 30 -i $in -i $pal -lavfi "$vf [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=5" -loop 0 (Join-Path $out 'banner.gif')
if ($LASTEXITCODE) { throw 'gif failed' }
Get-ChildItem $out -Filter 'banner.*' | Select-Object Name, Length
