# Troubleshooting & Recovery

## 1. Remote Button Routing Issues
If pressing the Home button fails to open the CleanYourTV launcher:
1. Verify which package currently claims the HOME intent:
   ```bash
   adb shell "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME"
   ```
2. If it resolves to `android` (the system chooser) or an Amazon service, rebind it:
   ```bash
   adb shell "/data/local/tmp/gl/su -c 'cmd package set-home-activity --user 0 com.gathin.tvhome/.MainActivity'"
   ```

## 2. GhostLock Root Daemon Lost After Reboot
GhostLock is an in-memory kernel patch that resets upon a hard power cycle. To restart it:
```bash
adb shell "nohup /data/local/tmp/gl/ghostlock_root > /data/local/tmp/gl/daemon.log 2>&1 &"
sleep 2
adb shell "/data/local/tmp/gl/su -c 'id'"
```
Once restarted, root capabilities and permissive SELinux are restored immediately.

## 3. Wi-Fi Disconnection / "No Internet"
If you applied AdGuard Private DNS and the network reports "No Internet" or an app fails to connect:
1. Revert to opportunistic DNS:
   ```bash
   adb shell "settings put global private_dns_mode opportunistic"
   ```
2. If Wi-Fi is lost completely, reconnect via Fire TV Settings:
   ```bash
   adb shell "am start -n com.amazon.tv.settings.v2/.tv.network.NetworkActivity"
   ```

## 4. Reverting to Original State
If you want to bring the device back to its original state (note: this is NOT a factory reset; all user data, accounts, and sideloaded apps are kept intact):
```bash
./restore.sh <FIRE_TV_IP>
```
This re-enables `com.amazon.tv.launcher`, restores Amazon's OOBE/HomeStarter services, and points the Home intent back to Amazon's stock home screen.

## 5. Fire OS Settings Intent Routing (CTSDummySettingsHandler)
On standard Android TV, invoking `android.settings.SETTINGS` opens the main settings application. On Amazon Fire OS, Amazon binds `android.settings.SETTINGS` to `com.amazon.tv.settings.v2.compliance.CTSDummySettingsHandler` (a dummy CTS compliance stub that executes `finish()` immediately upon launch).

In our compiled CleanYourTV build (`launcher/cleanyourtv-release.apk`), `Config.systemIntent()` intercepts standard settings actions and maps them directly to Fire TV's native settings activities:
- **Device & System Settings:** `com.amazon.tv.settings.v2/.tv.device.DeviceActivity`
- **Controllers & Bluetooth Devices:** `com.amazon.tv.settings.v2/.tv.controllers_bluetooth_devices.ControllersAndBluetoothActivity`
- **Equipment Control (IR / CEC TV & Volume):** `com.amazon.tv.devicecontrolsettings/.screens.main_menu.OzOobeSettingsActivity`
- **Network / Wi-Fi:** `com.amazon.tv.settings.v2/.tv.network.NetworkActivity`
- **Display & Audio:** `com.amazon.tv.settings.v2/.tv.display_sounds.DisplayAndSoundsActivity`
- **Application Management:** `com.amazon.tv.settings.v2/.tv.applications.ApplicationsActivity`

## 6. Remote Volume Buttons / Bluetooth / Equipment Control Issues
If your Fire TV remote's **Volume Up/Down** stops controlling your TV or soundbar after debloating or switching launchers:
1. **Re-open Equipment Control directly:**
   - In the updated CleanYourTV launcher (`v1.2.1+` / rebuilt APK), click the top-right **Settings** pill and select **Equipment control** (or **Bluetooth & remotes** to re-pair accessories).
   - Or launch it over ADB:
     ```bash
     adb shell "am start -n com.amazon.tv.devicecontrolsettings/.screens.main_menu.OzOobeSettingsActivity"
     ```
2. **Re-sync TV IR / HDMI-CEC Profile:**
   - Inside Equipment Control, go to **Manage Equipment → TV → Change TV** (or **Infrared Options**) and re-test your TV brand so the remote re-learns the IR/CEC volume codes.
   - Inside **Display & Sounds**, verify **HDMI CEC Device Control** is turned on if your TV uses CEC for volume.
3. **Whole-Home Audio / Alexa Home Theater Users:**
   - If you route audio to Echo speakers, re-enable Whole-Home Audio:
     ```bash
     adb shell "/data/local/tmp/gl/su -c 'pm enable --user 0 com.amazon.whad; pm enable --user 0 com.amazon.whasettings'"
     ```
4. **Switching to an Alternative Launcher (Projectivy, Flauncher, etc.):**
   - `clean.sh` supports binding any TV launcher natively:
     ```bash
     ./clean.sh <FIRE_TV_IP> --apk /path/to/ProjectivyLauncher.apk
     # Or if already installed:
     ./clean.sh <FIRE_TV_IP> --home com.spocky.projengmenu/.ui.home.MainActivity
     ```

## 7. Fire OS 5 (`tank` / Fire TV Stick 2nd Gen) Notes
- **Root Required:** On Fire OS 5 (Android 5.1.1, API 22), `pm disable-user` fails without root (`uid=2000` denial). Use [`Anezium/ghostlock-firetv-tank`](https://github.com/Anezium/ghostlock-firetv-tank) (kernel `3.10.54`, MT8127) rather than `R0rt1z2/GhostLock`.
- **CleanYourTV Compatibility:** `launcher/cleanyourtv-release.apk` requires Android 8.0+ (API 26+) and fails on Fire OS 5 with `INSTALL_FAILED_OLDER_SDK`. Use **Leanback Launcher** (`LeanbackOnFire`) or **Aura TV** with `--apk` instead.
- **Home Replacement:** Android 5.1 does not have `cmd package set-home-activity`, and `com.amazon.tv.launcher` also hosts Fire OS 5 Settings. `clean.sh` automatically uses `profiles/tank_fireos5.txt` and disables only `com.amazon.tv.launcher/.ui.HomeActivity_vNext` and `com.amazon.firehomestarter`.

