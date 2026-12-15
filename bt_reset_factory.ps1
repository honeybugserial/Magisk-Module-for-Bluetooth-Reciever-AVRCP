# bt_reset_stock.ps1
# Puts the tablet's Bluetooth back to how the ROM ships it:
#   - turns off every Bluetooth app setting (overlay) the bt_a2dp_sink module made
#   - removes the bt_a2dp_sink Magisk module
#   - optionally resets the AVRCP / MAP versions in Developer options to default
#   - reboots, then checks that everything is back to normal
#
# It does NOT touch the MediaTek Bluetooth workaround in Treble settings
# (Bluetooth needs that), Magisk itself, or anything else.
#
#   powershell -ExecutionPolicy Bypass -File .\bt_reset_stock.ps1
#
# Needs adb, and root allowed for Shell in Magisk.

$ErrorActionPreference = 'Continue'
$MOD = '/data/adb/modules/bt_a2dp_sink'

# ------------------------------------------------------------ find adb
$adb = $null
$places = @((Join-Path (Get-Location) 'adb.exe'))
if ($PSScriptRoot) { $places = @((Join-Path $PSScriptRoot 'adb.exe')) + $places }
foreach ($p in $places) { if (Test-Path $p) { $adb = $p; break } }
if (-not $adb) {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { $adb = $cmd.Source }
}
if (-not $adb) {
    Write-Host "Can't find adb.exe. Put this script next to adb.exe, or add adb to PATH." -ForegroundColor Red
    Read-Host "Press Enter to exit"; exit 1
}

function Sh([string]$c) { ((& $adb shell $c 2>&1) | ForEach-Object { "$_" }) -join "`n" }
function Root([string]$c) { Sh "su -c '$c'" }
function Step($t) { Write-Host ""; Write-Host "==> $t" -ForegroundColor Cyan }
function Info($t) { Write-Host "    $t" }
function Done([int]$code) { Write-Host ""; Read-Host "Press Enter to exit"; exit $code }

# ------------------------------------------------------------ 1. checks
Step "Checking the tablet"
$devs = ((& $adb devices) -split "`r?`n") | Where-Object { $_ -match "`tdevice$" }
if (-not $devs) { Write-Host "    No tablet found. Plug it in and allow USB debugging." -ForegroundColor Red; Done 1 }
Info "Connected"

Info "If Magisk asks on the tablet to allow Shell root access, tap Grant."
if ((Root 'id') -notmatch 'uid=0') {
    Write-Host "    No root for adb shell. In Magisk > Superuser, allow Shell, then run this again." -ForegroundColor Red
    Done 1
}
Info "Root OK"

# Bluetooth app package (com.android.bluetooth on LineageOS)
$pkgs = Sh 'pm list packages'
$BT = 'com.android.bluetooth'
if ($pkgs -match 'package:com\.google\.android\.bluetooth') { $BT = 'com.google.android.bluetooth' }
Info "Bluetooth app: $BT"

$modThere = (Root "ls $MOD/module.prop") -notmatch 'No such'
Info ("Module installed: " + $(if ($modThere) { 'yes' } else { 'no' }))

Write-Host ""
Write-Host "    This will remove the bt_a2dp_sink module and turn off its Bluetooth" -ForegroundColor Yellow
Write-Host "    settings, then reboot the tablet." -ForegroundColor Yellow
$go = Read-Host "    Continue? [y/N]"
if ($go -notmatch '^[yY]') { Info "Cancelled, nothing changed."; Done 0 }

$resetDev = Read-Host "    Also reset AVRCP and MAP versions in Developer options to default? [y/N]"

# ------------------------------------------------------------ 2. undo
Step "Turning off the module's Bluetooth settings"
$ids = @()
foreach ($t in @('com.android.bluetooth', 'com.google.android.bluetooth')) {
    $list = Sh "cmd overlay list --user 0 $t"
    foreach ($m in [regex]::Matches($list, '(\S+:BtA2dpSink\w+)')) { $ids += $m.Groups[1].Value }
}
$ids = $ids | Select-Object -Unique
if (-not $ids) { Info "None found" }
foreach ($id in $ids) {
    Root "cmd overlay disable --user 0 $id" | Out-Null
    Info "Off: $id"
}

Step "Removing the module"
if ($modThere) {
    Root "touch $MOD/remove" | Out-Null
    if ((Root "ls $MOD/remove") -match 'No such') {
        Write-Host "    ! Couldn't mark the module for removal. Remove it in Magisk > Modules instead." -ForegroundColor Red
    } else {
        Info "Marked for removal (Magisk deletes it during the reboot)"
    }
} else {
    Info "Not installed, skipping"
}

if ($resetDev -match '^[yY]') {
    Step "Resetting AVRCP / MAP versions"
    foreach ($p in @('persist.bluetooth.avrcpversion', 'persist.bluetooth.mapversion')) {
        $v = (Sh "getprop $p").Trim()
        if ($v) {
            Root "resetprop -p -d $p" | Out-Null
            Info "$p was '$v', reset to default"
        } else {
            Info "$p already default"
        }
    }
}

# ------------------------------------------------------------ 3. reboot
Step "Rebooting"
& $adb reboot | Out-Null
Start-Sleep -Seconds 5
Info "Waiting for the tablet to come back..."
& $adb wait-for-device | Out-Null
$n = 0
while ($n -lt 180) {
    if ((Sh 'getprop sys.boot_completed').Trim() -eq '1') { break }
    Start-Sleep -Seconds 2; $n += 2
}
Info "Booted. Waiting 40s for Bluetooth and Magisk's cleanup to finish..."
Start-Sleep -Seconds 40

if ((Root 'id') -notmatch 'uid=0') {
    Write-Host "    ! Root isn't answering yet. Unlock the tablet, grant Shell in Magisk if asked, then press Enter." -ForegroundColor Yellow
    Read-Host "    Press Enter to continue"
}

# ------------------------------------------------------------ 4. verify
Step "Checking everything is back to normal"
$bad = 0
function Check([string]$what, [bool]$ok, [string]$detail) {
    if ($ok) { Write-Host "    OK    $what  $detail" -ForegroundColor Green }
    else     { Write-Host "    FIX   $what  $detail" -ForegroundColor Red; $script:bad++ }
}

# Module gone
$gone = (Root "ls $MOD") -match 'No such'
Check 'Module removed' $gone ''

# No module overlays enabled
$enabled = @()
foreach ($t in @('com.android.bluetooth', 'com.google.android.bluetooth')) {
    $list = Sh "cmd overlay list --user 0 $t"
    foreach ($line in ($list -split "`n")) {
        if ($line -match '\[x\].*:BtA2dpSink') { $enabled += $line.Trim() }
    }
}
Check 'No module settings active' ($enabled.Count -eq 0) ($enabled -join ', ')

# Bluetooth app settings at normal values
$expect = [ordered]@{
    'profile_supported_a2dp'             = 'true'
    'profile_supported_avrcp_target'     = 'true'
    'profile_supported_a2dp_sink'        = 'false'
    'profile_supported_avrcp_controller' = 'false'
}
foreach ($r in $expect.Keys) {
    $v = (Sh "cmd overlay lookup --user 0 $BT com.android.bluetooth:bool/$r").Trim()
    if ($v -notmatch '^(true|false)$') { Info "--    $r  (not in this build)"; continue }
    Check $r ($v -eq $expect[$r]) "= $v"
}

# Cover art: report only. Some ROMs (this LineageOS GSI) have it on by default.
$ca = (Sh "cmd overlay lookup --user 0 $BT com.android.bluetooth:bool/avrcp_controller_enable_cover_art").Trim()
if ($ca -match '^(true|false)$') { Info "--    avrcp_controller_enable_cover_art = $ca (ROM default, not changed by the module now)" }

# Profile props: not forced into sink mode
$props = [ordered]@{
    'bluetooth.profile.a2dp.sink.enabled'        = 'true'
    'bluetooth.profile.avrcp.controller.enabled' = 'true'
    'bluetooth.profile.a2dp.source.enabled'      = 'false'
    'bluetooth.profile.avrcp.target.enabled'     = 'false'
}
foreach ($p in $props.Keys) {
    $v = (Sh "getprop $p").Trim()
    $shown = if ($v) { "= $v" } else { '(not set, build default)' }
    Check $p ($v -ne $props[$p]) $shown
}

# Running Bluetooth services
$bt = (Sh 'settings get global bluetooth_on').Trim()
if ($bt -ne '1') {
    Info "--    Bluetooth is off, so running services can't be checked. Turn it on and run the"
    Info "      script's last check by hand: adb shell `"dumpsys bluetooth_manager | grep Profile:`""
} else {
    $dump = Sh 'dumpsys bluetooth_manager'
    $src  = $dump -match 'Profile:\s*A2dpService\s*(\r?\n|$)'
    $sink = $dump -match 'Profile:\s*A2dpSinkService'
    Check 'A2DP source running (normal)' $src ''
    Check 'A2DP sink not running' (-not $sink) ''
}

# Developer option versions (report only)
$av = (Sh 'getprop persist.bluetooth.avrcpversion').Trim()
$mv = (Sh 'getprop persist.bluetooth.mapversion').Trim()
Info ("--    AVRCP version: " + $(if ($av) { $av } else { 'default' }) + ",  MAP version: " + $(if ($mv) { $mv } else { 'default' }))

# MediaTek state prop (report only; the module never saved it)
$st = (Root 'getprop persist.vendor.bluetooth.state').Trim()
Info ("--    persist.vendor.bluetooth.state: " + $(if ($st) { "'$st'" } else { 'not present' }))

# ------------------------------------------------------------ 5. result
Write-Host ""
if ($bad -eq 0) {
    Write-Host "All back to normal." -ForegroundColor Green
} else {
    Write-Host "$bad item(s) still not normal (marked FIX). Send me this window's text." -ForegroundColor Red
}
Write-Host ""
Write-Host "Pairings aren't changed by this script. If the phone acts up, forget the"
Write-Host "pairing on BOTH devices, turn Bluetooth off and on on both, and pair again."
Write-Host "The module's old log is kept at /data/adb/bt_a2dp_sink.log."
Done $bad
