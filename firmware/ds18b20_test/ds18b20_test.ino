/*
  DS18B20 sensor test (NEXT_STEPS.md, Step 3). Upload this BEFORE the full firmware.

  Wiring:
    Red    -> 3V3
    Black  -> GND
    Yellow -> GPIO 4 (D4), plus a 4.7k resistor between GPIO 4 and 3V3

  Serial Monitor: 115200 baud. Expected:
    Sensors found: 1
    Address: 28-XX-XX-XX-XX-XX-XX-XX   (starts with 28 for a DS18B20)
    Temperature: 24.75 C               (once per second, changes in cold/warm water)

  Libraries: "OneWire" (Paul Stoffregen), "DallasTemperature" (Miles Burton).
*/

#include <OneWire.h>
#include <DallasTemperature.h>

#define SENSOR_PIN 4

OneWire oneWire(SENSOR_PIN);
DallasTemperature sensor(&oneWire);

void printAddress(const DeviceAddress a) {
  for (int i = 0; i < 8; i++) {
    if (i) Serial.print('-');
    if (a[i] < 16) Serial.print('0');
    Serial.print(a[i], HEX);
  }
  Serial.println();
}

// Scan the bus and report what's there, so wiring problems show up as
// clear messages instead of a silent -127.
void scan() {
  sensor.begin();
  int n = sensor.getDeviceCount();
  Serial.printf("\nSensors found: %d\n", n);
  if (n == 0) {
    Serial.println("-> Check the yellow wire on GPIO 4 and the 4.7k resistor to 3V3.");
    return;
  }
  DeviceAddress a;
  if (sensor.getAddress(a, 0)) {
    Serial.print("Address: ");
    printAddress(a);
    if (a[0] != 0x28) Serial.println("-> Not a DS18B20 family code (expected 28).");
  }
  // Parasite power means the red wire isn't supplying power.
  Serial.printf("Power: %s\n", sensor.isParasitePowerMode() ? "parasite (check red -> 3V3!)" : "normal");
  sensor.setResolution(12);  // 0.0625 C steps, ~750 ms per reading
}

void setup() {
  Serial.begin(115200);
  delay(500);
  Serial.println("\n=== DS18B20 test ===");
  scan();
}

void loop() {
  // Repeat the bus report every 10 s, so it's there even if the Serial
  // Monitor was opened after the board booted.
  static int n = 0;
  if (++n % 10 == 0) scan();

  sensor.requestTemperatures();  // blocking is fine in this test sketch
  float t = sensor.getTempCByIndex(0);

  if (t == DEVICE_DISCONNECTED_C) {
    Serial.println("Temperature: -127 (no sensor answer). Loose yellow wire, wrong pin or missing resistor.");
    scan();  // keep re-scanning so you can fix the wiring live
  } else if (t == 85.0) {
    Serial.println("Temperature: 85 (power-on value). Check red -> 3V3 and black -> GND.");
  } else {
    Serial.printf("Temperature: %.2f C\n", t);
  }
  delay(1000);
}
