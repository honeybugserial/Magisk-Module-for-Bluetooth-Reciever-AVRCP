# collect_bt_logs.ps1
# Collects everything needed to troubleshoot the bt_a2dp_sink Magisk module.
#
# Run it from PowerShell in the folder that has adb (or with adb on PATH):
#   powershell -ExecutionPolicy Bypass -File .\collect_bt_logs.ps1
#
# What it does:
#   1. Checks the tablet is connected and has root for adb shell
#   2. (Optional) Reboots the tablet and saves the boot log
#   3. Saves module, overlay and Bluetooth info
#   4. Waits while you connect the phone and play music, then saves the
#      Bluetooth log, Bluetooth state and media session (track info / art)
#   5. Zips everything into one file you can send

$ErrorActionPreference = 'Continue'

# ------------------------------------------------------------ find adb
$adb = $null
$places = @((Join-Path (Get-Location) 'adb.exe'))
if ($PSScriptRoot) { $places = @((Join-Path $PSScriptRoot 'adb.exe')) + $places }
foreach ($p in $places) {
    if (Test-Path $p) { $adb = $p; break }
}
if (-not $adb) {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { $adb = $cmd.Source }
}
if (-not $adb) {
    Write-Host "Can't find adb.exe. Put this script in the folder with adb.exe, or add adb to PATH." -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}

# ------------------------------------------------------------ output folder
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$outDir = Join-Path (Get-Location) "bt_logs_$stamp"
New-Item -ItemType Directory -Path $outDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Step($text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Cyan }
function Info($text) { Write-Host "    $text" }

# Runs adb with the given arguments and returns the output as text.
function Adb-Text {
    param([string[]]$AdbArgs)
    $lines = & $adb @AdbArgs 2>&1 | ForEach-Object { "$_" }
    return ($lines -join "`r`n")
}

# Runs a command on the tablet (optionally as root) and appends it to a file.
function Save-Shell {
    param([string]$File, [string]$Title, [string]$Command, [switch]$Root)
    if ($Root) { $full = "su -c '$Command'" } else { $full = $Command }
    $out = Adb-Text @('shell', $full)
    $text = "===== $Title`r`n`$ $full`r`n$out`r`n`r`n"
    [System.IO.File]::AppendAllText((Join-Path $outDir $File), $text, $utf8)
}

# Saves the output of an adb command straight to its own file (fast, no
# PowerShell processing). Gives up after $TimeoutSec so it can't hang.
function Save-Adb {
    param([string]$File, [string[]]$AdbArgs, [int]$TimeoutSec = 60)
    $path = Join-Path $outDir $File
    $err = "$path.err"
    $quoted = $AdbArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }
    $p = Start-Process -FilePath $adb -ArgumentList $quoted -NoNewWindow -PassThru `
        -RedirectStandardOutput $path -RedirectStandardError $err
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        try { $p.Kill() } catch {}
        Info "  ($File took over $TimeoutSec s - stopped, kept what was saved)"
    }
    if ((Test-Path $err) -and ((Get-Item $err).Length -eq 0)) { Remove-Item $err -ErrorAction SilentlyContinue }
}

function Wait-Boot {
    Info "Waiting for the tablet to reconnect..."
    & $adb wait-for-device | Out-Null
    $n = 0
    while ($n -lt 180) {
        $b = (Adb-Text @('shell', 'getprop sys.boot_completed')).Trim()
        if ($b -eq '1') { break }
        Start-Sleep -Seconds 2
        $n += 2
    }
    if ($n -ge 180) { Info "Boot took longer than 3 minutes, continuing anyway." }
    else { Info "Boot finished. Waiting 60s for the module's boot scripts..." }
    Start-Sleep -Seconds 60
}

Write-Host "collect_bt_logs.ps1 - version 3.1 (Dec 15)" -ForegroundColor Green

# ------------------------------------------------------------ 1. connection
Step "Checking the tablet connection"
$devs = Adb-Text @('devices')
$found = ($devs -split "`r?`n") | Where-Object { $_ -match "`tdevice$" }
if (-not $found) {
    Write-Host $devs
    Write-Host "No tablet found. Plug it in, allow USB debugging on the tablet, and run this again." -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}
Info "Connected: $(($found | Select-Object -First 1) -replace "`t.*", '')"

Step "Checking root"
Info "If Magisk asks on the tablet to allow Shell root access, tap Grant."
$id = Adb-Text @('shell', "su -c 'id'")
while ($id -notmatch 'uid=0') {
    Write-Host "    No root yet ($id)" -ForegroundColor Yellow
    $r = Read-Host "    Grant root to Shell in Magisk, then press Enter to retry (or type S to skip root-only info)"
    if ($r -match '^[sS]') { break }
    $id = Adb-Text @('shell', "su -c 'id'")
}
$hasRoot = $id -match 'uid=0'
if ($hasRoot) { Info "Root OK" }

# ------------------------------------------------------------ 2. reboot + boot log
Step "Boot log"
Info "A boot log shows what the module and Bluetooth did at startup. This reboots the tablet."
$ans = Read-Host "    Reboot now and capture it? [y/N]"
if ($ans -match '^[yY]') {
    & $adb reboot | Out-Null
    Start-Sleep -Seconds 5
    Wait-Boot
    Info "Saving boot log..."
    Save-Adb 'boot_logcat.txt' @('logcat', '-b', 'all', '-d')
    if ($hasRoot) {
        $id = Adb-Text @('shell', "su -c 'id'")
        $hasRoot = $id -match 'uid=0'
    }
} else {
    Info "Skipped."
}

# ------------------------------------------------------------ 3. state
Step "Saving device, module and overlay info"
$f = 'info.txt'
Save-Shell $f 'Android version' 'getprop ro.build.version.release; getprop ro.build.version.sdk; getprop ro.build.fingerprint; getprop ro.product.model'
Save-Shell $f 'Bluetooth props' "getprop | grep -iE 'bluetooth|bt\.'"
Save-Shell $f 'Bluetooth app package' "pm list packages | grep -i bluetooth"
Save-Shell $f 'Overlays for com.android.bluetooth' 'cmd overlay list com.android.bluetooth'
Save-Shell $f 'Overlays for com.google.android.bluetooth' 'cmd overlay list com.google.android.bluetooth'
foreach ($r in @('profile_supported_a2dp_sink', 'profile_supported_avrcp_controller', 'profile_supported_a2dp', 'profile_supported_avrcp_target', 'a2dp_sink_automatically_request_audio_focus', 'avrcp_controller_enable_cover_art')) {
    Save-Shell $f "Setting: $r" "cmd overlay lookup com.android.bluetooth com.android.bluetooth:bool/$r"
}
if ($hasRoot) {
    Save-Shell $f 'Magisk version' 'magisk -v; magisk -V' -Root
    Save-Shell $f 'Module folder' 'ls -lR /data/adb/modules/bt_a2dp_sink/' -Root
    Save-Shell $f 'module.prop' 'cat /data/adb/modules/bt_a2dp_sink/module.prop' -Root
    Save-Shell $f 'Saved mode' 'cat /data/adb/modules/bt_a2dp_sink/mode' -Root
    Save-Shell $f 'Module disabled/removed flags' 'ls -la /data/adb/modules/bt_a2dp_sink/disable /data/adb/modules/bt_a2dp_sink/remove' -Root
    Save-Shell $f 'AVRCP / MAP version props' "getprop | grep -iE 'avrcp|map'" -Root
    Save-Adb 'module_log.txt' @('shell', "su -c 'cat /data/adb/bt_a2dp_sink.log'")
}
Save-Adb 'getprop_all.txt' @('shell', 'getprop')
Save-Adb 'bt_dump_before.txt' @('shell', 'dumpsys bluetooth_manager')
Info "Saved."

$sink = Adb-Text @('shell', "dumpsys bluetooth_manager | grep -iE 'A2DP (Source|Sink) State'")
Info "Right now:"
foreach ($l in ($sink -split "`r?`n")) { if ($l.Trim()) { Info "  $($l.Trim())" } }

# ------------------------------------------------------------ 4. connect + play
Step "Connection test"
& $adb logcat -b all -c | Out-Null
Write-Host ""
Write-Host "    Now:" -ForegroundColor Yellow
Write-Host "      1. Connect the phone to the tablet (re-pair from the phone if you're testing a change)"
Write-Host "      2. Play music on the phone and make sure it comes out of the tablet"
Write-Host "      3. Skip to the next track"
Write-Host "      4. Check the album art in the tablet's notification shade and in your media app"
Write-Host "      5. Leave the music PLAYING"
Write-Host ""
Read-Host "    Press Enter here while the music is still playing"

Info "Saving logs and state..."
Save-Adb 'connect_logcat.txt' @('logcat', '-b', 'all', '-d')
Save-Adb 'bt_dump_playing.txt' @('shell', 'dumpsys bluetooth_manager')
Save-Adb 'media_session.txt' @('shell', 'dumpsys media_session')
if ($hasRoot) {
    Save-Adb 'module_log.txt' @('shell', "su -c 'cat /data/adb/bt_a2dp_sink.log'")
}

$notes = Read-Host "    Optional: type what you saw (audio? album art in notification? in your app?) and press Enter"
if ($notes) { [System.IO.File]::WriteAllText((Join-Path $outDir 'notes.txt'), $notes, $utf8) }

# ------------------------------------------------------------ 5. zip
Step "Packing it up"
$zip = "$outDir.zip"
Compress-Archive -Path (Join-Path $outDir '*') -DestinationPath $zip -Force
Write-Host ""
Write-Host "Done! Send this file:" -ForegroundColor Green
Write-Host "  $zip" -ForegroundColor Green
Write-Host ""
Read-Host "Press Enter to exit"
