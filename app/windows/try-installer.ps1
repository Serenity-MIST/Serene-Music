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

# Closes Serene; when it stays open, says where it got to.
function Close-Serene($process, $what) {
  $asked = $process.CloseMainWindow()
  if ($process.WaitForExit(10000)) { return }
  $process.Refresh()
  Write-Host "Asked to close: $asked. Answers: $($process.Responding). Threads: $($process.Threads.Count)."
  Save-Picture 'did-not-close'
  foreach ($f in 'app-log.txt', 'phone-log.txt', 'core-log.txt') {
    $path = Join-Path $log.DirectoryName $f
    if (Test-Path $path) { Write-Host "--- $f"; Get-Content $path -Tail 25 | ForEach-Object { Write-Host $_ } }
  }
  throw $what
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
if (Select-String -Path $log.FullName -Pattern 'web certificates could not be added' -Quiet) { throw 'The web certificates did not load' }
if ($log) { Select-String -Path $log.FullName -Pattern '\[slow\]|\[app\] screen' | ForEach-Object { Write-Host $_.Line } }

# What the log says about memory, while Serene stays open a little longer.
Start-Sleep 25
if ($log) {
  $lines = Select-String -Path $log.FullName -Pattern '\[pc\]|\[pc-memory\]'
  $lines | ForEach-Object { Write-Host $_.Line }
  if (-not ($lines | Where-Object { $_.Line -like '*held by Serene*' })) { throw 'The log has no Windows memory figures' }
}

# The core and Windows' own side each write a log too, beside the app's.
foreach ($part in @(@('core-log.txt', ' INFO serene_'), @('phone-log.txt', '\[windows\] process'))) {
  $f = Join-Path $log.DirectoryName $part[0]
  if (-not (Test-Path $f) -or -not (Select-String -Path $f -Pattern $part[1] -Quiet)) { throw "$($part[0]) is missing or says nothing" }
  Copy-Item $f pictures
}
Select-String -Path $log.FullName -Pattern '\[app\] PC|\[sound\]|\[settings\]|\[core-call\]' | ForEach-Object { Write-Host $_.Line }

# A second start must hand over to the first one, not open another window.
Start-Process $exe 'serene://test' -Wait
$n = @(Get-Process SereneMusic).Count
if ($n -ne 1) { throw "$n Serenes are running" }

# "Restart to update": the setup waits for Serene to close, shows nothing and opens it again.
$up = Start-Process $setup '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /UPDATE=1' -PassThru
Start-Sleep 2
if ($app.HasExited) { throw 'The update closed Serene instead of waiting for it' }
Close-Serene $app 'Serene did not close for the update'
if (-not $up.WaitForExit(90000)) { throw 'The update did not finish' }
$again = $null
foreach ($i in 1..30) { Start-Sleep 1; $again = Get-Process SereneMusic -ErrorAction SilentlyContinue | Select-Object -First 1; if ($again) { break } }
if (-not $again) { throw 'Serene did not open again after the update' }
Start-Sleep 15
Save-Picture 'updated'
$app = $again

# Updated on closing: Serene stays closed.
$up = Start-Process $setup '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /UPDATE=2' -PassThru
Close-Serene $app 'Serene did not close the second time'
if (-not $up.WaitForExit(90000)) { throw 'The second update did not finish' }
Start-Sleep 5
if (Get-Process SereneMusic -ErrorAction SilentlyContinue) { throw 'Serene opened by itself after an update on closing' }

# The Start menu's "Send Serene log" opens its own window, beside a running Serene.
$app = Start-Process $exe -PassThru
Start-Sleep 15
$lnk = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Send Serene log.lnk"
if (-not (Test-Path $lnk)) { throw 'The Start menu has no "Send Serene log"' }
$sender = Start-Process $exe '--send-log' -PassThru
Start-Sleep 8
Save-Picture 'send-log'
if ($sender.HasExited -or $app.HasExited) { throw 'Send Serene log did not stay open beside Serene' }
Stop-Process -Id $sender.Id

# Closing the window quits.
Close-Serene $app 'Closing the window did not quit Serene'
if (-not (Select-String -Path $log.FullName -Pattern 'closed by you' -Quiet)) { throw 'The log does not say Serene was closed' }

# Opened with the PC: no window until Serene is opened from the Start menu. With no
# tray chosen it must show itself, never run where nobody can find it.
Add-Type -Namespace Win -Name Look -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, string t); [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);'
function Test-Shown { $h = [Win.Look]::FindWindowW('FLUTTER_RUNNER_WIN32_WINDOW', 'Serene Music'); ($h -ne [IntPtr]::Zero) -and [Win.Look]::IsWindowVisible($h) }
$app = Start-Process $exe '--hidden' -PassThru
Start-Sleep 20
if ($app.HasExited) { throw 'Serene closed when opened with the PC' }
Save-Picture 'opened-with-pc'
if (-not (Test-Shown)) { throw 'Serene stayed out of sight with no tray to find it in' }
Close-Serene $app 'Serene opened with the PC did not close'

$un = Get-ChildItem "$env:LOCALAPPDATA\Programs\Serene Music\unins*.exe" | Select-Object -First 1
Start-Process $un.FullName '/VERYSILENT /SUPPRESSMSGBOXES' -Wait
Start-Sleep 3
if (Test-Path $exe) { throw 'Uninstalling left Serene behind' }
Write-Host 'Installed, opened, handed over a link, updated, quit and uninstalled.'
