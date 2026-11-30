# Project: ESP32 Temperature Alarm

IoT water temperature monitor. A waterproof DS18B20 probe sits in water and an ESP32 reads it.
When the water is HOT or COLD, a Bluetooth speaker plays a prerecorded voice
("It's hot!" / "It's cold!"). A Flutter mobile app connects to the ESP32 over WiFi, shows the
live temperature, acts as the **buzzer** (looping alarm sound + vibration), and saves every
HOT/COLD event with a timestamp in a database.

Temperature only. There is NO humidity anywhere in this project.
There is NO hardware buzzer. The PHONE is the buzzer.

---

## ⚠️ TASKS FOR CLAUDE (do these first)
The hardware has been finalized (see "Hardware" below). The code in this workspace may be from an
older version that used a DHT22 sensor, humidity, or a hardware buzzer on GPIO 25. Check every file and update it so the
hardware and the app connect and work together:

1. **Firmware (`esp32_temp_alarm.ino`)**
   - Must use the **DS18B20** via the `OneWire` + `DallasTemperature` libraries on **GPIO 4**.
     Remove any DHT / `DHT.h` / humidity code.
   - DS18B20 reading must be **non-blocking**: `setWaitForConversion(false)`, read the previous
     result, then `requestTemperatures()` each 2 s cycle. Ignore `-127` (disconnected) and `85`
     (power-on value) and report `"sensor": false`.
   - **Remove all hardware buzzer code**: `BUZZER_PIN`, `BUZZER_ACTIVE_LOW`, `BUZZER_ON/OFF`,
     `BEEP_TIME_MS`, `updateBuzzer()`, `beeping`. On HOT/COLD, `triggerAlert()` just plays the voice
     on the speaker right away and repeats every `ALERT_REPEAT_MS` (30 s).
   - `/data` JSON must match the API section below exactly (has `sensor`, no `humidity`).
2. **Flutter app (`lib/main.dart`)**
   - Remove all humidity fields and UI.
   - Read the `sensor` field and show "Sensor not detected — check wiring" when it is `false`.
   - JSON field names and `status` strings must match the firmware exactly.
   - **Phone buzzer** (see "Phone buzzer" section): on a change to HOT/COLD, loop the alarm sound
     with `audioplayers` + vibrate every 1 s + show a popup with a **Silence** button. Show a
     "<STATUS> alarm is ringing" banner with a Silence button on HomePage. Stop when silenced or
     when status returns to NORMAL. Replace any old `SystemSound.play` alert code.
3. **`pubspec.yaml`**: dependencies `http`, `sqflite`, `path`, `audioplayers`. Register the
   `assets/sounds/` folder under `flutter: assets:`. Make sure `assets/sounds/alarm_hot.wav` and
   `assets/sounds/alarm_cold.wav` exist. Run `flutter pub get`.
4. **`android/app/src/main/AndroidManifest.xml`**:
   - `<uses-permission android:name="android.permission.INTERNET"/>` above `<application>`
   - `android:usesCleartextTraffic="true"` on the `<application>` tag (ESP32 uses plain HTTP)
5. **`test/widget_test.dart`**: delete it or rewrite it. The default one refers to the counter app
   and fails `flutter analyze`.
6. Run `flutter analyze` and fix every error.
7. When done, update the **Current status** checklist at the bottom of this file.

---

## Hardware (final)
| Part | Notes |
|---|---|
| ESP32 DevKit (**ESP32-WROOM-32**) | Must be classic ESP32 (has Bluetooth Classic for the speaker). NOT S2/S3/C3. |
| DS18B20 **waterproof** temperature sensor | Stainless steel probe, 3 wires. Only the probe goes in water. |
| 4.7kΩ resistor | Pull-up for DS18B20 data line (or use a DS18B20 screw-terminal adapter module, which has it built in) |
| Bluetooth speaker | Any A2DP speaker. Pick it in the app (Bluetooth button) or set `SPEAKER_NAME`. |
| Breadboard + jumper wires (M-M, F-F, M-F) | |
| USB data cable | For uploading firmware |
| Plastic project box | Keeps ESP32/breadboard dry; only the probe goes in water |
| Android phone | Runs the app and **is the buzzer** (alarm sound + vibration) |

## Wiring
| Part | Wire/Pin | ESP32 |
|---|---|---|
| DS18B20 | Red | 3.3V |
| DS18B20 | Black | GND |
| DS18B20 | Yellow (data) | **GPIO 4** + 4.7kΩ resistor between GPIO 4 and 3.3V |
| Status LED | — | GPIO 2 (onboard) |
| Bluetooth speaker | — | Wireless (A2DP) |
| Phone (buzzer + app) | — | Wireless (WiFi) |

## Tech stack
- **Firmware:** C++ / Arduino framework (Arduino IDE + ESP32 board package)
  - Libraries: `OneWire` (Paul Stoffregen), `DallasTemperature` (Miles Burton),
    `ESP32-A2DP` (pschatzmann, install from GitHub ZIP), `WiFi` + `WebServer` (built-in)
  - Partition scheme MUST be **"Huge APP (3MB No OTA/1MB SPIFFS)"**
- **Voice clips:** WAV → C header with `wav2h.py` (Python), stored in flash
- **Mobile app:** Flutter (Dart), Material 3, dark theme. Packages: `http`, `sqflite`, `path`, `audioplayers`
- **Database:** SQLite on the phone (sqflite)
- **Communication:** WiFi HTTP/JSON (ESP32 is its own hotspot) + Bluetooth A2DP (ESP32 → speaker)

## Project structure
The workspace root is the Flutter project `tempsens_app/`. The ESP32 firmware lives inside it
in `firmware/esp32_temp_alarm/` (Arduino IDE requires the folder name to match the .ino name).
```
tempsens_app/                         # Flutter project = workspace root
├── CLAUDE.md                         # this file
├── README.md                         # GitHub page: banner, download/update link, screenshots
├── .github/workflows/release.yml     # push to main → signed APK → newest GitHub Release
├── pubspec.yaml                      # deps: http, sqflite, path, audioplayers
├── analysis_options.yaml
├── lib/
│   └── main.dart                     # whole app is in this single file
├── android/app/src/main/AndroidManifest.xml   # INTERNET + cleartext, notifications, foreground service, widget
├── android/app/src/main/kotlin/com/example/tempsens_app/
│   ├── MainActivity.kt               # `safedegrees/background` channel (service, widget, Back = background)
│   ├── MonitorService.kt             # foreground service: keeps the app alive in Recents, warns when swiped away
│   └── TempWidget.kt                 # home-screen widget (layout/temp_widget.xml, xml/temp_widget_info.xml)
├── ios/Runner/AppDelegate.swift      # same channel: "alarms are off" notification on close
├── ios/  linux/  macos/  web/  windows/  # Flutter platform folders (Android is the target)
├── assets/
│   ├── fonts/                        # Sora font + OFL license (bundled: no internet on TempAlarm WiFi)
│   └── sounds/                       # voice-overs; names live in `Sounds` in main.dart
│       ├── alarm_hothot.wav          # phone buzzer while HOT (loops)
│       ├── alarm_coldcold.wav        # phone buzzer while COLD (loops)
│       ├── alarm_welcometosafedegrees.wav       # once, on the loading screen (synced)
│       ├── alarm_temperatureisbacktonormal.wav  # once, on HOT/COLD → NORMAL
│       ├── keepalive_silence.wav     # iOS only: looped silence that keeps the app running in the background
│       └── originals/                # untrimmed originals (subfolder: not bundled in the app)
├── test/
│   └── widget_test.dart              # app tests (10, incl. sound files exist + welcome length)
├── docs/
│   ├── banner.svg                    # README header (drawn gauge)
│   ├── screenshots/                  # README screenshots
│   └── schematic.png / .svg          # wiring diagram
└── firmware/
    └── esp32_temp_alarm/             # open THIS folder's .ino in Arduino IDE
        ├── esp32_temp_alarm.ino      # ESP32 firmware
        ├── voice_hot.h               # HOT voice clip (placeholder beeps until recorded)
        ├── voice_cold.h              # COLD voice clip (placeholder beeps until recorded)
        ├── wifi_secrets.example.h    # template; copy to wifi_secrets.h (git-ignored, never commit it)
        └── wav2h.py                  # converts recorded WAV → voice_*.h
```
- Flutter ignores the `firmware/` folder, so it does not affect the app build; `analysis_options.yaml`
  also excludes it from `flutter analyze`.
- Never move the `.ino` out of a folder with the same name, or Arduino IDE will not open it.

## How the system works
1. ESP32 reads the DS18B20 every 2 s (non-blocking).
2. Status logic (0.5 °C hysteresis):
   - temp ≥ `hotThreshold` (default 35 °C) → **HOT**
   - temp ≤ `coldThreshold` (default 20 °C) → **COLD**
   - otherwise → **NORMAL**
3. On HOT/COLD: the speaker plays the voice clip right away, and repeats every 30 s while still
   HOT/COLD. The phone app is the buzzer (see "Phone buzzer").
4. Every status change (HOT, COLD, back to NORMAL) is logged in a RAM ring buffer (last 100 events).
   Each boot gets a random `bootId`.
5. ESP32 runs **both**: joins the home WiFi (credentials in `firmware/esp32_temp_alarm/wifi_secrets.h`,
   2.4 GHz only; address from the router) **and** keeps its own AP **"TempAlarm"** / **"12345678"**
   at `192.168.4.1` as a fallback. The app finds it automatically (`HttpSource._discover`, all at
   once, first `/data` answer wins, remembered in the `settings` table as `sensor_url`): last address
   that worked → `http://tempalarm.local` (mDNS, firmware `MDNS_NAME`) → UDP broadcast `SAFEDEGREES?`
   on port 4210, ESP32 replies `SAFEDEGREES` (Android; iOS blocks broadcasts) → `192.168.4.1`.
   Settings → Sensor address shows what it's using. Serial status line ends with
   `home:<ip or -->  hotspot:TempAlarm phones:N`.
6. App polls `/data` every 2 s, syncs new events from `/events?since=N` into SQLite,
   converts `ago` (ms) to a real timestamp (`now - ago`), and starts the phone buzzer on HOT/COLD.

## ESP32 HTTP API (base: http://192.168.4.1)
| Endpoint | Description | Response |
|---|---|---|
| `GET /data` | Live reading | `{"temperature":31.2,"sensor":true,"status":"NORMAL","hot":35.0,"cold":20.0,"speaker":true,"speakerName":"JBL GO 3","boot":123456,"events":7}` |
| `GET /events?since=N` | Events with id > N | `{"boot":123456,"events":[{"id":8,"status":"HOT","temp":35.4,"ago":12000}]}` |
| `GET /set?hot=36&cold=18` | Change thresholds | same as `/data` |
| `GET /test?v=hot` / `v=cold` | Play voice on speaker | `"playing"` or `"speaker not connected"` |
| `GET /bt/scan` | List nearby speakers for ~13 s (pauses the current speaker while scanning) | `scanning` |
| `GET /bt/devices` | Scan results so far (audio devices only) | `{"scanning":true,"devices":[{"name":"JBL GO 3","addr":"aa:bb:cc:dd:ee:ff","rssi":-58}]}` |
| `GET /bt/connect?addr=..&name=..` | Save speaker to flash (NVS) and connect | `connecting` |
| `GET /bt/forget` | Disconnect and clear the saved speaker | `ok` |

- `status` is always `"HOT"`, `"COLD"` or `"NORMAL"`.
- `temperature` is `null` before the first valid reading.
- `sensor` is `false` when the DS18B20 is missing or giving bad readings. The ESP32 keeps the last
  value meanwhile; the app shows "--", doesn't chart it, and shows "Sensor not detected — check wiring".
- `speakerName` = saved speaker (`SPEAKER_NAME` until one is picked in the app, `""` after forget).
  The speaker always pairs with the **ESP32**, never the phone; the app only chooses which one.
- Hysteresis must match: firmware `evaluate()` and app `nextStatus()` (stay HOT while `t > hot − 0.5`,
  stay COLD while `t < cold + 0.5`).

## Phone buzzer (replaces the hardware buzzer)
- Triggered by `Monitor.statusChanges` (fires on every status change after the first reading).
- `audioplayers` `AudioPlayer` with `ReleaseMode.loop`:
  - HOT → `assets/sounds/alarm_hothot.wav`
  - COLD → `assets/sounds/alarm_coldcold.wav`
- `HapticFeedback.heavyImpact()` every 1 s with a `Timer.periodic`.
- **No popup** (removed on request): the banner on HomePage while ringing holds the **Stop** button,
  so the gauge stays visible.
- Stops when: user taps Stop, status returns to NORMAL, or the page is disposed.
- Starts again on the next change to HOT/COLD.
- Methods in `_HomePageState`: `_startBuzzer(status)`, `_stopBuzzer()`, `_onStatusChange()`. Banner widget: `RingingBanner` ("Hot alarm is ringing" + Stop). If the sound
  fails to load, vibration and the banner still run.
- Voice cues (`Cues.play`, one shared player so cues never talk over each other):
  - App opens → `alarm_welcometosafedegrees.wav` on the loading screen. `SplashScreen` preloads
    it (`Cues.prepare`, max 0.6 s) and starts voice + animation on the same frame. The intro's
    beats (`_Intro`) are timed to the words: ticks sweep during "Welcome to", wordmark rises on
    "Safe" (0.85 s), marker settles + "°" ring lands on "Degrees" (1.33 s), hand-off at 2.0 s.
    Swapping the clip? Re-measure `_Intro` and `Sounds.welcomeLength` (a test checks the length).
  - HOT/COLD → NORMAL → buzzer stops, then `alarm_temperatureisbacktonormal.wav` plays once.
  - Starting the alarm stops any cue still playing.
- Works while the app is open **or in the background (Recents / app switcher)**; see "Background alarms".

## Background alarms (`BackgroundAlerts` + `Native` in main.dart)
- Setting: Settings → Background alarms (switch, saved as `background_alerts`, default on).
  Notification permission is asked once, 0.7 s after Home appears (`askOnce`).
- **Android:** `MonitorService` (foreground service, type `connectedDevice`, partial wake lock) keeps the
  process alive, so `Monitor` keeps polling and the in-app buzzer keeps looping in the background. Its
  ongoing notification shows "29.9 °C · Normal". Back on Home = `moveTaskToBack` (not close).
- **iOS:** no foreground services, so `Sounds.keepAlive` (silence) loops with the `audio` background
  mode; the audio session mixes with other apps. Not allowed on the App Store, fine for sideloading.
- In the background, HOT/COLD also posts an alarm notification (insistent vibration, **Stop alarm**
  action → `stopRequests` → Home stops the buzzer); back to NORMAL posts "Water is back to normal".
  In the foreground only the in-app banner rings. Opening the app clears the alarm notification.
- **Fully closed** (swiped away): Android `onTaskRemoved` / `MainActivity.onDestroy`, iOS
  `applicationWillTerminate` post "Temperature alarms are off … leave it in your recent apps".
  Force stop or the OS killing the app can't be detected.
- **Home-screen widget (Android only):** `TempWidget` shows temp, status and "Updated 2:07 PM";
  Flutter pushes `widgetSnapshot(...)` on every change. Settings → Home screen widget opens a sheet
  with a live preview and "Add to home screen" (`requestPinAppWidget`). When the app closes the
  widget switches to "Not monitoring". iOS widgets would need a WidgetKit extension + App Group
  (paid developer account) and can't refresh every 2 s.

### Sound files
- All four clips are trimmed to start on the first word (silence cut, 30 ms lead / 60 ms tail pad,
  8 ms fades so cuts don't click). Untrimmed originals: `assets/sounds/originals/`.
- New clips: trim them the same way, or the alarm loop gets gaps and the welcome drifts off the intro.

## Database (SQLite, file `temp_alarm.db`)
```sql
CREATE TABLE events(
  id      INTEGER PRIMARY KEY AUTOINCREMENT,
  boot    INTEGER NOT NULL,   -- ESP32 boot id
  esp_id  INTEGER NOT NULL,   -- event number on the ESP32
  status  TEXT    NOT NULL,   -- HOT / COLD / NORMAL
  temp    REAL    NOT NULL,   -- °C at that moment
  ts      INTEGER NOT NULL,   -- timestamp, ms since epoch
  UNIQUE(boot, esp_id)        -- prevents duplicate syncs
);
```
Accessed only through the `EventDb` class in `main.dart`: `lastId`, `insert`, `list`, `counts`, `clear`,
plus `getSetting` / `setSetting` on a small `settings(key, value)` table (created with IF NOT EXISTS
in `onOpen`, so older installs get it). It stores the theme choice.

## App screens (all in `lib/main.dart`)
- **HomePage**: header (wordmark + link pill; Bluetooth, History, Settings buttons), alarm banner
  with Stop (while ringing), sensor warning, and one big **3D gauge** centered (`Gauge3D`, sized by
  `_GaugeStage` to the space left, 220–420 pt). Nothing else on Home.
  - `Gauge3D` layers: `_DialShadowPainter` (shadow under the inner dial, moved by the compositor
    opposite the tilt) → `_DialBodyPainter` (raised grey ring + recessed face, static) →
    `_DialLivePainter` (25 capsule ticks + rotating triangle pointer + COLD/HOT labels with limits)
    → `_Readout` (status + `SegmentDisplay`, a drawn seven-segment LCD with ghost segments).
    Geometry fractions live in `_Dial`. Matte finish on purpose: no gloss or sheen; depth comes
    from one light source above (faint light halo above the dial, soft shadow below, recessed
    face with an inner shadow).
  - Alignment rules: the digits sit exactly on the dial centre (the status row above is mirrored
    by an equal spacer below; `SegmentDisplay` drops the last character's trailing advance).
    COLD / HOT labels are centred under the end ticks, a fixed `0.07 × radius` gap below their
    lowest point, with tracking compensated when centring.
  - Ticks are colored by the temperature they stand for (cold blue → safe green → hot red, blended
    ±1.5 °C around each threshold); ticks up to the current value are lit (level meter), the rest
    faded; the tick under the pointer stretches. Drag on the dial: tilts toward the finger (max
    ~10°) and springs back (`SpringSimulation`, damping 0.72).
  - `WeatherEffects` behind everything (one ticker, runs only while visible; still frame with
    reduced motion): COLD = frosty edge tint + falling snow (near flakes are 6-arm crystals); HOT =
    warm edge glow, sweat drops running down the screen sides, and `_Haze`: a fog bank (Gaussian
    blur σ34) and rising smoke plumes (σ14) on the lower 70% of the screen. The blur layer only
    exists while HOT is showing.
  - `AnimatedStatusIcon`: flame flickers (HOT), snowflake turns + twinkles (COLD). Used in the
    gauge readout.
- **HistoryPage**: live chart card ("Live temperature · last 2 minutes", threshold lines, ↓min ↑max),
  then Events: filter chips (All/Hot/Cold/Normal with counts), list grouped by day, delete-all.
- **SettingsPage**: grouped rows — Alarm range (sheet with range slider), Background alarms (switch)
  + Home screen widget (sheet with live preview), Theme (System / Light /
  Dark sheet with live previews), Speaker (pairing sheet + Test hot / Test cold), Water probe
  status, Demo (Exit demo, only in demo mode).
- Helpers: `formatTime()` (e.g. "Oct 17, 2026  10:05:23 AM"), `statusColor(c, status)`, `statusIcon()`,
  `EventTile`, `_ChartPainter`.

## Theme (light / dark)
- Colors live in `AppColors` (a `ThemeExtension`): `AppColors.darkColors` / `AppColors.lightColors`.
  Read them with `context.c`; text styles with `context.t`. Never hardcode a color in a widget.
- Light-mode status colors are deeper (hot #C93F22, cold #1A72BF, normal #0B7F52) to keep ≥4.5:1
  contrast on white.
- `AppColors.lerp` lets MaterialApp crossfade light ↔ dark (450 ms). The choice is saved in the
  `settings` table and read before the first frame. Native launch screens follow the phone's
  appearance (Android `values/` + `values-night/colors.xml`, iOS `LaunchBackground` color asset).

## Releases (Android APK)
- Push to `main` → `.github/workflows/release.yml` (analyze, test, signed `flutter build apk --release`)
  → GitHub Release `v1.0.<run>` with asset `SafeDegrees.apk`. Docs/firmware/Markdown-only pushes skip it.
- Install + update link (README): `https://github.com/Rzenz/SafeDegrees/releases/latest/download/SafeDegrees.apk`.
  Needs a **public** repo; private release assets need a GitHub login.
- Updates install over the old app because: same app ID **`com.safedegrees.app`** (never change it),
  same release key, higher version code (= GitHub run number).
- Release key: `~/.safedegrees/safedegrees-release.jks` (alias `safedegrees`), locally via
  `android/key.properties` (git-ignored). CI secrets: `ANDROID_KEYSTORE_BASE64`,
  `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Losing the key = users
  must uninstall to get new versions. Without `key.properties` release builds fall back to the debug key.

## Firmware settings (top of the .ino)
`SPEAKER_NAME` (default only, until a speaker is picked in the app), `AP_SSID`, `AP_PASS`,
`SENSOR_PIN` (4), `LED_PIN` (2), `hotThreshold`, `coldThreshold`, `HYSTERESIS`, `ALERT_REPEAT_MS`,
`SCAN_MS`. LED: on while HOT/COLD, fast blink while the sensor isn't reading.
Bluetooth: `set_valid_cod_service(ESP_BT_COD_SRVC_RENDERING)` so only speakers/headphones are listed
(the library default also passed laptops/phones), and `set_ssp_enabled(true)` so modern speakers
pair without a PIN. A speaker is only found while it is in **pairing mode**. For Bluetooth debugging,
compile with `DebugLevel=info` (logs every scanned device and why it was accepted or rejected).
App settings: `espUrl` in `main.dart`; `flutter run --dart-define=DEMO=true` starts with simulated data.

## Troubleshooting
| Problem | Fix |
|---|---|
| App shows "Sensor not detected" / Serial shows -127 | Check DS18B20 wiring and the 4.7kΩ resistor |
| Phone alarm has no sound | Check phone volume (media volume) and that `assets/sounds/` is in `pubspec.yaml`; renamed a sound? update `Sounds` in main.dart (a test catches missing files) |
| Speaker never connects | Pick it in the app (Bluetooth button) with the speaker in pairing mode, or set `SPEAKER_NAME` exactly; must be classic ESP32 |
| Upload fails "sketch too big" | Partition scheme → Huge APP |
| App says "Not connected" | Phone must be on "TempAlarm" WiFi; on Android choose "Stay connected" (no internet) |
| App can't reach ESP32 on Android | Check INTERNET permission + `usesCleartextTraffic="true"` |

## Known limitations
- ESP32 event log is RAM only: events are lost if the ESP32 resets before the app syncs.
- Thresholds reset to defaults on ESP32 reboot (not saved to flash).
- Phone has no internet only when it uses the "TempAlarm" fallback; on the home WiFi it does.
- Alarms need the app open or in Recents; swiping it away (or force stop) stops them.
- Background monitoring keeps the CPU and WiFi awake, so it costs battery.
- Some Android brands (Xiaomi, Oppo, Vivo, Huawei…) kill background apps anyway: set SafeDegrees'
  battery setting to "No restrictions" / "Allow background activity".
- Voice headers are placeholder tones until real recordings are converted.
- Scanning for speakers pauses the current speaker for ~13 s (Bluetooth can't discover while
  connected); it reconnects afterwards.

## Possible future work
- Save thresholds with `Preferences` (NVS) on the ESP32
- Station mode (join router WiFi) + server DB (PHP + MySQL/MariaDB or Firebase) + web dashboard
- Alarms with the app fully closed (needs a server push or the ESP32 calling the phone)
- Real timestamps on the ESP32 via NTP/RTC

## Coding conventions
- Give complete, copy-pasteable files rather than partial diffs.
- Keep explanations concise.
- Keep the app as a single `main.dart` unless asked to split it.
- Keep the JSON field names and `status` strings in sync between the firmware and the app.
- Temperature in °C only. No humidity.
- No hardware buzzer. The phone is the buzzer.

## Current status
- [x] Hardware chosen (ESP32-WROOM-32, DS18B20 waterproof, Bluetooth speaker; phone is the buzzer)
- [x] Flutter project created
- [x] Firmware updated to DS18B20, hardware buzzer code removed (+ `/bt/*` speaker pairing kept)
- [x] App updated: no humidity, `sensor` warning, phone buzzer (sound loop + 1 s vibration + popup + banner)
- [x] Alarm sound files in `assets/sounds/` and registered in `pubspec.yaml`
- [x] AndroidManifest permissions added (INTERNET, VIBRATE, cleartext)
- [x] `test/widget_test.dart` rewritten (15 tests pass, incl. light theme, theme crossfade, 320-pt phone layout, segment display, widget snapshot)
- [x] Background alarms + notifications + "app closed" warning + Android home-screen widget (code done)
- [x] Android/iOS build with the new native code
- [x] README + automatic signed APK releases (`release.yml`); repo secrets + public repo still to do by the owner
- [x] `flutter analyze` passes
- [ ] Firmware compiled in Arduino IDE (no Arduino toolchain on the dev machine yet)
- [ ] Firmware uploaded and tested on real ESP32
- [ ] Real voice clips recorded and converted
