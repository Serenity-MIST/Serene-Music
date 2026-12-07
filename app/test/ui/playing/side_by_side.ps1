# Puts each mockup reference (left) beside our render (right):
#   app/build/screens/playing/sbs_<name>.png
# Run from anywhere:  powershell -File test/ui/playing/side_by_side.ps1
$ErrorActionPreference = 'Stop'
$app = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$repo = (Resolve-Path (Join-Path $app '..')).Path
$ref = Join-Path $app 'build\playing-ref'
$out = Join-Path $app 'build\screens\playing'
$ff = 'C:\ffmpeg\ffmpeg.exe'
$font = 'C\:/Windows/Fonts/arial.ttf'

# mini_player reference comes from the concept video at 9.5 s.
$mini = Join-Path $ref 'video_9.5.png'
if (-not (Test-Path $mini)) {
  New-Item -ItemType Directory -Force $ref | Out-Null
  $video = Join-Path $repo 'design\handoff\serene-design\videos\serene-concept.mp4'
  & $ff -y -loglevel error -ss 9.5 -i $video -frames:v 1 $mini
}

$map = [ordered]@{
  now_playing = 'video_5.0.png'
  lyrics      = 'video_24.0.png'
  calm        = 'video_1.5.png'
  mini_player = 'video_9.5.png'
  car         = 'board_car.png'
  sleep       = 'board_sleep.png'
  alarm       = 'board_alarm.png'
  source      = 'board_source.png'
  queue       = 'board_queue.png'
  menu        = $null
}

foreach ($name in $map.Keys) {
  $ours = Join-Path $out "$name.png"
  if (-not (Test-Path $ours)) { Write-Host "skip $name (no render)"; continue }
  $refFile = $null
  if ($map[$name]) { $refFile = Join-Path $ref $map[$name] }
  if (-not $refFile -or -not (Test-Path $refFile)) { Write-Host "skip $name (no reference image)"; continue }
  $dest = Join-Path $out "sbs_$name.png"
  $filter = "[0:v]scale=540:-1,drawtext=fontfile='${font}':text='mockup $name':x=12:y=12:fontsize=26:fontcolor=white:box=1:boxcolor=black@0.6[a];" +
            "[1:v]scale=540:-1,drawtext=fontfile='${font}':text='ours $name':x=12:y=12:fontsize=26:fontcolor=white:box=1:boxcolor=black@0.6[b];" +
            "[a][b]hstack=inputs=2"
  & $ff -y -loglevel error -i $refFile -i $ours -filter_complex $filter -frames:v 1 $dest
  if ($LASTEXITCODE -eq 0) { Write-Host "wrote $dest" } else { Write-Host "FAILED $name" }
}
