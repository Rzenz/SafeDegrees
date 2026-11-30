// Home WiFi the ESP32 joins, so phones on the same WiFi reach it with internet.
//
// 1. Copy this file to wifi_secrets.h (same folder).
// 2. Fill in your network below.
//
// wifi_secrets.h is git-ignored, so your password never goes to GitHub.
// Without it the ESP32 still runs its own "TempAlarm" hotspot.
// ESP32 only supports 2.4 GHz networks.
#pragma once

#define HOME_WIFI_SSID "your-2.4GHz-wifi-name"
#define HOME_WIFI_PASS "your-wifi-password"
