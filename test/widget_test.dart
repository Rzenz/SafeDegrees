import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tempsens_app/main.dart';

void main() {
  test('every sound the app plays exists in assets/sounds/', () {
    for (final s in Sounds.all) {
      expect(
        File('assets/$s').existsSync(),
        isTrue,
        reason: 'missing assets/$s',
      );
    }
  });

  test('formatTime matches the documented format', () {
    final ts = DateTime(2026, 10, 17, 10, 5, 23).millisecondsSinceEpoch;
    expect(formatTime(ts), 'Oct 17, 2026  10:05:23 AM');
    final noon = DateTime(2026, 10, 17, 12, 0, 0).millisecondsSinceEpoch;
    expect(formatClock(noon), '12:00:00 PM');
  });

  test('Reading parses /data JSON', () {
    final r = Reading.fromJson({
      'temperature': 31.2,
      'sensor': true,
      'status': 'NORMAL',
      'hot': 35.0,
      'cold': 20.0,
      'speaker': true,
      'boot': 123456,
      'events': 7,
    });
    expect(r.temperature, 31.2);
    expect(r.sensor, isTrue);
    expect(r.boot, 123456);
    expect(r.speaker, isTrue);
  });

  test('home-screen widget shows live, alarm, offline and no-probe states', () {
    Reading at(double t, String status, {bool sensor = true}) => Reading(
      temperature: t,
      sensor: sensor,
      status: status,
      hot: 35,
      cold: 20,
      speaker: false,
      boot: 1,
      events: 0,
    );
    final now = DateTime(2026, 10, 25, 14, 7);

    final live = widgetSnapshot(
      reading: at(29.94, 'NORMAL'),
      link: Link.live,
      demo: false,
      now: now,
    );
    expect(live.temp, '29.9°');
    expect(live.status, 'Normal');
    expect(live.tone, 'normal');
    expect(live.detail, 'Updated 2:07 PM');

    final hot = widgetSnapshot(
      reading: at(36.5, 'HOT'),
      link: Link.live,
      demo: true,
      now: now,
    );
    expect((hot.status, hot.tone), ('Too hot', 'hot'));
    expect(hot.detail, 'Demo data · 2:07 PM');

    // Offline keeps the last value but says it's stale.
    final offline = widgetSnapshot(
      reading: at(18.2, 'COLD'),
      link: Link.offline,
      demo: false,
      now: now,
    );
    expect((offline.temp, offline.status, offline.tone), (
      '18.2°',
      'Offline',
      'off',
    ));

    final noProbe = widgetSnapshot(
      reading: at(double.nan, 'NORMAL', sensor: false),
      link: Link.live,
      demo: false,
      now: now,
    );
    expect((noProbe.temp, noProbe.status), ('--°', 'No probe'));
  });

  test('Reading handles a missing probe (null temperature, sensor false)', () {
    final r = Reading.fromJson({
      'temperature': null,
      'sensor': false,
      'status': 'NORMAL',
      'hot': 35.0,
      'cold': 20.0,
      'speaker': false,
      'boot': 1,
      'events': 0,
    });
    expect(r.temperature.isNaN, isTrue);
    expect(r.sensor, isFalse);
  });

  test('TempEvent converts ago into a timestamp', () {
    final e = TempEvent.fromEsp(123456, {
      'id': 8,
      'status': 'HOT',
      'temp': 35.4,
      'ago': 12000,
    }, 100000);
    expect(e.ts, 88000);
    expect(e.espId, 8);
  });

  test('nextStatus matches the firmware evaluate() (0.5 °C hysteresis)', () {
    expect(nextStatus('NORMAL', 35.0, hot: 35, cold: 20), 'HOT');
    expect(nextStatus('HOT', 34.6, hot: 35, cold: 20), 'HOT');
    expect(nextStatus('HOT', 34.5, hot: 35, cold: 20), 'NORMAL');
    expect(nextStatus('NORMAL', 20.0, hot: 35, cold: 20), 'COLD');
    expect(nextStatus('COLD', 20.4, hot: 35, cold: 20), 'COLD');
    expect(nextStatus('COLD', 20.5, hot: 35, cold: 20), 'NORMAL');
  });

  testWidgets('Splash plays its intro once, then hands off', (tester) async {
    var done = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppColors.darkColors),
        home: SplashScreen(onIntroDone: () => done++, voice: false),
      ),
    );
    await tester.pump(); // _start() runs after the first frame
    expect(find.text('SafeDegrees'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(done, 0, reason: 'intro lasts as long as the welcome voice');
    await tester.pump(const Duration(milliseconds: 600));
    expect(done, 1);
  });

  test('welcome clip still matches the intro timeline', () {
    // The splash beats are measured from this clip; if it's swapped,
    // re-measure _Intro and Sounds.welcomeLength.
    final bytes = File('assets/${Sounds.welcome}').readAsBytesSync();
    final data = ByteData.sublistView(bytes);
    var pos = 12;
    int? rate, align, size;
    while (pos + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(pos, pos + 4));
      final len = data.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ') {
        rate = data.getUint32(pos + 12, Endian.little);
        align = data.getUint16(pos + 20, Endian.little);
      } else if (id == 'data') {
        size = len;
      }
      pos += 8 + len + (len.isOdd ? 1 : 0);
    }
    final seconds = size! / (rate! * align!);
    expect(seconds, closeTo(Sounds.welcomeLength, 0.05));
  });

  testWidgets('Ringing banner names the alarm and Stop calls back', (
    tester,
  ) async {
    var silenced = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppColors.darkColors),
        home: Scaffold(
          body: RingingBanner(status: 'HOT', onSilence: () => silenced++),
        ),
      ),
    );
    expect(find.text('Hot alarm is ringing'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    expect(silenced, 1);
  });

  testWidgets('EventTile shows the event', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppColors.darkColors),
        home: Scaffold(
          body: EventTile(
            event: TempEvent(
              boot: 1,
              espId: 1,
              status: 'HOT',
              temp: 35.4,
              ts: DateTime(2026, 10, 17, 10, 5, 23).millisecondsSinceEpoch,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Turned hot'), findsOneWidget);
    expect(find.text('35.4°'), findsOneWidget);
    expect(find.text('Oct 17, 2026  10:05:23 AM'), findsOneWidget);
  });

  testWidgets('light theme paints with the light palette', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppColors.lightColors),
        home: Scaffold(
          body: EventTile(
            event: TempEvent(
              boot: 1,
              espId: 1,
              status: 'HOT',
              temp: 35.4,
              ts: 0,
            ),
          ),
        ),
      ),
    );
    final temp = tester.widget<Text>(find.text('35.4°'));
    expect(temp.style?.color, AppColors.lightColors.hot);
  });

  test('light ↔ dark crossfade lands exactly on each palette', () {
    const d = AppColors.darkColors;
    const l = AppColors.lightColors;
    expect(d.lerp(l, 0).bg, d.bg);
    expect(d.lerp(l, 1).bg, l.bg);
    expect(d.lerp(l, 1).dark, isFalse);
    expect(d.lerp(l, 0.5).bg, Color.lerp(d.bg, l.bg, 0.5));
  });

  testWidgets('seven-segment display draws every reading character', (
    tester,
  ) async {
    for (final text in ['--°C', '-3.5°C', '27.6°C', '108.9°C']) {
      await tester.pumpWidget(
        Center(
          child: SegmentDisplay(
            text: text,
            height: 40,
            color: const Color(0xFF000000),
            ghost: const Color(0x11000000),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: text);
      // Width grows with the text, so nothing overlaps.
      final w = tester.getSize(find.byType(SegmentDisplay)).width;
      expect(w, greaterThan(text.length * 40 * 0.25));
    }
  });

  testWidgets('gauge and alarm banner fit a small phone without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(
      640,
      1136,
    ); // 320 × 568, iPhone SE (1st gen)
    addTearDown(tester.view.reset);
    const reading = Reading(
      temperature: 36.2,
      sensor: true,
      status: 'HOT',
      hot: 35,
      cold: 20,
      speaker: false,
      boot: 1,
      events: 1,
    );
    for (final colors in [AppColors.darkColors, AppColors.lightColors]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(colors),
          // Scrollable harness: test fonts render ~2x wider than real ones,
          // so only overflow *inside* the app's widgets should fail this.
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  RingingBanner(status: 'HOT', onSilence: () {}),
                  const Gauge3D(reading: reading, size: 260),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      final display = tester.widget<SegmentDisplay>(
        find.byType(SegmentDisplay),
      );
      expect(display.text, '36.2°C');
    }
  });
}
