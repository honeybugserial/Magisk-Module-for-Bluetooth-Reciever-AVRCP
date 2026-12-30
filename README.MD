# Android -- Bluetooth audio receiver Magisk module

** edit: I apparently have 2 repos going https://github.com/honeybugserial/android-tablet-headunit-a2dp-sink **

The `bt_a2dp_sink_v2.6.zip` Magisk module turns the tablet into a Bluetooth receiver: the phone streams music to it, and media apps on the tablet get the track info, controls and album art.

## Files

| File | What it is |
|---|---|
| `bt_a2dp_sink_v2.6.zip` | The Magisk module |
| `collect_bt_logs.ps1` | Saves Bluetooth info and logs into one zip, for troubleshooting |
| `bt_reset_factory.ps1` | Removes the module, resets Bluetooth to stock and checks it |

## Install

1. Magisk → Modules → **Install from storage** → `bt_a2dp_sink_v2.6.zip` → reboot. A new install starts in sink mode.
2. Phone: Developer options → **Bluetooth AVRCP version → 1.6** (needed for album art).
3. Forget the pairing on **both** devices, then pair again **from the phone**.
4. Play something on the phone. It should come out of the tablet.

To update, install the new zip over the old one. Don't remove the old one first, because removing it undoes the Bluetooth settings.

## Bluetooth versions (Developer options)

To show Developer options: **Settings → About phone/tablet**, tap **Build number** 7 times. It then appears under **Settings → System → Developer options**.

Set these on **both** the phone and the tablet:

- **Bluetooth AVRCP version:** **1.6** (album art needs it)
- **Bluetooth MAP version:** **1.4**

After changing a version, turn Bluetooth off and on, then forget the pairing on both devices and pair again.

** Note: MAP does not need to be changed, if your android version does not have the MAP option it may be skipped. 

## Switching modes

Magisk → Modules → **Action** on the module. It applies right away, and the module's name shows the current mode.

| Mode | What the tablet does |
|---|---|
| **SINK** | Receives audio from the phone. Can't play to Bluetooth headphones or speakers. |
| **NORMAL** | Regular Bluetooth: plays to headphones and speakers. Can't receive audio. |

In NORMAL mode, the phone connecting and dropping right away is expected, since the tablet has no audio to receive.

## Album art

The tablet downloads the art from the phone, but Android gives it to apps as a **link**, not an image. Apps that don't read the link show track info but no art, even though the art is there. That has to be fixed in the app.

Some apps look covers up online by song name instead. To test whether art is really coming over Bluetooth, turn off Wi-Fi first.

## Checking it

```
adb shell "dumpsys bluetooth_manager | grep -iE 'Profile:|A2DP (Source|Sink) State'"
adb shell su -c cat /data/adb/bt_a2dp_sink.log
```

Sink mode shows `A2DP Sink State: Enabled` and `Profile: A2dpSinkService`. The module log records every boot and mode switch.

To check the album art is arriving, run this while music plays:
```
adb shell dumpsys bluetooth_manager > btdump.txt
```
Look for `AvrcpBipClient ... state=Connected` and `album_art=content://...` in the file.

## Scripts

Both need adb, and root allowed for **Shell** in Magisk → Superuser.

```
powershell -ExecutionPolicy Bypass -File .\collect_bt_logs.ps1
powershell -ExecutionPolicy Bypass -File .\bt_reset_factory.ps1
```

**collect_bt_logs.ps1** saves the module log, Bluetooth settings and state, the connection log and the media session (what apps receive) into `bt_logs_<date>_<time>.zip`.
- The first line should say **version 3.1**. If not, an old copy is running.
- Say no to the reboot unless you need a boot log.
- When it says to, connect, play music and skip a track, then press Enter **while the music is still playing**.

**bt_reset_factory.ps1** turns off the module's Bluetooth settings, removes the module, optionally resets the AVRCP/MAP versions, reboots, and marks each check **OK** or **FIX**. It doesn't touch the MediaTek workaround, Magisk or pairings.

If adb drops out (USB debugging), run `adb kill-server`, then `adb devices`.

## Troubleshooting

**Pairing fails, or says to put the tablet in pairing mode:**
1. Forget the pairing on **both** devices (on the tablet, also check "Previously connected devices").
2. Turn Bluetooth off and on on both.
3. Open **Settings → Connected devices → Pair new device** on the tablet, leave it open, and pair from the phone.

Do this after any change to the module, mode or AVRCP version, because the phone remembers what the tablet supported when they paired.

**Connects, then drops right away in SINK mode:** run `collect_bt_logs.ps1` and check the log.

**No audio right after installing or updating:** the module restarts Bluetooth once to apply its settings. Reconnect the phone.

**Bluetooth won't turn on:** disable the module and reboot:
```
adb shell su -c "touch /data/adb/modules/bt_a2dp_sink/disable"
adb reboot
```
If root isn't working, this removes all Magisk modules:
```
adb wait-for-device shell magisk --remove-modules
```

[![Hits](https://hits.sh/github.com/honeybugserial/Magisk-Module-for-Bluetooth-Reciever-AVRCP.svg)](https://hits.sh/github.com/honeybugserial/Magisk-Module-for-Bluetooth-Reciever-AVRCP/)

