<p align="center">
  <img src="docs/banner.svg" alt="SafeDegrees: water temperature alarm. A Bluetooth speaker says “It’s hot!” or “It’s cold!” and your phone rings." width="100%">
</p>

<p align="center">
  <a href="https://safedegrees.onrender.com/"><img src="https://img.shields.io/badge/Live%20Web-SafeDegrees-2563EB?style=for-the-badge&logo=googlechrome&logoColor=white&labelColor=0A0B0D" alt="Open Live Web Dashboard" height="40"></a>
  &nbsp;
  <a href="https://github.com/Rzenz/SafeDegrees/releases/latest/download/SafeDegrees.apk"><img src="https://img.shields.io/badge/Download-Android%20APK-4ADE9B?style=for-the-badge&logo=android&logoColor=white&labelColor=0A0B0D" alt="Download the Android APK" height="40"></a>
  &nbsp;
  <a href="https://github.com/Rzenz/SafeDegrees/releases"><img src="https://img.shields.io/github/v/release/Rzenz/SafeDegrees?style=for-the-badge&label=Latest&color=1C1F23&labelColor=0A0B0D" alt="Latest version" height="40"></a>
</p>

<p align="center">
  <a href="https://github.com/Rzenz/SafeDegrees/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/Rzenz/SafeDegrees/release.yml?branch=main&style=flat-square&label=release%20build" alt="Release build status"></a>
  <img src="https://img.shields.io/badge/Android-7.0%2B-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Android 7.0 or newer">
  <img src="https://img.shields.io/badge/Flutter-3.44-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter 3.44">
  <img src="https://img.shields.io/badge/ESP32-WROOM--32-E7352C?style=flat-square&logo=espressif&logoColor=white" alt="ESP32-WROOM-32">
  <img src="https://img.shields.io/badge/Sensor-DS18B20-6CC4FF?style=flat-square" alt="DS18B20 sensor">
  <img src="https://img.shields.io/badge/Cloud-Render%20%2B%20Supabase-4ADE9B?style=flat-square" alt="Render and Supabase">
</p>

<p align="center">
  <b>SafeDegrees</b> watches water temperature with a waterproof DS18B20 probe and an ESP32.<br>
  When it gets too hot or too cold, your phone app, web browser, and paired Bluetooth speaker alert you,<br>
  both on local Wi-Fi and remotely via the cloud dashboard.
</p>

---

## Install and update

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>First install</h3>
      <ol>
        <li>On your Android phone, open<br>
          <a href="https://github.com/Rzenz/SafeDegrees/releases/latest/download/SafeDegrees.apk"><b>SafeDegrees.apk</b> (newest version)</a></li>
        <li>Open the downloaded file. If Android asks, allow your browser to <i>install unknown apps</i>.</li>
        <li>Tap <b>Install</b>, then open SafeDegrees and allow notifications.</li>
      </ol>
      <p>Needs Android 7.0 or newer.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Update</h3>
      <ol>
        <li>Open the <b>same link</b> again. It always serves the newest build.</li>
        <li>Open the file and tap <b>Update</b>.</li>
      </ol>
      <p>No uninstall needed. Your event history, alarm range and theme stay.
      A new version appears here every time <code>main</code> changes
      (<a href="https://github.com/Rzenz/SafeDegrees/releases">see what changed</a>).</p>
    </td>
  </tr>
</table>

> [!TIP]
> Bookmark the download link or add it to your home screen. One tap gets you the newest version.

---

## Screenshots

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/screenshots/home.png" alt="Home: 3D gauge reading 29.9 °C, Normal" width="220"><br><sub><b>Home</b> · live reading</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/hot-alarm.png" alt="HOT alarm: 36.5 °C with a ringing banner and Stop button" width="220"><br><sub><b>Hot alarm</b> · banner with Stop</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/cold-alarm.png" alt="COLD alarm: 17.9 °C with falling snow" width="220"><br><sub><b>Cold alarm</b> · falling snow</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/history.png" alt="History: 2-minute chart and HOT and NORMAL events" width="220"><br><sub><b>History</b> · chart and events</sub></td>
    <td align="center"><img src="docs/screenshots/settings.png" alt="Settings: background alarms switch and home screen widget" width="220"><br><sub><b>Settings</b> · background alarms</sub></td>
    <td align="center"><img src="docs/screenshots/widget.png" alt="Widget sheet: live widget preview and Add to home screen" width="220"><br><sub><b>Widget</b> · live on your home screen</sub></td>
  </tr>
</table>

<sub>Hot, cold and widget screens use the app's demo data.</sub>

---

## Features

| | |
|---|---|
| **Live gauge** | Reads the probe every 2 seconds. Ticks light up from cold blue to safe green to hot red. |
| **Spoken alarm** | The ESP32 plays “It’s hot!” or “It’s cold!” on any Bluetooth speaker and repeats it every 30 s. |
| **Phone buzzer** | The phone loops an alarm voice and vibrates until you tap **Stop** or the water is back in range. |
| **Background alarms** | With SafeDegrees in your recent apps, the alarm still rings and a notification vibrates. Swipe the app away and the phone warns you that alarms are off. |
| **Home-screen widget** | Android widget with the temperature and status, updated every 2 seconds. |
| **History** | Every HOT, COLD and back-to-normal event is saved on the phone (SQLite) with the time. |
| **Your limits** | Set the cold and hot limits in the app (default 20 °C and 35 °C). |
| **Works locally & remotely** | Connects directly on home Wi-Fi (`tempalarm.local` / UDP) and automatically falls back to the cloud (`safedegrees.onrender.com`) when away. |
| **Web dashboard** | Live arc gauge, 2-minute trend chart, event filters, browser sound alerts, light/dark mode, and Demo mode. |
| **Light and dark** | Toggle on the web or follow your phone theme in the app. |

---

## How it works

```mermaid
flowchart LR
    P["DS18B20 probe<br/>(in the water)"] -- "1-Wire · GPIO 4" --> E["ESP32-WROOM-32<br/>HOT / COLD / NORMAL"]
    E -- "Bluetooth A2DP" --> S["Bluetooth speaker<br/>spoken alarm"]
    E <-- "WiFi · HTTP/JSON" --> A["SafeDegrees App<br/>phone buzzer & SQLite"]
    E -- "HTTPS /api/ingest" --> C["Cloud Server (Render)<br/>+ Supabase Postgres"]
    C <--> W["Web Dashboard<br/>laptop/browser audio"]
    C <--> A
```

1. The ESP32 reads the probe every 2 s and decides **HOT** (≥ hot limit), **COLD** (≤ cold limit) or **NORMAL**, with 0.5 °C hysteresis so it doesn't flicker at the edge.
2. When connected to Wi-Fi, the ESP32 pushes live readings to the Cloud Server (`POST /api/ingest`) every 4 s and saves events to Supabase Postgres.
3. Both the **Web Dashboard** and **Android App** show live readings, play alarm audio on `HOT` / `COLD`, and let you adjust thresholds (`/set`).

---

## Hardware

| Part | Notes |
|---|---|
| ESP32 DevKit (**ESP32-WROOM-32**) | Must be a classic ESP32 (Bluetooth Classic for the speaker). Not S2, S3 or C3. |
| DS18B20 waterproof probe | Stainless steel tip, 3 wires. Only the probe goes in the water. |
| 4.7 kΩ resistor | Pull-up between the data line and 3.3 V. |
| Bluetooth speaker | Any A2DP speaker. You pick it in the app. |
| Android phone | Runs the app and is the buzzer. |

| DS18B20 wire | ESP32 pin |
|---|---|
| Red | 3V3 |
| Black | GND |
| Yellow (data) | GPIO 4, plus 4.7 kΩ to 3V3 |

<details>
<summary><b>Wiring diagram</b></summary>
<br>
<img src="docs/schematic.png" alt="Schematic: DS18B20 on GPIO 4 with a 4.7 kΩ pull-up to 3.3 V" width="100%">
</details>

---

## How to use

### 1. Set up the ESP32 Wi-Fi
1. Power on the ESP32. On first boot (or if its saved Wi-Fi isn't reachable), it opens an open setup hotspot named **`SafeDegrees-Setup`**.
2. Connect your phone or laptop to **`SafeDegrees-Setup`** (no password). A captive-portal page opens automatically (or browse to `http://192.168.4.1`).
3. Tap **Rescan 2.4GHz Wi-Fi**, pick your router or 2.4 GHz phone hotspot, enter the password, and optionally enter your **Cloud Website URL** (e.g. `https://safedegrees.onrender.com`) and **Device Key**.
4. Tap **Save & Connect**.
   - **To change Wi-Fi later:** Visit `http://<esp-ip>/wifi` or `http://tempalarm.local/wifi`, hold the onboard **BOOT** button (`GPIO 0`) for 3 seconds, or send `RESET_WIFI` / `WIFI:ssid,pass` over USB Serial (`115200` baud).

### 2. Use the Web Dashboard
1. Open **[https://safedegrees.onrender.com](https://safedegrees.onrender.com/)** on any laptop or phone browser.
2. Click **Enable Sound** in the top bar once so your browser allows alarm audio on `HOT`, `COLD`, and back-to-`NORMAL` transitions.
3. Use the tabs:
   - **Monitor:** Live temperature gauge, status pill (`NORMAL` / `HOT` / `COLD`), and **Silence** banner when ringing.
   - **History & Chart:** Live 2-minute temperature trend chart and filterable event log (`All`, `Hot`, `Cold`, `Normal`).
   - **Settings:** Adjust **Hot** and **Cold** limits and click **Save** (the ESP32 syncs them on its next push).
4. Click **Demo** in the top bar to preview simulated `NORMAL` → `HOT` → `COLD` states and **Test Hot / Test Cold / Test Normal** sounds without a sensor; click **Exit demo** to return to live mode.

### 3. Use the Android App
1. Install **`SafeDegrees.apk`** from [Releases](https://github.com/Rzenz/SafeDegrees/releases/latest/download/SafeDegrees.apk) and allow notifications.
2. On the same Wi-Fi, the app discovers the ESP32 automatically (`tempalarm.local` or UDP broadcast). When you're away on mobile data, it automatically switches to `https://safedegrees.onrender.com`.
3. If the sensor is offline, tap **Preview with demo data** to test the UI, and tap **Exit demo** in the header whenever you want to return to live discovery.

---

## Set up the ESP32 firmware (from source)

1. **Libraries:** Install `OneWire` (Paul Stoffregen), `DallasTemperature` (Miles Burton), and [`ESP32-A2DP`](https://github.com/pschatzmann/ESP32-A2DP).
2. **Upload** `firmware/esp32_temp_alarm/esp32_temp_alarm.ino` with partition scheme **Huge APP (3MB No OTA/1MB SPIFFS)**:

   ```bash
   arduino-cli compile --upload -p COM13 \
     --fqbn esp32:esp32:esp32:PartitionScheme=huge_app,UploadSpeed=115200 \
     firmware/esp32_temp_alarm
   ```

<details>
<summary><b>Cloud Deployment (Render + Supabase)</b></summary>
<br>

- The backend and web dashboard live in `cloud/` (`server.js` + `public/index.html`) and deploy via `render.yaml` (`Root Directory: cloud`, `Build: npm install`, `Start: npm start`).
- Set `SUPABASE_DATABASE_URL` to your Supabase Postgres pooler URI (auto-creates `safedegrees_state` and `safedegrees_events` on startup) and optionally `DEVICE_INGEST_KEY`.
</details>

<details>
<summary><b>ESP32 HTTP API</b></summary>
<br>

| Endpoint | What it does |
|---|---|
| `GET /data` | Live reading: `temperature`, `sensor`, `status`, `hot`, `cold`, `speaker`, `speakerName`, `boot`, `events` |
| `GET /events?since=N` | Events newer than `N` |
| `GET /set?hot=36&cold=18` | Change the limits |
| `GET /test?v=hot` | Play a voice clip on the speaker |
| `GET /bt/scan` · `/bt/devices` | Find nearby speakers |
| `GET /bt/connect?addr=..&name=..` · `/bt/forget` | Pick or forget the speaker |

`status` is always `HOT`, `COLD` or `NORMAL`.
</details>

---

## Build from source

```bash
git clone https://github.com/Rzenz/SafeDegrees.git
cd SafeDegrees
flutter pub get
flutter run                            # phone or simulator
flutter run --dart-define=DEMO=true    # simulated readings, no ESP32 needed
```

Requires Flutter 3.44 or newer. iPhone builds run from Xcode with your own Apple ID; the home-screen widget is Android only.

<details>
<summary><b>How releases work</b> (maintainers)</summary>
<br>

Every push to `main` runs [`.github/workflows/release.yml`](.github/workflows/release.yml). It analyzes, tests, builds a signed APK and publishes it as the latest release named `SafeDegrees.apk`. The link

```
https://github.com/Rzenz/SafeDegrees/releases/latest/download/SafeDegrees.apk
```

always points at the newest one. Changes to docs, firmware or Markdown files don't trigger a release.

Phones install a new APK over the old one only when both have the same app ID (`com.safedegrees.app`) and the same signing key, and the new one has a higher version code. The workflow uses the GitHub run number as the version code (`1.0.<run>`), and signs with the release key from these repository secrets:

| Secret | Value |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | The release keystore, base64-encoded |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_ALIAS` | `safedegrees` |
| `ANDROID_KEY_PASSWORD` | Key password |

> [!WARNING]
> Keep a backup of the keystore. If it's lost, no future build can update installed apps, and every user has to uninstall and reinstall.
</details>

---

## Project layout

```
lib/main.dart                     the whole Flutter app
cloud/server.js                   Node/Express API + Supabase Postgres persistence
cloud/public/index.html           Web dashboard (gauge, chart, audio alerts, demo mode)
render.yaml                       Render Blueprint for cloud deployment
android/app/src/main/kotlin/      background service and home-screen widget
ios/Runner/AppDelegate.swift      "alarms are off" notification on iPhone
firmware/esp32_temp_alarm/        ESP32 firmware (open the .ino in Arduino IDE)
assets/sounds/                    alarm and voice clips
docs/                             banner, screenshots, wiring diagram
.github/workflows/release.yml     builds and publishes the APK
```

## Team & Credits

Developed using the knowledge gained from our instructor, **Ms. Virginia Verdun**.

- Rozencrantz G. Oñada
- Lexton Norail Ragasa
- Marnol Jay Tolo
- Erickson Tiu
- Arlindo Mayor
- Lurinylle Clark Ardiente

## Known limits

- Alarms need SafeDegrees open or in your recent apps. Force stop turns them off without a warning.
- Some phone brands (Xiaomi, Oppo, Vivo, Huawei) stop background apps. Set SafeDegrees' battery option to **No restrictions**.
- The ESP32 keeps its event log in RAM, and the limits reset to 20 °C / 35 °C when it restarts.

<p align="center"><sub>Built with Flutter and an ESP32. Temperature in °C only.</sub></p>
