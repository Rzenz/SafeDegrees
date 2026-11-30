# NEXT STEPS: Upload & Test the Hardware

> For Claude in VS Code: read `CLAUDE.md` first for full project context.
> This file is the current task. Guide me through it step by step, one step at a time.
> Wait for my result (Serial Monitor output, error message, or screenshot) before moving on.
> If something fails, use the Troubleshooting table and help me fix it before continuing.

## Progress (updated by Claude, Oct 24, 2026)
| Step | Status |
|---|---|
| 1. Arduino setup | ✅ Done by Claude with **arduino-cli** (same boards + libraries folders Arduino IDE 2 uses) |
| 2. Connect the ESP32 | ✅ Port `/dev/cu.usbserial-1130` · chip **ESP32-D0WD-V3 rev 3.1** (classic ESP32, Wi-Fi + Bluetooth ✓) |
| 3. Sensor test | ✅ Uploaded · `Sensors found: 1` · address `28-25-C2-4A-C3-23-06-E7` (DS18B20) · power normal · **29.9 °C** steady · ⏳ **your turn:** cold water, then warm water |
| 4. Full firmware | ✅ Uploaded · joins your home WiFi **DE_LEON_2.4G** at `192.168.101.23` (TempAlarm hotspot stays on as backup) · ⏳ `speaker:no` (disconnect Bose from the Mac, put it in pairing mode) |
| 5. App + hardware | ✅ App on the Mac's simulator shows **Live 29.9 °C** from the real sensor over home WiFi · ⏳ install on both phones, then the HOT / COLD water tests |

**What's installed on this Mac**
- arduino-cli 1.5.1 (Homebrew)
- ESP32 board package **esp32:esp32 3.3.12** (latest)
- Libraries: **OneWire 2.3.8**, **DallasTemperature 4.0.6**, **ESP32-A2DP 1.8.11**

**Compile results (no errors, no warnings)**
| Sketch | Board / partition | Flash | RAM |
|---|---|---|---|
| `ds18b20_test` | ESP32 Dev Module, default | 277 KB / 1.3 MB (21%) | 22 KB (6%) |
| `esp32_temp_alarm` | ESP32 Dev Module, **Huge APP** | 1.76 MB / 3 MB (56%) | 66 KB (20%) |

The full firmware does **not** fit the default 1.3 MB partition, so Huge APP is required (Step 4.4).

**Upload speed:** this board fails at the default 921600 baud (`Unable to verify flash chip
connection`). Upload at **115200** (Arduino IDE: **Tools → Upload Speed → 115200**). Every
Terminal command below already includes `UploadSpeed=115200`.

**Disk space:** the ESP32 toolchain takes about 6 GB in `~/Library/Arduino15`. This Mac has ~4.6 GB
free afterwards. Free up some space before installing more large tools.

## Where we are now
- [x] Hardware is wired on the breadboard:
  - DS18B20 **red** → ESP32 **3V3**
  - DS18B20 **black** → ESP32 **GND**
  - DS18B20 **yellow** → ESP32 **GPIO 4 (D4)**
  - **4.7kΩ resistor** between the yellow wire's row and 3V3
- [x] Sensor wires are joined to jumper wires by twisting and **electrical tape** (not soldered).
  Loose joints are a likely cause of bad readings.
- [ ] Nothing has been uploaded to the ESP32 yet.

## Files
```
firmware/
├── ds18b20_test/ds18b20_test.ino        # STEP 3: simple sensor test (upload this first)
└── esp32_temp_alarm/esp32_temp_alarm.ino # STEP 4: full project firmware
```
Arduino IDE needs each `.ino` inside a folder with the same name. Keep that structure.

---

## Step 1: Set up Arduino IDE (one time) ✅ done
1. ~~Install **Arduino IDE 2**.~~ Optional now: everything below is installed via arduino-cli.
   If you install the IDE later, it finds the same boards and libraries (no re-download).
2. ✅ Boards manager URL added:
   `https://espressif.github.io/arduino-esp32/package_esp32_index.json`
3. ✅ **esp32 by Espressif Systems** 3.3.12 installed.
4. ✅ **OneWire** (Paul Stoffregen) and **DallasTemperature** (Miles Burton) installed.

## Step 2: Connect the ESP32 ⏳ your turn
**Before plugging in:** check the red wire is on **3V3** (not 5V/VIN) and black on **GND**.
1. Plug in the USB **data** cable.
2. **Tools → Board → esp32 → ESP32 Dev Module**.
3. **Tools → Port**: select the new port. On a Mac it looks like `/dev/cu.usbserial-1130`,
   `/dev/cu.wchusbserialXXXX` or `/dev/cu.SLAB_USBtoUART` (not "COM").
   - No port? Install the USB driver for the chip near the USB port: **CP2102** → Silicon Labs CP210x driver, **CH340** → CH340 driver. Or try another cable.
   - Check from Terminal: `ls /dev/cu.*`. The ESP32 is the new entry that appears after plugging in.
     (Right now only the Mac's Bluetooth ports are listed, so the board isn't connected yet.)

## Step 3: Test the sensor (do NOT skip) — sketch ready ✅, needs the board ⏳
1. Open `firmware/ds18b20_test/ds18b20_test.ino` and upload it.
   - Stuck at `Connecting.....`? Hold the **BOOT** button until upload starts.
   - Terminal alternative (replace the port):
     `arduino-cli upload -p /dev/cu.usbserial-1130 --fqbn esp32:esp32:esp32:UploadSpeed=115200 firmware/ds18b20_test`
2. Open **Serial Monitor** at **115200** baud.
   - Terminal alternative: `arduino-cli monitor -p /dev/cu.usbserial-1130 -c baudrate=115200`
3. Expected:
   ```
   === DS18B20 test ===
   Sensors found: 1
   Address: 28-XX-XX-XX-XX-XX-XX-XX
   Power: normal
   Temperature: 24.75 C
   ```
   The test sketch explains problems in plain words: `Sensors found: 0`, `-127` (no answer:
   yellow wire / resistor), `85` (power: red / black), `parasite` (red wire not on 3V3).
   It keeps re-scanning, so you can fix a loose joint while it runs.
4. Dip the probe in cold water, then warm water. The number must change.

**Done when:** sensor found = 1 and readings change correctly in cold and warm water.

## Step 4: Upload the full firmware — compiles ✅, needs the board ⏳
1. ✅ **ESP32-A2DP** 1.8.11 installed (from `https://github.com/pschatzmann/ESP32-A2DP`).
2. Open `firmware/esp32_temp_alarm/esp32_temp_alarm.ino`.
3. ✅ `SPEAKER_NAME` is set to **`Bose Flex 2 SoundLink`**, the exact name this Mac sees for your
   Bose speaker. Using a different speaker? Change it, or pick it later in the app (Bluetooth button).
   - **Disconnect the Bose from this Mac and your phone first** (Bluetooth menu → Disconnect).
     While it's busy with another device it may ignore the ESP32.
4. **Tools → Partition Scheme → Huge APP (3MB No OTA/1MB SPIFFS)**.
5. Put the speaker in **pairing mode**, then upload.
   - Terminal alternative:
     `arduino-cli upload -p /dev/cu.usbserial-1130 --fqbn esp32:esp32:esp32:PartitionScheme=huge_app,UploadSpeed=115200 firmware/esp32_temp_alarm`
6. Serial Monitor (115200) should show lines like:
   `Connect phone to WiFi 'TempAlarm'...`
   `29.5 C  NORMAL  speaker:yes  events:0  home:192.168.101.23  hotspot:TempAlarm phones:0`
   - `home:` = the ESP32's address on your home WiFi (`--` = not connected: check
     `firmware/esp32_temp_alarm/wifi_secrets.h`; ESP32 only joins **2.4 GHz** WiFi).
   - `hotspot:TempAlarm` = backup hotspot is up; `phones:N` = phones joined to it.
   - The app finds the sensor by itself on the home WiFi (`tempalarm.local`, a broadcast, or the
     last address that worked). **Settings → Sensor address** shows which one it's using.

**Done when:** temperature prints every 2 s and `speaker:yes`.

## Step 5: Test the app with the hardware
1. Phone: stay on your **home WiFi** (`DE_LEON_2.4G`), the same one the sensor joined. Internet keeps
   working. (Away from home WiFi: join **TempAlarm** / **12345678** instead; on Android choose
   **Stay connected** when it says "no internet".)
2. Run the app: `flutter run` (phone connected by USB, or install the APK).
3. Check the app shows the live temperature (same as Serial Monitor).
4. **Settings → Speaker** → tap **Test hot** / **Test cold**. The speaker must play the clip.
   (The Bluetooth button on the home screen lights up blue when the ESP32 has the speaker.)
5. Put the probe in **hot water (above 35 °C)**:
   - Speaker plays the HOT voice
   - Phone alarm rings + vibrates, red "Hot alarm is ringing" banner with **Stop**
   - Event appears in **History** with date/time
6. Put the probe in **cold water (below 20 °C)** and check the same for COLD.
7. Return to room-temperature water: status goes back to NORMAL and the phone alarm stops.

**Done when:** all of the above works.

---

## Troubleshooting
| Symptom | Likely cause | Fix |
|---|---|---|
| No COM port | Driver or charge-only cable | Install CP210x/CH340 driver; use a data cable |
| Upload stuck at `Connecting.....` | Board not in boot mode | Hold **BOOT** while uploading |
| `Unable to verify flash chip connection` right after "Changing baud rate to 921600" | USB-serial chip / cable can't keep up at full speed | **Tools → Upload Speed → 115200** |
| Serial Monitor shows only temperatures, no `Sensors found` | Monitor opened after boot | Wait ~17 s: the test sketch repeats the report every 10 readings |
| `Sensors found: 0` / `-127` | Yellow wire loose, wrong pin, or missing resistor | Re-twist/re-tape the yellow joint; check GPIO 4; check 4.7kΩ to 3V3 |
| Stuck at `85` | Power problem | Check red → 3V3 and black → GND joints |
| Reading jumps randomly | Loose taped joint | Re-twist tighter and re-tape; avoid moving wires |
| Sensor gets hot | Red and black swapped | **Unplug USB immediately**, swap wires |
| `Sketch too big` | Wrong partition | Partition Scheme → **Huge APP** |
| `speaker:no` / app finds no speakers | Speaker not in **pairing mode** (a scan only finds speakers that are pairing), or busy with the Mac/phone | Hold the speaker's Bluetooth button until its light blinks; disconnect it from the Mac and phone; then Settings → Speaker → Scan again |
| A laptop/phone appeared in the speaker list | Old firmware: the library's filter let any "audio" device through | Fixed: firmware now lists only devices that play audio (speakers, headphones) |
| Voice stutters | WiFi + Bluetooth share the radio | Move speaker closer; known ESP32 limitation |
| App says "Can't reach the sensor" | Phone on a different WiFi than the sensor | Put the phone on the home WiFi (Serial shows `home:<address>`), or join TempAlarm |
| Serial shows `home:--` | Wrong home WiFi name/password, or a 5 GHz network | Fix `wifi_secrets.h` and upload again; use the 2.4 GHz network |
| iPhone can't find the sensor the first time | iOS asks for **Local Network** permission | Allow it (Settings → Privacy → Local Network → SafeDegrees) |
| App can't reach ESP32 | Missing Android permissions | `INTERNET` permission + `usesCleartextTraffic="true"` |
| Phone alarm silent | Media volume low | Turn up media volume |

## When everything works
Update the **Current status** checklist in `CLAUDE.md`:
- [x] Firmware uploaded and tested on real ESP32
- [x] Hardware wired and sensor tested
Then next task: record the real voice clips and convert them with `wav2h.py`.
