# Used on GitHub: installs the new setup file quietly, opens Serene, checks that its
# core and player started, takes a picture, sends it a link, and uninstalls it.
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force pictures | Out-Null

function Save-Picture($name) {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $bmp.Save("$PWD\pictures\$name.png")
}

$setup = "dist\SereneMusic-$Version-windows-setup.exe"
$p = Start-Process $setup '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait -PassThru
if ($p.ExitCode) { throw "Setup ended with $($p.ExitCode)" }
$exe = "$env:LOCALAPPDATA\Programs\Serene Music\SereneMusic.exe"
if (-not (Test-Path $exe)) { throw 'Serene was not installed' }
$link = (Get-ItemProperty 'HKCU:\Software\Classes\serene\shell\open\command').'(default)'
if ($link -notlike '*SereneMusic.exe*%1*') { throw "serene:// is not registered: $link" }

$app = Start-Process $exe -PassThru
$log = $null
foreach ($i in 1..45) {
  Start-Sleep 1
  if ($app.HasExited) { Save-Picture 'closed'; throw "Serene closed by itself ($($app.ExitCode))" }
  $log = Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter app-log.txt -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($log -and (Select-String -Path $log.FullName -Pattern 'step=deferred_done' -Quiet)) { break }
}
Save-Picture 'open'
if ($log) { Copy-Item $log.FullName pictures\app-log.txt }
if (-not $log -or -not (Select-String -Path $log.FullName -Pattern 'step=player_ready' -Quiet)) { throw 'The core or the player did not start' }

# How fast it draws here, with no graphics card.
if ($log) { Select-String -Path $log.FullName -Pattern '\[slow\]|\[app\] screen' | ForEach-Object { Write-Host $_.Line } }

# What the log says about memory, while Serene stays open a little longer.
Start-Sleep 25
if ($log) {
  $lines = Select-String -Path $log.FullName -Pattern '\[pc\]|\[pc-memory\]'
  $lines | ForEach-Object { Write-Host $_.Line }
  if (-not ($lines | Where-Object { $_.Line -like '*held by Serene*' })) { throw 'The log has no Windows memory figures' }
}

# A second start must hand over to the first one, not open another window.
Start-Process $exe 'serene://test' -Wait
$n = @(Get-Process SereneMusic).Count
if ($n -ne 1) { throw "$n Serenes are running" }

# Closing the window quits.
$app.CloseMainWindow() | Out-Null
if (-not $app.WaitForExit(10000)) { throw 'Closing the window did not quit Serene' }
if (-not (Select-String -Path $log.FullName -Pattern 'closed by you' -Quiet)) { throw 'The log does not say Serene was closed' }

$un = Get-ChildItem "$env:LOCALAPPDATA\Programs\Serene Music\unins*.exe" | Select-Object -First 1
Start-Process $un.FullName '/VERYSILENT /SUPPRESSMSGBOXES' -Wait
Start-Sleep 3
if (Test-Path $exe) { throw 'Uninstalling left Serene behind' }
Write-Host 'Installed, opened, handed over a link, quit and uninstalled.'
