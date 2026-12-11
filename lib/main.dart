import 'dart:async';
import 'dart:convert';
import 'dart:io' show InternetAddress, RawDatagramSocket, RawSocketEvent;
import 'dart:math' as math;
import 'dart:typed_data' show Int32List, Int64List;
import 'dart:ui' show ImageFilter;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart'
    show
        LicenseEntryWithLineBreaks,
        LicenseRegistry,
        TargetPlatform,
        ValueListenable,
        defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' hide Priority;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// ESP32 hotspot address. The phone must be on the "TempAlarm" WiFi.
const espUrl = 'http://192.168.4.1';

/// Boot id used for simulated events, so they can be wiped when demo mode ends.
const demoBoot = -1;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The OFL asks for the license to travel with the font.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Sora',
    ], await rootBundle.loadString('assets/fonts/Sora-OFL.txt'));
  });
  // Open the database before the first frame so the saved theme applies
  // from the first pixel (no light/dark flash).
  EventDb? db;
  var theme = ThemeMode.system;
  try {
    db = await EventDb.open();
    theme = themeModeFromName(await db.getSetting('theme'));
  } catch (e) {
    debugPrint('Database failed to open: $e');
  }
  runApp(SafeDegreesApp(db: db, initialTheme: theme));
}

ThemeMode themeModeFromName(String? name) => ThemeMode.values.firstWhere(
  (m) => m.name == name,
  orElse: () => ThemeMode.system,
);

// ─────────────────────────────── Design tokens ───────────────────────────────

/// Semantic colors for one brightness. It's a ThemeExtension that lerps, so
/// switching light ↔ dark crossfades every color instead of snapping.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.dark,
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.line,
    required this.track,
    required this.text,
    required this.textDim,
    required this.textFaint,
    required this.scrim,
    required this.hot,
    required this.cold,
    required this.normal,
    required this.bluetooth,
    required this.shadow,
    required this.highlight,
  });

  final bool dark;
  final Color bg;
  final Color surface;
  final Color surfaceHigh;
  final Color line;
  final Color track;
  final Color text;
  final Color textDim;
  final Color textFaint;
  final Color scrim;

  // Every accent stands for something: a temperature status or the
  // Bluetooth link. Nothing is colored just to be colorful.
  final Color hot;
  final Color cold;
  final Color normal;
  final Color bluetooth;

  /// Tint of 3D shadows (black at night, blue-grey by day).
  final Color shadow;

  /// Specular highlight on raised surfaces.
  final Color highlight;

  static const darkColors = AppColors(
    dark: true,
    bg: Color(0xFF0A0B0D),
    surface: Color(0xFF131518),
    surfaceHigh: Color(0xFF1C1F23),
    line: Color(0x14FFFFFF),
    track: Color(0x0FFFFFFF),
    text: Color(0xFFF2F3F5),
    textDim: Color(0xB8F2F3F5),
    textFaint: Color(0x8CF2F3F5),
    scrim: Color(0x99000000),
    hot: Color(0xFFFF6B4A),
    cold: Color(0xFF6CC4FF),
    normal: Color(0xFF4ADE9B),
    bluetooth: Color(0xFF5B9DFF),
    shadow: Color(0xFF000000),
    highlight: Color(0xFFFFFFFF),
  );

  /// Status colors are deeper here so text stays above 4.5:1 on white.
  static const lightColors = AppColors(
    dark: false,
    bg: Color(0xFFF2F4F7),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFE9ECF1),
    line: Color(0x17101418),
    track: Color(0x12101418),
    text: Color(0xFF101418),
    textDim: Color(0xC7101418),
    textFaint: Color(0x9E101418),
    scrim: Color(0x66101418),
    hot: Color(0xFFC93F22),
    cold: Color(0xFF1A72BF),
    normal: Color(0xFF0B7F52),
    bluetooth: Color(0xFF2F66E0),
    shadow: Color(0xFF34435C),
    highlight: Color(0xFFFFFFFF),
  );

  Color status(String s) => switch (s) {
    'HOT' => hot,
    'COLD' => cold,
    _ => normal,
  };

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      dark: t < 0.5 ? dark : other.dark,
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surfaceHigh: l(surfaceHigh, other.surfaceHigh),
      line: l(line, other.line),
      track: l(track, other.track),
      text: l(text, other.text),
      textDim: l(textDim, other.textDim),
      textFaint: l(textFaint, other.textFaint),
      scrim: l(scrim, other.scrim),
      hot: l(hot, other.hot),
      cold: l(cold, other.cold),
      normal: l(normal, other.normal),
      bluetooth: l(bluetooth, other.bluetooth),
      shadow: l(shadow, other.shadow),
      highlight: l(highlight, other.highlight),
    );
  }
}

extension AppThemeX on BuildContext {
  AppColors get c => Theme.of(this).extension<AppColors>()!;
  AppTextStyles get t => AppTextStyles(c);
}

abstract final class Motion {
  static const press = Duration(milliseconds: 120);
  static const quick = Duration(milliseconds: 200);
  static const state = Duration(milliseconds: 260);
  static const enter = Duration(milliseconds: 450);
  static const data = Duration(milliseconds: 600);

  /// Slightly longer than [data], so a follower trails what it follows.
  static const trail = Duration(milliseconds: 900);
  static const stagger = Duration(milliseconds: 40);

  /// Light ↔ dark crossfade.
  static const theme = Duration(milliseconds: 450);

  /// Strong ease-out for anything arriving.
  static const out = Cubic(0.23, 1, 0.32, 1);

  /// Ease-in-out for things moving on screen.
  static const inOut = Cubic(0.77, 0, 0.175, 1);

  /// M3 emphasized accelerate, for exits.
  static const exit = Cubic(0.3, 0, 0.8, 0.15);
}

/// Voice-overs in assets/sounds/ (paths relative to assets/, as AssetSource wants).
abstract final class Sounds {
  /// Looped by the phone buzzer while HOT / COLD.
  static const hot = 'sounds/alarm_hothot.wav';
  static const cold = 'sounds/alarm_coldcold.wav';

  /// Played once: on app launch, and when the temperature returns to NORMAL.
  static const welcome = 'sounds/alarm_welcometosafedegrees.wav';
  static const backToNormal = 'sounds/alarm_temperatureisbacktonormal.wav';

  /// iOS only: silence looped so iOS keeps the app (and the alarm) running
  /// in the background. See [BackgroundAlerts].
  static const keepAlive = 'sounds/keepalive_silence.wav';

  static const all = [hot, cold, welcome, backToNormal, keepAlive];

  /// Length of [welcome] in seconds; the splash timeline is built on it.
  static const welcomeLength = 1.98;
}

/// One-shot voice cues. A single player, so a new cue replaces one still
/// playing instead of talking over it.
abstract final class Cues {
  static final _player = AudioPlayer();

  static Future<void> play(String asset) async {
    try {
      await _player.stop();
      await _player.play(AssetSource(asset));
    } catch (e) {
      debugPrint('Cue $asset failed: $e');
    }
  }

  /// Loads [asset] without playing it, so [resume] can start it instantly.
  static Future<bool> prepare(String asset) async {
    try {
      await _player.stop();
      await _player.setSource(AssetSource(asset));
      return true;
    } catch (e) {
      debugPrint('Cue $asset failed: $e');
      return false;
    }
  }

  static Future<void> resume() async {
    try {
      await _player.resume();
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }
}

/// Type geometry. Sora (bundled) carries the brand: wordmark, titles and
/// numbers; body text stays on the system font. Colors come from
/// [AppTextStyles] so they follow the theme.
abstract final class AppText {
  static const _brand = 'Sora';
  static const _tabular = [FontFeature.tabularFigures()];

  static const hero = TextStyle(
    fontFamily: _brand,
    fontSize: 68,
    fontWeight: FontWeight.w300,
    fontVariations: [FontVariation.weight(300)],
    letterSpacing: -2,
    height: 1,
    fontFeatures: _tabular,
  );

  /// Wordmark and large page titles.
  static const display = TextStyle(
    fontFamily: _brand,
    fontSize: 32,
    fontWeight: FontWeight.w600,
    fontVariations: [FontVariation.weight(600)],
    letterSpacing: -1,
  );
  static const title = TextStyle(
    fontFamily: _brand,
    fontSize: 24,
    fontWeight: FontWeight.w600,
    fontVariations: [FontVariation.weight(600)],
    letterSpacing: -0.6,
  );
  static const value = TextStyle(
    fontFamily: _brand,
    fontSize: 24,
    fontWeight: FontWeight.w500,
    fontVariations: [FontVariation.weight(500)],
    letterSpacing: -0.6,
    fontFeatures: _tabular,
  );
  static const body = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );
  static const label = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
  );
  static const caption = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    fontFeatures: _tabular,
  );
}

/// [AppText] with the current theme's colors.
class AppTextStyles {
  AppTextStyles(AppColors c)
    : hero = AppText.hero.copyWith(color: c.text),
      display = AppText.display.copyWith(color: c.text),
      title = AppText.title.copyWith(color: c.text),
      value = AppText.value.copyWith(color: c.text),
      body = AppText.body.copyWith(color: c.textDim),
      label = AppText.label.copyWith(color: c.text),
      caption = AppText.caption.copyWith(color: c.textFaint);

  final TextStyle hero;
  final TextStyle display;
  final TextStyle title;
  final TextStyle value;
  final TextStyle body;
  final TextStyle label;
  final TextStyle caption;
}

const _pagePadding = 20.0;
const _gap = 12.0;
const _cardRadius = 24.0;

SystemUiOverlayStyle overlayStyle(AppColors c) =>
    (c.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: c.bg,
      systemNavigationBarIconBrightness: c.dark
          ? Brightness.light
          : Brightness.dark,
    );

ThemeData buildTheme(AppColors c) {
  final scheme = ColorScheme(
    brightness: c.dark ? Brightness.dark : Brightness.light,
    primary: c.text,
    onPrimary: c.bg,
    secondary: c.normal,
    onSecondary: c.bg,
    error: c.hot,
    onError: c.bg,
    surface: c.bg,
    onSurface: c.text,
    onSurfaceVariant: c.textDim,
    surfaceContainerLow: c.surface,
    surfaceContainer: c.surface,
    surfaceContainerHigh: c.surfaceHigh,
    surfaceContainerHighest: c.surfaceHigh,
    outline: c.line,
    outlineVariant: c.line,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: scheme.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    extensions: [c],
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    dividerColor: c.line,
    // Used by the large page titles and the collapsed app bar titles.
    textTheme: TextTheme(
      headlineMedium: AppText.display.copyWith(color: c.text),
      titleLarge: AppText.label.copyWith(color: c.text),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.text,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      systemOverlayStyle: overlayStyle(c),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: c.textFaint,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(_cardRadius)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.dark ? c.surfaceHigh : c.text,
      contentTextStyle: TextStyle(fontSize: 15, color: c.dark ? c.text : c.bg),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        textStyle: AppText.label,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 6,
      activeTrackColor: c.normal,
      inactiveTrackColor: c.track,
      thumbColor: c.dark ? c.text : c.surface,
      overlayColor: c.line,
      rangeThumbShape: const RoundRangeSliderThumbShape(
        enabledThumbRadius: 12,
        elevation: 3,
      ),
    ),
  );
}

// ─────────────────────────────── Shared helpers ──────────────────────────────

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _two(int n) => n.toString().padLeft(2, '0');

/// "10:05:23 AM"
String formatClock(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${_two(d.minute)}:${_two(d.second)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "Oct 17, 2026  10:05:23 AM"
String formatTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return '${_months[d.month - 1]} ${d.day}, ${d.year}  ${formatClock(ts)}';
}

/// "Today", "Yesterday", "Wed, Oct 15" (year added when it isn't this year).
String formatDay(DateTime d, DateTime now) {
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  final base = '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';
  return d.year == now.year ? base : '$base, ${d.year}';
}

Color statusColor(AppColors c, String status) => c.status(status);

IconData statusIcon(String status) => switch (status) {
  'HOT' => Icons.local_fire_department_rounded,
  'COLD' => Icons.ac_unit_rounded,
  _ => Icons.check_rounded,
};

String statusLabel(String status) => switch (status) {
  'HOT' => 'Hot',
  'COLD' => 'Cold',
  _ => 'Normal',
};

String eventTitle(String status) => switch (status) {
  'HOT' => 'Turned hot',
  'COLD' => 'Turned cold',
  _ => 'Back to normal',
};

String _deg(double v) => '${v.toStringAsFixed(1)}°';

/// Same status rules as the firmware, including the 0.5 °C hysteresis.
String nextStatus(
  String current,
  double t, {
  required double hot,
  required double cold,
}) {
  const h = 0.5;
  return switch (current) {
    'HOT' when t > hot - h => 'HOT',
    'COLD' when t < cold + h => 'COLD',
    _ when t >= hot => 'HOT',
    _ when t <= cold => 'COLD',
    _ => 'NORMAL',
  };
}

// ─────────────────────────────────── Models ──────────────────────────────────

class Reading {
  const Reading({
    required this.temperature,
    required this.sensor,
    required this.status,
    required this.hot,
    required this.cold,
    required this.speaker,
    this.speakerName = '',
    required this.boot,
    required this.events,
  });

  factory Reading.fromJson(Map<String, dynamic> j) => Reading(
    // null before the probe's first valid reading
    temperature: (j['temperature'] as num?)?.toDouble() ?? double.nan,
    sensor: j['sensor'] as bool? ?? true,
    status: j['status'] as String? ?? 'NORMAL',
    hot: (j['hot'] as num).toDouble(),
    cold: (j['cold'] as num).toDouble(),
    speaker: j['speaker'] as bool? ?? false,
    speakerName: j['speakerName'] as String? ?? '',
    boot: (j['boot'] as num).toInt(),
    events: (j['events'] as num?)?.toInt() ?? 0,
  );

  final double temperature;

  /// False when the DS18B20 is missing or giving bad readings (-127 / 85).
  final bool sensor;
  final String status;
  final double hot;
  final double cold;
  final bool speaker;

  /// Saved speaker the ESP32 connects to; empty if none has been picked.
  final String speakerName;
  final int boot;
  final int events;
}

/// A Bluetooth device found by the ESP32's scan.
class BtDevice {
  const BtDevice({required this.name, required this.addr, required this.rssi});

  factory BtDevice.fromJson(Map<String, dynamic> j) => BtDevice(
    name: j['name'] as String? ?? '',
    addr: j['addr'] as String,
    rssi: (j['rssi'] as num?)?.toInt() ?? -100,
  );

  final String name;
  final String addr;
  final int rssi;
}

typedef SpeakerScan = ({bool scanning, List<BtDevice> devices});

class TempEvent {
  const TempEvent({
    this.id,
    required this.boot,
    required this.espId,
    required this.status,
    required this.temp,
    required this.ts,
  });

  /// Converts the ESP32's `ago` (ms) into a real timestamp: `now - ago`.
  factory TempEvent.fromEsp(int boot, Map<String, dynamic> j, int now) =>
      TempEvent(
        boot: boot,
        espId: (j['id'] as num).toInt(),
        status: j['status'] as String,
        temp: (j['temp'] as num).toDouble(),
        ts: now - (j['ago'] as num).toInt(),
      );

  factory TempEvent.fromRow(Map<String, Object?> r) => TempEvent(
    id: r['id'] as int,
    boot: r['boot'] as int,
    espId: r['esp_id'] as int,
    status: r['status'] as String,
    temp: (r['temp'] as num).toDouble(),
    ts: r['ts'] as int,
  );

  final int? id;
  final int boot;
  final int espId;
  final String status;
  final double temp;
  final int ts;

  Map<String, Object?> toRow() => {
    'boot': boot,
    'esp_id': espId,
    'status': status,
    'temp': temp,
    'ts': ts,
  };
}

// ────────────────────────────────── Database ─────────────────────────────────

class EventDb {
  EventDb(this._db);

  final Database _db;

  static Future<EventDb> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'temp_alarm.db'),
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE events(
            id      INTEGER PRIMARY KEY AUTOINCREMENT,
            boot    INTEGER NOT NULL,
            esp_id  INTEGER NOT NULL,
            status  TEXT    NOT NULL,
            temp    REAL    NOT NULL,
            ts      INTEGER NOT NULL,
            UNIQUE(boot, esp_id)
          )''');
        // Last synced ESP32 event id per boot. Kept separately so deleting
        // history doesn't re-import the events still in the ESP32's buffer.
        await db.execute('''
          CREATE TABLE sync(
            boot    INTEGER PRIMARY KEY,
            last_id INTEGER NOT NULL
          )''');
      },
      // Key/value app settings (theme). IF NOT EXISTS so older installs get it too.
      onOpen: (db) => db.execute(
        'CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      ),
    );
    return EventDb(db);
  }

  Future<String?> getSetting(String key) async {
    final rows = await _db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setSetting(String key, String value) => _db.insert('settings', {
    'key': key,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<int> lastId(int boot) async {
    final rows = await _db.query(
      'sync',
      columns: ['last_id'],
      where: 'boot = ?',
      whereArgs: [boot],
    );
    return rows.isEmpty ? 0 : rows.first['last_id'] as int;
  }

  Future<void> insert(int boot, List<TempEvent> events) =>
      _db.transaction((txn) async {
        final batch = txn.batch();
        var last = 0;
        for (final e in events) {
          batch.insert(
            'events',
            e.toRow(),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          last = math.max(last, e.espId);
        }
        batch.insert('sync', {
          'boot': boot,
          'last_id': last,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await batch.commit(noResult: true);
      });

  Future<List<TempEvent>> list({String? status, int? limit}) async {
    final rows = await _db.query(
      'events',
      where: status == null ? null : 'status = ?',
      whereArgs: status == null ? null : [status],
      orderBy: 'ts DESC, id DESC',
      limit: limit,
    );
    return rows.map(TempEvent.fromRow).toList();
  }

  Future<Map<String, int>> counts() async {
    final rows = await _db.rawQuery(
      'SELECT status, COUNT(*) AS n FROM events GROUP BY status',
    );
    return {for (final r in rows) r['status'] as String: r['n'] as int};
  }

  /// Deletes all events, or only one boot's events and sync cursor.
  Future<void> clear({int? boot}) async {
    if (boot == null) {
      await _db.delete('events');
      return;
    }
    await _db.delete('events', where: 'boot = ?', whereArgs: [boot]);
    await _db.delete('sync', where: 'boot = ?', whereArgs: [boot]);
  }
}

// ───────────────────────────────── Data sources ──────────────────────────────

typedef EventBatch = ({int boot, List<TempEvent> events});

abstract interface class SensorSource {
  Future<Reading> data();
  Future<EventBatch> events(int since);
  Future<Reading> setThresholds({required double hot, required double cold});
  Future<String> test(String v);

  /// Starts a Bluetooth scan on the ESP32; results come from [speakers].
  Future<void> scanSpeakers();
  Future<SpeakerScan> speakers();
  Future<void> connectSpeaker(BtDevice d);
  Future<void> forgetSpeaker();
  void close();
}

/// Talks to the real ESP32, on the home WiFi or its TempAlarm hotspot.
/// On the home WiFi the router hands out its address and can change it, so
/// when a request fails the source looks for it again ([_discover]) and
/// remembers whatever answered.
class HttpSource implements SensorSource {
  HttpSource({this.base, this.onFound});

  /// e.g. `http://192.168.101.23`; null until the ESP32 has been found.
  String? base;

  /// Called when the ESP32 turns up at a new address (to save it).
  final void Function(String url)? onFound;

  static const mdnsUrl = 'http://tempalarm.local';
  static const cloudUrl = 'https://safedegrees.onrender.com';
  static const discoveryPort = 4210;

  final _client = http.Client();
  Future<String?>? _search;
  DateTime _lastSearch = DateTime(0);

  Future<String> _fetch(String url, String path) async {
    final timeout = url.startsWith('https://')
        ? const Duration(seconds: 10)
        : const Duration(seconds: 3);
    final res = await _client.get(Uri.parse('$url$path')).timeout(timeout);
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    return res.body;
  }

  Future<String> _get(String path) async {
    final known = base;
    if (known != null) {
      try {
        return await _fetch(known, path);
      } catch (_) {
        // Look again below: the router gave it a new address, or the phone
        // moved between the home WiFi and the TempAlarm hotspot.
      }
    }
    final found = await _find();
    if (found == null) throw Exception('Sensor not found');
    return _fetch(found, path);
  }

  /// One search at a time, and at most every 4 s, so a dead network doesn't
  /// turn every 2-second poll into a full search.
  Future<String?> _find() {
    final running = _search;
    if (running != null) return running;
    if (DateTime.now().difference(_lastSearch) < const Duration(seconds: 4)) {
      return Future.value(null);
    }
    _lastSearch = DateTime.now();
    return _search = _discover().whenComplete(() => _search = null);
  }

  /// Asks every way at once; the first address whose /data answers wins:
  /// the last one that worked, `tempalarm.local` (mDNS: iPhone, Mac, newer
  /// Android), the reply to a UDP broadcast (Android), and the hotspot.
  Future<String?> _discover() async {
    final found = Completer<String?>();
    final tried = <String>{};
    var pending = 0;
    var broadcastDone = false;
    void settle() {
      if (pending == 0 && broadcastDone && !found.isCompleted) {
        found.complete(null);
      }
    }

    void probe(String url, {bool requireOnline = false}) {
      if (!tried.add(url)) return;
      pending++;
      _fetch(url, '/data')
          .then((body) {
            if (!found.isCompleted &&
                body.contains('"temperature"') &&
                (!requireOnline || body.contains('"online":true'))) {
              found.complete(url);
            }
          }, onError: (_) {})
          .whenComplete(() {
            pending--;
            settle();
          });
    }

    for (final url in [?base, mdnsUrl, espUrl]) {
      probe(url);
    }
    probe(cloudUrl, requireOnline: true);
    unawaited(
      _broadcast().then((ip) {
        broadcastDone = true;
        if (ip != null) probe('http://$ip');
        settle();
      }),
    );
    final url = await found.future;
    if (url != null && url != base) {
      base = url;
      onFound?.call(url);
    }
    return url;
  }

  /// Broadcasts "SAFEDEGREES?" on the local network; the ESP32 replies, and
  /// the reply's sender is its address.
  Future<String?> _broadcast() async {
    RawDatagramSocket? s;
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      s
        ..broadcastEnabled = true
        ..writeEventsEnabled = false;
      s.send(
        utf8.encode('SAFEDEGREES?'),
        InternetAddress('255.255.255.255'),
        discoveryPort,
      );
      await for (final e in s.timeout(
        const Duration(milliseconds: 1500),
        onTimeout: (sink) => sink.close(),
      )) {
        if (e != RawSocketEvent.read) continue;
        final d = s.receive();
        if (d != null &&
            utf8.decode(d.data, allowMalformed: true) == 'SAFEDEGREES') {
          return d.address.address;
        }
      }
    } catch (_) {
      // iPhones need a special Apple entitlement to broadcast; mDNS
      // (tempalarm.local) finds the sensor there instead.
    } finally {
      s?.close();
    }
    return null;
  }

  @override
  Future<Reading> data() async {
    final j = jsonDecode(await _get('/data')) as Map<String, dynamic>;
    if (j['online'] == false) throw Exception('ESP32 offline');
    return Reading.fromJson(j);
  }

  @override
  Future<EventBatch> events(int since) async {
    final j =
        jsonDecode(await _get('/events?since=$since')) as Map<String, dynamic>;
    final boot = (j['boot'] as num).toInt();
    final now = DateTime.now().millisecondsSinceEpoch;
    return (
      boot: boot,
      events: [
        for (final e in j['events'] as List)
          TempEvent.fromEsp(boot, e as Map<String, dynamic>, now),
      ],
    );
  }

  @override
  Future<Reading> setThresholds({
    required double hot,
    required double cold,
  }) async => Reading.fromJson(
    jsonDecode(
          await _get(
            '/set?hot=${hot.toStringAsFixed(1)}&cold=${cold.toStringAsFixed(1)}',
          ),
        )
        as Map<String, dynamic>,
  );

  @override
  Future<String> test(String v) async =>
      (await _get('/test?v=$v')).replaceAll('"', '').trim();

  @override
  Future<void> scanSpeakers() => _get('/bt/scan');

  @override
  Future<SpeakerScan> speakers() async {
    final j = jsonDecode(await _get('/bt/devices')) as Map<String, dynamic>;
    return (
      scanning: j['scanning'] as bool? ?? false,
      devices: [
        for (final d in j['devices'] as List? ?? const [])
          BtDevice.fromJson(d as Map<String, dynamic>),
      ],
    );
  }

  @override
  Future<void> connectSpeaker(BtDevice d) => _get(
    Uri(
      path: '/bt/connect',
      queryParameters: {'addr': d.addr, 'name': d.name},
    ).toString(),
  );

  @override
  Future<void> forgetSpeaker() => _get('/bt/forget');

  @override
  void close() => _client.close();
}

/// Simulated sensor for previewing the app without hardware. Swings between
/// about 18 °C and 37 °C every 90 s so both alarms fire.
class DemoSource implements SensorSource {
  final _start = DateTime.now();
  final _rng = math.Random();
  final _log = <TempEvent>[];
  double _hot = 35;
  double _cold = 20;
  String _status = 'NORMAL';

  static const _nearby = [
    BtDevice(name: 'Living room speaker', addr: 'demo:01', rssi: -52),
    BtDevice(name: 'Portable speaker', addr: 'demo:02', rssi: -61),
    BtDevice(name: 'Kitchen soundbar', addr: 'demo:03', rssi: -70),
    BtDevice(name: 'Desk headphones', addr: 'demo:04', rssi: -81),
  ];
  bool _speaker = false;
  String _speakerName = '';
  DateTime? _scanAt;
  BtDevice? _pairing;
  DateTime? _pairedAt;

  @override
  Future<Reading> data() async {
    final pairing = _pairing;
    if (pairing != null && DateTime.now().isAfter(_pairedAt!)) {
      _speaker = true;
      _speakerName = pairing.name;
      _pairing = null;
    }
    final t = DateTime.now().difference(_start).inMilliseconds / 1000;
    final temp =
        27.5 +
        9.5 * math.sin(t * 2 * math.pi / 90) +
        (_rng.nextDouble() - 0.5) * 0.3;
    final next = nextStatus(_status, temp, hot: _hot, cold: _cold);
    if (next != _status) {
      _status = next;
      _log.add(
        TempEvent(
          boot: demoBoot,
          espId: _log.length + 1,
          status: next,
          temp: temp,
          ts: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    return Reading(
      temperature: temp,
      sensor: true,
      status: _status,
      hot: _hot,
      cold: _cold,
      speaker: _speaker,
      speakerName: _speakerName,
      boot: demoBoot,
      events: _log.length,
    );
  }

  @override
  Future<EventBatch> events(int since) async =>
      (boot: demoBoot, events: _log.where((e) => e.espId > since).toList());

  @override
  Future<Reading> setThresholds({required double hot, required double cold}) {
    _hot = hot;
    _cold = cold;
    return data();
  }

  @override
  Future<String> test(String v) async =>
      _speaker ? 'playing' : 'speaker not connected';

  @override
  Future<void> scanSpeakers() async => _scanAt = DateTime.now();

  /// Reveals one device every ~0.9 s, like a real scan filling in.
  @override
  Future<SpeakerScan> speakers() async {
    final ms = DateTime.now().difference(_scanAt ?? DateTime(0)).inMilliseconds;
    final shown = math.min(ms ~/ 900, _nearby.length);
    return (scanning: ms < 4500, devices: _nearby.take(shown).toList());
  }

  @override
  Future<void> connectSpeaker(BtDevice d) async {
    _speaker = false;
    _pairing = d;
    _pairedAt = DateTime.now().add(const Duration(seconds: 2));
  }

  @override
  Future<void> forgetSpeaker() async {
    _speaker = false;
    _speakerName = '';
    _pairing = null;
  }

  @override
  void close() {}
}

// ────────────────────────────────── Monitor ──────────────────────────────────

enum Link { connecting, live, offline }

/// Polls the sensor, keeps the live state and syncs events into SQLite.
class Monitor extends ChangeNotifier {
  Monitor(this.db, {bool demo = false}) : _startDemo = demo;

  static const maxSamples = 60;
  static const pollEvery = Duration(milliseconds: 50);

  final EventDb db;
  final bool _startDemo;
  late SensorSource _source = _startDemo ? DemoSource() : _http();

  /// Where the ESP32 last answered. Saved, so the next launch finds it at once.
  String? sensorUrl;

  HttpSource _http() => HttpSource(
    base: sensorUrl,
    onFound: (url) {
      sensorUrl = url;
      db.setSetting('sensor_url', url);
      notifyListeners();
    },
  );

  /// The address the app is using right now, e.g. `192.168.101.23`.
  String? get sensorHost => switch (_source) {
    HttpSource(:final base?) => Uri.parse(base).host,
    _ => null,
  };

  Link link = Link.connecting;
  Reading? reading;
  List<TempEvent> recent = const [];

  /// Increments each time the database changes, so pages know to reload.
  int dbVersion = 0;

  /// Increments with every new chart sample, to drive the chart animation.
  int sampleTick = 0;

  final _samples = <double>[];
  final _changes = StreamController<Reading>.broadcast();
  Timer? _timer;
  bool _busy = false;
  int _fails = 0;
  String? _lastStatus;

  /// Speaker the ESP32 is currently trying to connect to.
  BtDevice? pendingSpeaker;
  DateTime? _pendingAt;

  /// Set when a connect attempt times out; shown in the speaker sheet.
  String? speakerError;
  static const _connectTimeout = Duration(seconds: 20);

  bool get demo => _source is DemoSource;
  List<double> get samples => List.unmodifiable(_samples);

  /// Fires on every status change (to HOT, COLD or back to NORMAL) after the
  /// first reading, so opening the app mid-alarm doesn't count as a change.
  Stream<Reading> get statusChanges => _changes.stream;

  Future<void> start() async {
    await db.clear(boot: demoBoot);
    sensorUrl = await db.getSetting('sensor_url');
    if (_source case HttpSource s) s.base ??= sensorUrl;
    recent = await db.list(limit: 5);
    notifyListeners();
    _timer = Timer.periodic(pollEvery, (_) => _tick());
    await _tick();
  }

  Future<void> refresh() => _tick();

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    final source = _source;
    try {
      final r = await source.data();
      if (!identical(source, _source)) return;
      _fails = 0;
      link = Link.live;
      final prev = _lastStatus;
      _lastStatus = r.status;
      reading = r;
      _checkPendingSpeaker(r);
      // While the probe is missing the ESP32 repeats its last value; don't chart it.
      if (r.sensor && !r.temperature.isNaN) {
        _samples.add(r.temperature);
        if (_samples.length > maxSamples) _samples.removeAt(0);
        sampleTick++;
      }
      if (prev != null && prev != r.status) _changes.add(r);
      await _sync(source, r.boot);
    } catch (_) {
      if (!identical(source, _source)) return;
      _fails++;
      if (_fails >= 2 || reading == null) link = Link.offline;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _sync(SensorSource source, int boot) async {
    final batch = await source.events(await db.lastId(boot));
    if (batch.events.isEmpty) return;
    await db.insert(batch.boot, batch.events);
    recent = await db.list(limit: 5);
    dbVersion++;
  }

  void _checkPendingSpeaker(Reading r) {
    final pending = pendingSpeaker;
    if (pending == null) return;
    if (r.speaker && r.speakerName == pending.name) {
      pendingSpeaker = null;
      HapticFeedback.mediumImpact();
    } else if (DateTime.now().difference(_pendingAt!) > _connectTimeout) {
      pendingSpeaker = null;
      speakerError =
          "Couldn't connect to ${pending.name}. Make sure it's on "
          'and in pairing mode, then try again.';
    }
  }

  Future<void> scanSpeakers() => _source.scanSpeakers();

  Future<SpeakerScan> speakers() => _source.speakers();

  Future<void> connectSpeaker(BtDevice d) async {
    speakerError = null;
    pendingSpeaker = d;
    _pendingAt = DateTime.now();
    notifyListeners();
    try {
      await _source.connectSpeaker(d);
    } catch (_) {
      pendingSpeaker = null;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> forgetSpeaker() async {
    await _source.forgetSpeaker();
    pendingSpeaker = null;
    speakerError = null;
    notifyListeners();
    unawaited(_tick());
  }

  Future<void> setDemo(bool on) async {
    if (on == demo) return;
    _source.close();
    _source = on ? DemoSource() : _http();
    reading = null;
    _samples.clear();
    _lastStatus = null;
    _fails = 0;
    pendingSpeaker = null;
    speakerError = null;
    link = Link.connecting;
    if (!on) {
      await db.clear(boot: demoBoot);
      recent = await db.list(limit: 5);
      dbVersion++;
    }
    notifyListeners();
    unawaited(_tick());
  }

  Future<void> setThresholds({
    required double hot,
    required double cold,
  }) async {
    reading = await _source.setThresholds(hot: hot, cold: cold);
    notifyListeners();
  }

  Future<String> testVoice(String v) => _source.test(v);

  Future<void> clearHistory() async {
    await db.clear();
    recent = const [];
    dbVersion++;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _changes.close();
    _source.close();
    super.dispose();
  }
}

// ───────────────────────────── Background alerts ─────────────────────────────

/// Native pieces Flutter can't do alone (MainActivity.kt / AppDelegate.swift):
/// the Android service that keeps the app alive in Recents, the "alarms are
/// off" warning when it's closed, and the Android home-screen widget.
abstract final class Native {
  static const _channel = MethodChannel('safedegrees/background');

  static Future<T?> _call<T>(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      // Missing in tests and on platforms without the native side.
      debugPrint('Native $method failed: $e');
      return null;
    }
  }

  static Future<bool> startService(String text) async =>
      await _call<bool>('start', {'text': text}) ?? false;
  static Future<void> updateService(String text) =>
      _call<void>('update', {'text': text});
  static Future<void> stopService() => _call<void>('stop');

  /// iOS: post the "alarms are off" warning if the app gets closed.
  static Future<void> setCloseWarning(bool on) =>
      _call<void>('setCloseWarning', {'on': on});

  static Future<void> pushWidget(WidgetSnapshot s) => _call<void>('widget', {
    'temp': s.temp,
    'status': s.status,
    'tone': s.tone,
    'detail': s.detail,
  });
  static Future<int> widgetCount() async =>
      await _call<int>('widgetCount') ?? 0;
  static Future<bool> canPinWidget() async =>
      await _call<bool>('canPinWidget') ?? false;
  static Future<bool> pinWidget() async =>
      await _call<bool>('pinWidget') ?? false;

  /// Android Back on Home: go to the background instead of closing, so the
  /// alarms keep working.
  static Future<void> moveToBack() async {
    if (await _call<bool>('moveToBack') == null) await SystemNavigator.pop();
  }
}

/// What the home-screen widget shows. [tone] picks the color:
/// `hot`, `cold`, `normal` or `off`.
typedef WidgetSnapshot = ({
  String temp,
  String status,
  String tone,
  String detail,
});

WidgetSnapshot widgetSnapshot({
  required Reading? reading,
  required Link link,
  required bool demo,
  required DateTime now,
}) {
  final r = reading;
  if (link == Link.offline || r == null) {
    return (
      temp: r != null && r.sensor && !r.temperature.isNaN
          ? '${r.temperature.toStringAsFixed(1)}°'
          : '--°',
      status: link == Link.connecting ? 'Connecting…' : 'Offline',
      tone: 'off',
      detail: link == Link.connecting
          ? 'Looking for your sensor'
          : "Can't reach the sensor",
    );
  }
  if (!r.sensor || r.temperature.isNaN) {
    return (
      temp: '--°',
      status: 'No probe',
      tone: 'off',
      detail: 'Check the probe wiring',
    );
  }
  final h = now.hour % 12 == 0 ? 12 : now.hour % 12;
  final clock = '$h:${_two(now.minute)} ${now.hour < 12 ? 'AM' : 'PM'}';
  return (
    temp: '${r.temperature.toStringAsFixed(1)}°',
    status: switch (r.status) {
      'HOT' => 'Too hot',
      'COLD' => 'Too cold',
      _ => 'Normal',
    },
    tone: r.status.toLowerCase(),
    detail: demo ? 'Demo data · $clock' : 'Updated $clock',
  );
}

/// Keeps the alarm working while SafeDegrees is in the background (in
/// Recents / the app switcher, not closed):
///
/// * Android: a foreground service keeps the process, and so the [Monitor]
///   and the phone buzzer, running. Its notification shows the live reading.
/// * iOS: a silent looping clip keeps the app running (background audio mode),
///   since iOS has no foreground services.
///
/// While the app is in the background, a change to HOT / COLD also posts an
/// alarm notification (vibrating, with a Stop action). Closing the app ends
/// all of it, so the native side posts a warning that the alarms are off.
class BackgroundAlerts {
  BackgroundAlerts(this.monitor, this.db);

  final Monitor monitor;
  final EventDb db;

  /// User setting, saved as `background_alerts`.
  final enabled = ValueNotifier(true);

  /// Whether the phone lets the app post notifications; null until checked.
  final allowed = ValueNotifier<bool?>(null);

  /// Android: widgets placed on the home screen.
  final widgets = ValueNotifier(0);
  bool canPinWidget = false;

  static bool get android => defaultTargetPlatform == TargetPlatform.android;
  static bool get ios => defaultTargetPlatform == TargetPlatform.iOS;

  /// Home-screen widgets are Android only: iOS widgets can't refresh every
  /// 2 s and need an App Group (paid developer account).
  static bool get widgetSupported => android;

  static const _alarmId = 1;
  static const _normalId = 2;
  static const _alarmCategory = 'alarm';
  static const _stopAction = 'stop';

  final _notes = FlutterLocalNotificationsPlugin();
  final _keepAlive = AudioPlayer();
  final _stops = StreamController<void>.broadcast();
  AppLifecycleListener? _life;
  StreamSubscription<Reading>? _sub;
  bool _foreground = true;
  bool _asked = false;
  WidgetSnapshot? _lastWidget;
  String? _lastOngoing;

  /// The notification's Stop action; Home silences the buzzer.
  Stream<void> get stopRequests => _stops.stream;

  Future<void> start() async {
    enabled.value = await db.getSetting('background_alerts') != 'off';
    try {
      await _notes.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('ic_stat_safedegrees'),
          iOS: DarwinInitializationSettings(
            // Asked from Home, once it's on screen (see [askOnce]).
            requestAlertPermission: false,
            requestSoundPermission: false,
            requestBadgePermission: false,
            notificationCategories: [
              DarwinNotificationCategory(
                _alarmCategory,
                actions: [
                  DarwinNotificationAction.plain(
                    _stopAction,
                    'Stop alarm',
                    options: {DarwinNotificationActionOption.foreground},
                  ),
                ],
              ),
            ],
          ),
        ),
        onDidReceiveNotificationResponse: _onResponse,
      );
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
    if (ios) {
      // One shared iOS audio session that mixes with other apps, so the
      // keep-alive clip never stops the user's music.
      await AudioPlayer.global.setAudioContext(
        AudioContext(
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playback,
            options: const {AVAudioSessionOptions.mixWithOthers},
          ),
        ),
      );
    }
    _life = AppLifecycleListener(onStateChange: _onLifecycle);
    _sub = monitor.statusChanges.listen(_onStatus);
    monitor.addListener(_onMonitor);
    if (widgetSupported) {
      canPinWidget = await Native.canPinWidget();
      widgets.value = await Native.widgetCount();
    }
    allowed.value = await _checkAllowed();
    if (enabled.value) await _turnOn();
    _onMonitor();
  }

  /// Asks for notification permission the first time Home shows.
  Future<void> askOnce() async {
    if (_asked || !enabled.value || allowed.value == true) return;
    _asked = true;
    allowed.value = await _request();
  }

  Future<void> setEnabled(bool on) async {
    if (on == enabled.value) return;
    enabled.value = on;
    await db.setSetting('background_alerts', on ? 'on' : 'off');
    if (on) {
      if (allowed.value != true) allowed.value = await _request();
      await _turnOn();
    } else {
      await _turnOff();
    }
  }

  /// Settings row tap while notifications are blocked.
  Future<void> requestPermission() async => allowed.value = await _request();

  Future<bool> pinWidget() => Native.pinWidget();

  /// The user stopped the buzzer in the app.
  Future<void> clearAlarm() => _cancel(_alarmId);

  Future<void> _turnOn() async {
    if (android) {
      _lastOngoing = _ongoingText();
      await Native.startService(_lastOngoing!);
    }
    if (ios) {
      await Native.setCloseWarning(true);
      try {
        await _keepAlive.setReleaseMode(ReleaseMode.loop);
        await _keepAlive.play(AssetSource(Sounds.keepAlive));
      } catch (e) {
        debugPrint('Keep-alive audio failed: $e');
      }
    }
  }

  Future<void> _turnOff() async {
    if (android) await Native.stopService();
    if (ios) {
      await Native.setCloseWarning(false);
      try {
        await _keepAlive.stop();
      } catch (_) {}
    }
    await _cancel(_alarmId);
  }

  void _onLifecycle(AppLifecycleState s) {
    final was = _foreground;
    _foreground = s == AppLifecycleState.resumed;
    if (_foreground && !was) unawaited(_onResume());
  }

  /// Back in the app: its banner takes over from the notification, and the
  /// user may have added a widget or changed permissions meanwhile.
  Future<void> _onResume() async {
    await _cancel(_alarmId);
    allowed.value = await _checkAllowed();
    if (widgetSupported) widgets.value = await Native.widgetCount();
    // Restarts the service if Android stopped it; it can only start from here.
    if (enabled.value && android) await Native.startService(_ongoingText());
  }

  /// Home handles HOT / COLD while the app is on screen; this only covers the
  /// background.
  void _onStatus(Reading r) {
    if (r.status == 'NORMAL') unawaited(_cancel(_alarmId));
    if (!enabled.value || _foreground) return;
    unawaited(r.status == 'NORMAL' ? _showNormal(r) : _showAlarm(r));
  }

  void _onMonitor() {
    final s = widgetSnapshot(
      reading: monitor.reading,
      link: monitor.link,
      demo: monitor.demo,
      now: DateTime.now(),
    );
    if (widgetSupported && s != _lastWidget) {
      _lastWidget = s;
      unawaited(Native.pushWidget(s));
    }
    final text = _ongoingText();
    if (android && enabled.value && text != _lastOngoing) {
      _lastOngoing = text;
      unawaited(Native.updateService(text));
    }
  }

  /// The Android service notification, e.g. "29.9 °C · Normal".
  String _ongoingText() {
    final r = monitor.reading;
    if (monitor.link == Link.offline) return "Can't reach the sensor";
    if (r == null) return 'Connecting to your sensor…';
    if (!r.sensor || r.temperature.isNaN) return 'Probe not detected';
    final label = switch (r.status) {
      'HOT' => 'Too hot',
      'COLD' => 'Too cold',
      _ => 'Normal',
    };
    return '${r.temperature.toStringAsFixed(1)} °C · $label';
  }

  Future<void> _showAlarm(Reading r) async {
    final hot = r.status == 'HOT';
    final limit = (hot ? r.hot : r.cold).toStringAsFixed(0);
    await _show(
      _alarmId,
      hot ? 'Water is too hot' : 'Water is too cold',
      '${r.temperature.toStringAsFixed(1)} °C, '
      '${hot ? 'above' : 'below'} your $limit° limit',
      NotificationDetails(
        android: AndroidNotificationDetails(
          'alarm',
          'Temperature alarms',
          channelDescription: 'Rings while the water is too hot or too cold',
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.alarm,
          // The alarm voice already loops in the app; this adds vibration.
          playSound: false,
          vibrationPattern: Int64List.fromList([0, 700, 300, 700, 300, 700]),
          // FLAG_INSISTENT: keeps vibrating until stopped or opened.
          additionalFlags: Int32List.fromList([4]),
          ongoing: true,
          autoCancel: false,
          visibility: NotificationVisibility.public,
          color: hot ? AppColors.lightColors.hot : AppColors.lightColors.cold,
          actions: const [
            AndroidNotificationAction(
              _stopAction,
              'Stop alarm',
              showsUserInterface: true,
            ),
          ],
        ),
        iOS: const DarwinNotificationDetails(
          categoryIdentifier: _alarmCategory,
          interruptionLevel: InterruptionLevel.active,
        ),
      ),
    );
  }

  Future<void> _showNormal(Reading r) => _show(
    _normalId,
    'Water is back to normal',
    '${r.temperature.toStringAsFixed(1)} °C · the alarm stopped',
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'status',
        'Back to normal',
        channelDescription: 'When the water returns to your alarm range',
        importance: Importance.high,
        category: AndroidNotificationCategory.status,
      ),
      iOS: DarwinNotificationDetails(),
    ),
  );

  Future<void> _show(
    int id,
    String title,
    String body,
    NotificationDetails details,
  ) async {
    try {
      await _notes.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
      );
    } catch (e) {
      debugPrint('Notification failed: $e');
    }
  }

  Future<void> _cancel(int id) async {
    try {
      await _notes.cancel(id: id);
    } catch (_) {}
  }

  void _onResponse(NotificationResponse r) {
    if (r.actionId == _stopAction) {
      _stops.add(null);
      unawaited(_cancel(_alarmId));
    }
  }

  Future<bool?> _checkAllowed() async {
    try {
      if (android) {
        return await _notes
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.areNotificationsEnabled();
      }
      if (ios) {
        final p = await _notes
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.checkPermissions();
        return p?.isEnabled;
      }
    } catch (_) {}
    return null;
  }

  Future<bool?> _request() async {
    try {
      if (android) {
        return await _notes
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
      }
      if (ios) {
        return await _notes
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true);
      }
    } catch (_) {}
    return null;
  }

  void dispose() {
    monitor.removeListener(_onMonitor);
    _sub?.cancel();
    _life?.dispose();
    _stops.close();
    _keepAlive.dispose();
    enabled.dispose();
    allowed.dispose();
    widgets.dispose();
  }
}

// ──────────────────────────────────── App ────────────────────────────────────

/// App-wide settings that screens can change.
class AppSettings {
  AppSettings(this.db, ThemeMode initial) : theme = ValueNotifier(initial);

  final EventDb? db;
  final ValueNotifier<ThemeMode> theme;

  void setTheme(ThemeMode mode) {
    if (mode == theme.value) return;
    theme.value = mode;
    db?.setSetting('theme', mode.name);
  }
}

/// Makes the first sensor call behind the intro, so the home screen usually
/// opens with a live reading already in place.
class SafeDegreesApp extends StatefulWidget {
  const SafeDegreesApp({
    super.key,
    required this.db,
    this.initialTheme = ThemeMode.system,
  });

  final EventDb? db;
  final ThemeMode initialTheme;

  @override
  State<SafeDegreesApp> createState() => _SafeDegreesAppState();
}

class _SafeDegreesAppState extends State<SafeDegreesApp> {
  /// Longest startup waits for the first reading before showing home anyway.
  static const _maxWait = Duration(milliseconds: 2400);

  late final _settings = AppSettings(widget.db, widget.initialTheme);
  Monitor? _monitor;
  BackgroundAlerts? _background;
  bool _ready = false;
  bool _introDone = false;
  String? _bootError;

  @override
  void initState() {
    super.initState();
    _boot(); // the splash plays the welcome voice, in step with its animation
  }

  Future<void> _boot() async {
    final db = widget.db;
    if (db == null) {
      _bootError =
          "Couldn't open the event history on this phone. Restart the app.";
      return;
    }
    try {
      // `flutter run --dart-define=DEMO=true` starts with simulated data.
      final m = Monitor(db, demo: const bool.fromEnvironment('DEMO'));
      _monitor = m;
      await Future.any([m.start(), Future<void>.delayed(_maxWait)]);
      final bg = BackgroundAlerts(m, db);
      _background = bg;
      unawaited(bg.start());
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) {
        setState(() => _bootError = "Couldn't start. Restart the app.");
      }
    }
  }

  @override
  void dispose() {
    _background?.dispose();
    _monitor?.dispose();
    _settings.theme.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _settings.theme,
      builder: (context, mode, _) {
        final m = _monitor;
        return MaterialApp(
          title: 'SafeDegrees',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(AppColors.lightColors),
          darkTheme: buildTheme(AppColors.darkColors),
          themeMode: mode,
          // Every color comes from AppColors, which lerps: light ↔ dark crossfades.
          themeAnimationDuration: Motion.theme,
          themeAnimationCurve: Curves.easeInOut,
          builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: overlayStyle(context.c),
            child: child!,
          ),
          home: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            reverseDuration: Motion.quick,
            switchInCurve: Motion.out,
            switchOutCurve: Motion.exit,
            child: _ready && _introDone && m != null
                ? HomePage(
                    key: const ValueKey('home'),
                    monitor: m,
                    settings: _settings,
                    background: _background,
                  )
                : SplashScreen(
                    key: const ValueKey('splash'),
                    // Only speaks up if startup outlasts the intro.
                    status:
                        _bootError ??
                        (_introDone ? 'Connecting to your sensor…' : null),
                    onIntroDone: () => setState(() => _introDone = true),
                  ),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────── Splash ──────────────────────────────────

/// The intro's beats in seconds, timed to the trimmed welcome voice-over
/// (alarm_welcometosafedegrees.wav: "Welcome to" 0.08 s, "Safe" 0.85 s,
/// "Degrees" 1.33 s, voice ends ~1.62 s). Re-measure if the clip changes;
/// a test checks the clip is still [Sounds.welcomeLength] long.
abstract final class _Intro {
  /// Ticks sweep in during "Welcome to" and finish as "Safe" starts.
  static const safe = 0.85;

  /// The degree ring lands and the marker settles on "Degrees".
  static const degrees = 1.33;

  /// Voice done plus a short hold, then hand off to home.
  static const total = 2.0;
}

/// Intro: while the voice says "Welcome to SafeDegrees", the tick ring
/// assembles across the cold → safe → hot range, the wordmark rises on
/// "Safe" and the marker settles in the safe middle on "Degrees".
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    required this.onIntroDone,
    this.status,
    this.voice = true,
  });

  final VoidCallback onIntroDone;

  /// Shown near the bottom when startup takes longer than the intro.
  final String? status;

  /// Play the welcome voice-over (off in widget tests).
  final bool voice;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  /// Longest the intro waits for the voice to load before running silently.
  static const _voiceWait = Duration(milliseconds: 600);

  late final _c =
      AnimationController(
        vsync: this,
        duration: Duration(milliseconds: (_Intro.total * 1000).round()),
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed) widget.onIntroDone();
      });
  bool _reduce = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Reduced motion: the voice still plays; the finished mark just fades in.
    _reduce = MediaQuery.disableAnimationsOf(context);
    _start();
  }

  /// Loads the voice first, then starts sound and motion on the same frame.
  Future<void> _start() async {
    final ready =
        widget.voice &&
        await Cues.prepare(
          Sounds.welcome,
        ).timeout(_voiceWait, onTimeout: () => false);
    if (!mounted) return;
    if (ready) unawaited(Cues.resume());
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final status = widget.status;
    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                // Seconds into the intro (the voice starts at 0).
                final s = _reduce ? _Intro.total : _c.value * _Intro.total;
                final word = _splashSeg(s, _Intro.safe, _Intro.safe + 0.4);
                final tag = _splashSeg(
                  s,
                  _Intro.degrees + 0.1,
                  _Intro.degrees + 0.5,
                );
                return Opacity(
                  opacity: _reduce
                      ? _splashSeg(_c.value * _Intro.total, 0, 0.4)
                      : 1,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 168,
                          child: CustomPaint(painter: _SplashMarkPainter(s, c)),
                        ),
                        const SizedBox(height: 28),
                        _Rise(
                          progress: word,
                          child: Wordmark(style: t.display),
                        ),
                        const SizedBox(height: 8),
                        _Rise(
                          progress: tag,
                          child: Text('Temperature alarm', style: t.body),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Positioned(
            left: _pagePadding,
            right: _pagePadding,
            bottom: 48 + MediaQuery.paddingOf(context).bottom,
            child: AnimatedSwitcher(
              duration: Motion.state,
              switchInCurve: Motion.out,
              child: status == null
                  ? const SizedBox.shrink()
                  : Text(
                      status,
                      key: ValueKey(status),
                      textAlign: TextAlign.center,
                      style: t.caption,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Eased 0–1 progress of the window [a, b] (seconds) at intro time [t].
double _splashSeg(double t, double a, double b) =>
    Motion.out.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

/// Fades in while rising 12 px, driven by an external [progress].
class _Rise extends StatelessWidget {
  const _Rise({required this.progress, required this.child});

  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: progress,
    child: Transform.translate(
      offset: Offset(0, 12 * (1 - progress)),
      child: child,
    ),
  );
}

class _SplashMarkPainter extends CustomPainter {
  _SplashMarkPainter(this.t, this.c);

  /// Seconds into the intro.
  final double t;
  final AppColors c;

  static const _ticks = 33;

  /// Where the marker comes to rest: the middle of the range, the safe zone.
  static const _rest = 0.5;

  Color _rangeColor(double f) => f < 0.5
      ? Color.lerp(c.cold, c.normal, f * 2)!
      : Color.lerp(c.normal, c.hot, (f - 0.5) * 2)!;

  @override
  void paint(Canvas canvas, Size size) {
    const start = _DialLivePainter._start;
    const sweep = _DialLivePainter._sweep;
    final o = size.center(Offset.zero);
    final r = size.width / 2 - 8;
    final trackR = r - 22;
    Offset polar(double radius, double a) =>
        o + Offset(math.cos(a), math.sin(a)) * radius;

    // Beats follow the voice: see _Intro.
    const safe = _Intro.safe;
    const degrees = _Intro.degrees;
    // Ease-in-out (moving across the screen, not arriving), so the marker
    // glides the whole way and lands on "Degrees" instead of rushing ahead.
    final marker =
        Motion.inOut.transform(
          ((t - 0.35) / (degrees - 0.35)).clamp(0.0, 1.0),
        ) *
        _rest;
    final markerIn = _splashSeg(t, 0.35, 0.55);

    // Ticks sweep in around the arc, tinted cold → safe → hot. Ticks near
    // the marker brighten and lift, the same language as the home gauge.
    final tick = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5;
    for (var i = 0; i < _ticks; i++) {
      final f = i / (_ticks - 1);
      // The sweep finishes as "Safe" is spoken.
      final appear = _splashSeg(t, f * (safe - 0.4), f * (safe - 0.4) + 0.4);
      if (appear == 0) continue;
      final d = (f - marker) / 0.08;
      final glow = markerIn * math.exp(-d * d);
      final a = start + sweep * f;
      tick.color = _rangeColor(
        f,
      ).withValues(alpha: appear * (0.3 + 0.7 * glow));
      canvas.drawLine(polar(r - 10 * appear, a), polar(r + 5 * glow, a), tick);
    }

    // Track, drawn on as the ticks arrive.
    final trackRect = Rect.fromCircle(center: o, radius: trackR);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final drawn = _splashSeg(t, 0, safe);
    if (drawn > 0) {
      canvas.drawArc(
        trackRect,
        start,
        sweep * drawn,
        false,
        arc..color = c.track,
      );
    }

    if (markerIn == 0) return;
    final color = _rangeColor(marker);
    if (marker > 0.001) {
      canvas.drawArc(
        trackRect,
        start,
        sweep * marker,
        false,
        arc
          ..strokeCap = StrokeCap.butt
          ..shader = SweepGradient(
            endAngle: sweep * marker,
            colors: [
              color.withValues(alpha: 0),
              color.withValues(alpha: markerIn),
            ],
            transform: const GradientRotation(start),
          ).createShader(trackRect),
      );
    }
    final knob = polar(trackR, start + sweep * marker);
    canvas.drawCircle(
      knob,
      7 * markerIn,
      Paint()..color = c.text.withValues(alpha: markerIn),
    );
    canvas.drawCircle(knob, 3 * markerIn, Paint()..color = color);

    // The degree ring lands on "Degrees" and completes the mark.
    final ring = _splashSeg(t, degrees, degrees + 0.3);
    if (ring > 0) {
      canvas.drawCircle(
        o,
        11 * (0.8 + 0.2 * ring),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = c.text.withValues(alpha: ring),
      );
    }
  }

  @override
  bool shouldRepaint(_SplashMarkPainter old) => old.t != t || old.c != c;
}

// ────────────────────────────────── HomePage ─────────────────────────────────

/// Home: one big 3D gauge in the middle of the screen, with the weather
/// (frost and snow, or heat and sweat) around it when the alarm trips.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.monitor,
    required this.settings,
    this.background,
  });

  final Monitor monitor;
  final AppSettings settings;
  final BackgroundAlerts? background;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  StreamSubscription<Reading>? _alertSub;
  StreamSubscription<void>? _stopSub;

  // Phone buzzer (there is no hardware buzzer): looping sound + vibration.
  final _alarm = AudioPlayer();
  Timer? _vibeTimer;

  /// Status the buzzer is ringing for, or null when quiet.
  String? _ringing;

  /// Bumped on every start/stop, so a sound that finishes loading after
  /// it was silenced gets stopped instead of ringing on.
  int _ringToken = 0;

  Monitor get m => widget.monitor;

  @override
  void initState() {
    super.initState();
    _alertSub = m.statusChanges.listen(_onStatusChange);
    m.addListener(_onMonitor);
    final bg = widget.background;
    if (bg != null) {
      // Stop on the alarm notification silences the buzzer here.
      _stopSub = bg.stopRequests.listen((_) => _stopBuzzer());
      // Ask for notifications once Home is on screen, not over the intro.
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        if (mounted) bg.askOnce();
      });
    }
  }

  @override
  void dispose() {
    m.removeListener(_onMonitor);
    _alertSub?.cancel();
    _stopSub?.cancel();
    _vibeTimer?.cancel();
    _alarm.dispose(); // also stops the sound
    super.dispose();
  }

  /// HOT / COLD starts the buzzer (the ringing banner holds the Stop
  /// button; no popup); back to NORMAL stops it and says so. Fires on the
  /// same update that recolors the gauge, so sound and visual land together.
  void _onStatusChange(Reading r) {
    if (r.status == 'NORMAL') {
      _stopBuzzer();
      Cues.play(Sounds.backToNormal);
    } else {
      _startBuzzer(r.status);
    }
  }

  /// Switching between demo and the sensor clears the reading; stop ringing.
  void _onMonitor() {
    if (_ringing != null && m.reading == null) _silence();
  }

  /// The user (or a demo switch) stopped the alarm: the buzzer and its
  /// background notification both go.
  void _silence() {
    _stopBuzzer();
    widget.background?.clearAlarm();
  }

  Future<void> _startBuzzer(String status) async {
    await _stopBuzzer();
    await Cues.stop(); // the alarm voice takes over from any cue still talking
    final token = ++_ringToken;
    if (mounted) setState(() => _ringing = status);
    HapticFeedback.heavyImpact();
    _vibeTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => HapticFeedback.heavyImpact(),
    );
    try {
      await _alarm.setReleaseMode(ReleaseMode.loop);
      await _alarm.play(
        AssetSource(status == 'HOT' ? Sounds.hot : Sounds.cold),
      );
      if (token != _ringToken) await _alarm.stop();
    } catch (e) {
      // Vibration and the banner still work without sound.
      debugPrint('Alarm sound failed: $e');
    }
  }

  Future<void> _stopBuzzer() async {
    _ringToken++;
    _vibeTimer?.cancel();
    _vibeTimer = null;
    if (_ringing != null && mounted) setState(() => _ringing = null);
    try {
      await _alarm.stop();
    } catch (_) {}
  }

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    // Android Back on Home sends the app to Recents instead of closing it,
    // so the alarms keep working (closing would stop them).
    final keepRunning = BackgroundAlerts.android && widget.background != null;
    return PopScope(
      canPop: !keepRunning,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Native.moveToBack();
      },
      child: _homeScaffold(c),
    );
  }

  Widget _homeScaffold(AppColors c) {
    return Scaffold(
      backgroundColor: c.bg,
      body: ListenableBuilder(
        listenable: m,
        builder: (context, _) {
          final r = m.reading;
          final live = r != null && r.sensor && !r.temperature.isNaN;
          final offline = m.link == Link.offline;
          return Stack(
            children: [
              // Weather only for a live HOT/COLD reading.
              Positioned.fill(
                child: WeatherEffects(
                  status: live && !offline ? r.status : null,
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _pagePadding),
                  child: Column(
                    children: [
                      const SizedBox(height: 12),
                      _Header(
                        monitor: m,
                        onBluetooth: () => showSpeakerSheet(context, m),
                        onHistory: () => _open(HistoryPage(monitor: m)),
                        onSettings: () => _open(
                          SettingsPage(
                            monitor: m,
                            settings: widget.settings,
                            background: widget.background,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      _Banners(
                        ringing: _ringing,
                        sensorMissing: r != null && !r.sensor,
                        onSilence: _silence,
                      ),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: Motion.state,
                          switchInCurve: Motion.out,
                          switchOutCurve: Motion.exit,
                          child: r == null
                              ? Center(
                                  key: ValueKey(m.link),
                                  child: SingleChildScrollView(
                                    child: _ConnectCard(
                                      link: m.link,
                                      onDemo: () => m.setDemo(true),
                                    ),
                                  ),
                                )
                              : _GaugeStage(
                                  key: const ValueKey('gauge'),
                                  reading: r,
                                  offline: offline,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Sizes the gauge to the space left on any phone: as big as fits, centered.
class _GaugeStage extends StatelessWidget {
  const _GaugeStage({super.key, required this.reading, required this.offline});

  final Reading reading;
  final bool offline;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        // Room for the caption under the dial; cap for tablets.
        final size = math.min(
          math.min(box.maxWidth, box.maxHeight - 72),
          420.0,
        );
        return Center(
          child: AnimatedOpacity(
            opacity: offline ? 0.45 : 1,
            duration: Motion.state,
            curve: Motion.out,
            child: _Reveal(
              child: Gauge3D(reading: reading, size: math.max(size, 220.0)),
            ),
          ),
        );
      },
    );
  }
}

class _Banners extends StatelessWidget {
  const _Banners({
    required this.ringing,
    required this.sensorMissing,
    required this.onSilence,
  });

  final String? ringing;
  final bool sensorMissing;
  final VoidCallback onSilence;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: Motion.state,
      curve: Motion.out,
      alignment: Alignment.topCenter,
      child: Column(
        children: [
          AnimatedSwitcher(
            duration: Motion.state,
            switchInCurve: Motion.out,
            switchOutCurve: Motion.exit,
            child: ringing == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    key: ValueKey(ringing),
                    padding: const EdgeInsets.only(bottom: _gap),
                    child: RingingBanner(
                      status: ringing!,
                      onSilence: onSilence,
                    ),
                  ),
          ),
          if (sensorMissing)
            const Padding(
              padding: EdgeInsets.only(bottom: _gap),
              child: _Reveal(child: _SensorWarning()),
            ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.monitor,
    required this.onBluetooth,
    required this.onHistory,
    required this.onSettings,
  });

  final Monitor monitor;
  final VoidCallback onBluetooth;
  final VoidCallback onHistory;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Scales down instead of overflowing on narrow phones.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Wordmark(style: context.t.title),
              ),
              const SizedBox(height: 6),
              _LinkPill(
                link: monitor.link,
                demo: monitor.demo,
                onExitDemo: monitor.demo ? () => monitor.setDemo(false) : null,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _BluetoothButton(
          connected: monitor.reading?.speaker ?? false,
          connecting: monitor.pendingSpeaker != null,
          onTap: onBluetooth,
        ),
        const SizedBox(width: 8),
        _RoundIconButton(
          icon: Icons.history_rounded,
          tooltip: 'History',
          onTap: onHistory,
        ),
        const SizedBox(width: 8),
        _RoundIconButton(
          icon: Icons.settings_rounded,
          tooltip: 'Settings',
          onTap: onSettings,
        ),
      ],
    );
  }
}

class _LinkPill extends StatelessWidget {
  const _LinkPill({required this.link, required this.demo, this.onExitDemo});

  final Link link;
  final bool demo;
  final VoidCallback? onExitDemo;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final (text, color) = switch (link) {
      Link.live when demo => ('Demo data', c.textFaint),
      Link.live => ('Live', c.normal),
      Link.connecting => ('Connecting…', c.textFaint),
      Link.offline => ('Offline', c.hot),
    };
    return AnimatedSwitcher(
      duration: Motion.quick,
      switchInCurve: Motion.out,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      child: Row(
        key: ValueKey(text),
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(text, style: context.t.caption.copyWith(color: color)),
          if (demo && onExitDemo != null) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onExitDemo,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: c.surfaceHigh,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.line),
                ),
                child: Text(
                  'Exit demo',
                  style: context.t.caption.copyWith(color: c.text),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Safe" in the safe-zone green, "Degrees" in the text color.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: 'Safe',
            style: TextStyle(color: context.c.normal),
          ),
          const TextSpan(text: 'Degrees'),
        ],
      ),
      style: style,
      semanticsLabel: 'SafeDegrees',
    );
  }
}

/// Shown until the first reading arrives.
class _ConnectCard extends StatelessWidget {
  const _ConnectCard({required this.link, required this.onDemo});

  final Link link;
  final VoidCallback onDemo;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final offline = link == Link.offline;
    return _Card(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IconBadge(
            icon: Icons.wifi_off_rounded,
            color: offline ? c.hot : c.normal,
            size: 48,
            child: offline
                ? null
                : SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.normal,
                    ),
                  ),
          ),
          const SizedBox(height: 20),
          Text(
            offline ? "Can't reach the sensor" : 'Connecting to the sensor',
            style: t.title,
          ),
          const SizedBox(height: 8),
          Text(
            offline
                ? 'Could not reach the sensor on your local network or cloud. '
                      'Make sure the sensor is powered on and connected to the '
                      'internet or the same WiFi.'
                : 'Looking for the sensor…',
            style: t.body,
          ),
          if (offline) ...[
            const SizedBox(height: 24),
            _ActionButton(
              icon: Icons.play_arrow_rounded,
              label: 'Preview with demo data',
              onTap: onDemo,
            ),
          ],
        ],
      ),
    );
  }
}

/// "Hot alarm is ringing" + Stop, shown while the phone buzzer rings.
class RingingBanner extends StatelessWidget {
  const RingingBanner({
    super.key,
    required this.status,
    required this.onSilence,
  });

  final String status;
  final VoidCallback onSilence;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final color = c.status(status);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.10), c.surface),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          _IconBadge(
            icon: Icons.notifications_active_rounded,
            color: color,
            child: _RingingBell(color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            // On narrow phones the secondary line would wrap into a tall
            // block, so only the headline stays.
            child: LayoutBuilder(
              builder: (context, box) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${statusLabel(status)} alarm is ringing',
                    style: t.label.copyWith(color: color),
                  ),
                  if (box.maxWidth >= 150) ...[
                    const SizedBox(height: 2),
                    Text('Sound and vibration on this phone', style: t.caption),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: onSilence,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              backgroundColor: color,
              foregroundColor: c.dark ? c.bg : Colors.white,
            ),
            icon: const Icon(Icons.volume_off_rounded, size: 18),
            label: const Text('Stop'),
          ),
        ],
      ),
    );
  }
}

/// Bell that wobbles while the alarm rings. The motion marks a live state
/// (the phone is ringing right now) and stops the moment it's silenced.
class _RingingBell extends StatefulWidget {
  const _RingingBell({required this.color});

  final Color color;

  @override
  State<_RingingBell> createState() => _RingingBellState();
}

class _RingingBellState extends State<_RingingBell>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      Icons.notifications_active_rounded,
      size: 20,
      color: widget.color,
    );
    if (MediaQuery.disableAnimationsOf(context)) return icon;
    return AnimatedBuilder(
      animation: _c,
      // Two quick swings, then a rest, like a ringing bell.
      builder: (context, child) {
        final u = _c.value;
        final swing = u < 0.5 ? math.sin(u * 4 * math.pi) * (1 - u * 2) : 0.0;
        return Transform.rotate(angle: 0.35 * swing, child: child);
      },
      child: icon,
    );
  }
}

/// Shown under the header while the ESP32 reports `"sensor": false`.
class _SensorWarning extends StatelessWidget {
  const _SensorWarning();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Color.alphaBlend(c.hot.withValues(alpha: 0.08), c.surface),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.hot.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          _IconBadge(icon: Icons.sensors_off_rounded, color: c.hot),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sensor not detected — check wiring',
                  style: t.label.copyWith(color: c.hot),
                ),
                const SizedBox(height: 2),
                Text(
                  'Check the DS18B20 wires on GPIO 4 and the 4.7 kΩ resistor.',
                  style: t.caption,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ──────────────────────────────── 3D gauge ───────────────────────────────────

/// The home screen's centerpiece: a physical-looking dial. Layers, back to
/// front: ground shadow, bezel + recessed face (static), live track / arc /
/// knob / ticks, readout, glass sheen. It tilts toward your finger in 3D and
/// springs back on release.
class Gauge3D extends StatefulWidget {
  const Gauge3D({super.key, required this.reading, required this.size});

  final Reading reading;
  final double size;

  @override
  State<Gauge3D> createState() => _Gauge3DState();
}

class _Gauge3DState extends State<Gauge3D> with TickerProviderStateMixin {
  /// One-shot ripple when the alarm trips. Not looped on purpose.
  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  // Tilt in -1..1 on each axis: tracks the finger 1:1, springs back after.
  late final _tx = AnimationController.unbounded(vsync: this);
  late final _ty = AnimationController.unbounded(vsync: this);
  bool _pressed = false;

  /// Max tilt, ~10°: enough to read as 3D without making the number hard to read.
  static const _maxTilt = 0.18;

  /// Slight bounce, because a release carries the finger's momentum.
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 240,
    ratio: 0.72,
  );

  bool get _hasTemp =>
      widget.reading.sensor && !widget.reading.temperature.isNaN;

  @override
  void didUpdateWidget(Gauge3D old) {
    super.didUpdateWidget(old);
    final s = widget.reading.status;
    if (s != old.reading.status &&
        s != 'NORMAL' &&
        _hasTemp &&
        !MediaQuery.disableAnimationsOf(context)) {
      _wave.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    _tx.dispose();
    _ty.dispose();
    super.dispose();
  }

  void _track(Offset local) {
    final r = widget.size / 2;
    _tx.value = ((local.dx - r) / r).clamp(-1.0, 1.0);
    _ty.value = ((local.dy - r) / r).clamp(-1.0, 1.0);
  }

  void _release(Velocity v) {
    setState(() => _pressed = false);
    final r = widget.size / 2;
    _tx.animateWith(
      SpringSimulation(_spring, _tx.value, 0, v.pixelsPerSecond.dx / r),
    );
    _ty.animateWith(
      SpringSimulation(_spring, _ty.value, 0, v.pixelsPerSecond.dy / r),
    );
  }

  String _caption(Reading r) => switch (r.status) {
    _ when !r.sensor => 'No reading from the water probe',
    'HOT' => 'At or above ${_deg(r.hot)} · alarm on',
    'COLD' => 'At or below ${_deg(r.cold)} · alarm on',
    _ => 'Within your alarm range',
  };

  @override
  Widget build(BuildContext context) {
    final r = widget.reading;
    final c = context.c;
    final size = widget.size;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dataDuration = reduce ? Duration.zero : Motion.data;
    final hasTemp = _hasTemp;
    final target = hasTemp ? r.temperature : r.cold;

    return TweenAnimationBuilder<Color?>(
      // Neutral grey while there's no live reading, so it never claims "Normal".
      tween: ColorTween(end: hasTemp ? c.status(r.status) : c.textFaint),
      duration: dataDuration,
      curve: Motion.inOut,
      builder: (context, color, _) {
        color!;
        final dial = SizedBox.square(
          dimension: size,
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _DialBodyPainter(c: c, glow: color),
                  ),
                ),
              ),
              Positioned.fill(
                child: TweenAnimationBuilder<double>(
                  // Fades the lit tick band in on first reading.
                  tween: Tween(begin: 0, end: hasTemp ? 1 : 0),
                  duration: reduce ? Duration.zero : Motion.enter,
                  curve: Motion.out,
                  builder: (context, lit, _) => TweenAnimationBuilder<double>(
                    // The lit band trails the marker, then settles.
                    tween: Tween(end: target),
                    duration: reduce ? Duration.zero : Motion.trail,
                    curve: Motion.out,
                    builder: (context, focus, _) =>
                        TweenAnimationBuilder<double>(
                          tween: Tween(end: target),
                          duration: dataDuration,
                          curve: Motion.out,
                          builder: (context, v, _) => Stack(
                            children: [
                              Positioned.fill(
                                child: RepaintBoundary(
                                  child: AnimatedBuilder(
                                    animation: _wave,
                                    builder: (context, _) => CustomPaint(
                                      painter: _DialLivePainter(
                                        value: hasTemp ? v : null,
                                        focus: focus,
                                        lit: lit,
                                        cold: r.cold,
                                        hot: r.hot,
                                        color: color,
                                        wave: _wave.value,
                                        c: c,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Center(
                                child: _Readout(
                                  value: hasTemp ? v : null,
                                  status: r.status,
                                  color: color,
                                  size: size,
                                ),
                              ),
                            ],
                          ),
                        ),
                  ),
                ),
              ),
            ],
          ),
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onPanDown: (d) {
                HapticFeedback.selectionClick();
                _tx.stop();
                _ty.stop();
                setState(() => _pressed = true);
                _track(d.localPosition);
              },
              onPanUpdate: (d) => _track(d.localPosition),
              onPanEnd: (d) => _release(d.velocity),
              onPanCancel: () => _release(Velocity.zero),
              child: AnimatedBuilder(
                animation: Listenable.merge([_tx, _ty]),
                child: dial,
                builder: (context, child) {
                  final tx = _tx.value;
                  final ty = _ty.value;
                  return Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      // The shadow stays on the "table" and slides away from
                      // the raised edge. Moved by the compositor only.
                      Transform.translate(
                        offset: Offset(-tx, -ty) * size * 0.035,
                        child: SizedBox.square(
                          dimension: size,
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _DialShadowPainter(c: c, glow: color),
                            ),
                          ),
                        ),
                      ),
                      AnimatedScale(
                        scale: _pressed ? 0.985 : 1,
                        duration: Motion.press,
                        curve: Motion.out,
                        child: Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..setEntry(3, 2, 0.0011)
                            ..rotateX(-ty * _maxTilt)
                            ..rotateY(tx * _maxTilt),
                          child: child,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            SizedBox(height: size * 0.08),
            AnimatedSwitcher(
              duration: Motion.state,
              switchInCurve: Motion.out,
              child: Text(
                _caption(r),
                key: ValueKey('${r.status}${r.hot}${r.cold}${r.sensor}'),
                textAlign: TextAlign.center,
                style: context.t.body.copyWith(
                  fontSize: 16,
                  color: Color.lerp(c.textDim, color, 0.75),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Geometry shared by the dial painters, as fractions of the dial radius.
abstract final class _Dial {
  /// Capsule ticks run between these radii.
  static const tickIn = 0.79;
  static const tickOut = 0.94;
  static const tickWidth = 0.058;
  static const ticks = 25;

  /// The pointer rides between the inner ring and the ticks.
  static const pointerTip = 0.725;
  static const pointerBase = 0.665;
  static const pointerHalfWidth = 0.026;

  /// Raised ring around the face, and the recessed face inside it.
  static const ringOut = 0.6;
  static const face = 0.48;
}

class _Readout extends StatelessWidget {
  const _Readout({
    required this.value,
    required this.status,
    required this.color,
    required this.size,
  });

  final double? value;
  final String status;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final r = size / 2;
    final labelSize = (size * 0.042).clamp(12.0, 16.0);
    final rowH = labelSize * 1.5;
    final gap = r * 0.06;
    final text = value == null ? '--°C' : '${value!.toStringAsFixed(1)}°C';
    return Semantics(
      label: value == null
          ? 'Temperature unavailable'
          : 'Temperature ${value!.toStringAsFixed(1)} degrees, ${statusLabel(status)}',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: rowH,
            child: AnimatedSwitcher(
              duration: Motion.state,
              switchInCurve: Motion.out,
              switchOutCurve: Motion.exit,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 0.4),
                    end: Offset.zero,
                  ).animate(a),
                  child: child,
                ),
              ),
              child: Row(
                key: ValueKey(value == null ? 'none' : status),
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (value == null)
                    Icon(
                      Icons.sensors_off_rounded,
                      size: labelSize + 2,
                      color: color,
                    )
                  else
                    AnimatedStatusIcon(
                      status: status,
                      size: labelSize + 3,
                      color: color,
                    ),
                  const SizedBox(width: 5),
                  Text(
                    value == null ? 'No reading' : statusLabel(status),
                    style: t.label.copyWith(color: color, fontSize: labelSize),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: gap),
          SegmentDisplay(
            text: text,
            height: r * 0.22,
            color: c.text,
            ghost: c.text.withValues(alpha: c.dark ? 0.07 : 0.06),
            shadow: c.shadow.withValues(alpha: c.dark ? 0.55 : 0.16),
          ),
          // Mirrors the status row above, so the digits sit exactly on
          // the dial's centre instead of below it.
          SizedBox(height: gap + rowH),
        ],
      ),
    );
  }
}

/// Seven-segment digital readout, drawn rather than set in a font so it
/// looks like a real LCD: unlit segments stay faintly visible.
/// Supports 0–9, '-', '.', '°' and 'C'.
class SegmentDisplay extends StatelessWidget {
  const SegmentDisplay({
    super.key,
    required this.text,
    required this.height,
    required this.color,
    required this.ghost,
    this.shadow,
  });

  final String text;
  final double height;
  final Color color;
  final Color ghost;
  final Color? shadow;

  static double charWidth(String ch, double h) =>
      switch (ch) {
        '.' => h * 0.2,
        '°' => h * 0.3,
        _ => h * 0.52,
      } +
      h * 0.09;

  @override
  Widget build(BuildContext context) {
    // No spacing after the last character, so the reading centres exactly.
    final w =
        text.split('').fold(0.0, (s, ch) => s + charWidth(ch, height)) -
        height * 0.09;
    return CustomPaint(
      size: Size(w, height),
      painter: _SegmentPainter(text, color, ghost, shadow),
    );
  }
}

class _SegmentPainter extends CustomPainter {
  _SegmentPainter(this.text, this.color, this.ghost, this.shadow);

  final String text;
  final Color color;
  final Color ghost;
  final Color? shadow;

  //   a
  // f   b
  //   g
  // e   c
  //   d
  static const _lit = {
    '0': 'abcdef',
    '1': 'bc',
    '2': 'abged',
    '3': 'abgcd',
    '4': 'fgbc',
    '5': 'afgcd',
    '6': 'afgedc',
    '7': 'abc',
    '8': 'abcdefg',
    '9': 'abcdfg',
    '-': 'g',
    'C': 'adef',
  };

  /// One hexagonal segment between two points (horizontal or vertical).
  Path _segment(Offset p1, Offset p2, double t) {
    final h = t / 2;
    final horizontal = p1.dy == p2.dy;
    return horizontal
        ? (Path()
            ..moveTo(p1.dx, p1.dy)
            ..lineTo(p1.dx + h, p1.dy - h)
            ..lineTo(p2.dx - h, p2.dy - h)
            ..lineTo(p2.dx, p2.dy)
            ..lineTo(p2.dx - h, p2.dy + h)
            ..lineTo(p1.dx + h, p1.dy + h)
            ..close())
        : (Path()
            ..moveTo(p1.dx, p1.dy)
            ..lineTo(p1.dx + h, p1.dy + h)
            ..lineTo(p2.dx + h, p2.dy - h)
            ..lineTo(p2.dx, p2.dy)
            ..lineTo(p2.dx - h, p2.dy - h)
            ..lineTo(p1.dx - h, p1.dy + h)
            ..close());
  }

  Map<String, Path> _cell(double x, double w, double hgt) {
    final t = hgt * 0.115;
    final g = t * 0.22; // hairline gap between segments, like a real LCD
    final l = x + t / 2, r = x + w - t / 2;
    final top = t / 2, mid = hgt / 2, bot = hgt - t / 2;
    return {
      'a': _segment(Offset(l + g, top), Offset(r - g, top), t),
      'g': _segment(Offset(l + g, mid), Offset(r - g, mid), t),
      'd': _segment(Offset(l + g, bot), Offset(r - g, bot), t),
      'f': _segment(Offset(l, top + g), Offset(l, mid - g), t),
      'b': _segment(Offset(r, top + g), Offset(r, mid - g), t),
      'e': _segment(Offset(l, mid + g), Offset(l, bot - g), t),
      'c': _segment(Offset(r, mid + g), Offset(r, bot - g), t),
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final lit = Paint()..color = color;
    final off = Paint()..color = ghost;
    final shade = shadow == null
        ? null
        : (Paint()
            ..color = shadow!
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.04));
    final drop = Offset(0, h * 0.045);
    var x = 0.0;
    for (final ch in text.split('')) {
      final adv = SegmentDisplay.charWidth(ch, h);
      switch (ch) {
        case '.':
          final dot = Rect.fromCenter(
            center: Offset(x + adv * 0.4, h - h * 0.06),
            width: h * 0.12,
            height: h * 0.12,
          );
          final rr = RRect.fromRectAndRadius(dot, Radius.circular(h * 0.02));
          if (shade != null) canvas.drawRRect(rr.shift(drop), shade);
          canvas.drawRRect(rr, lit);
        case '°':
          final ring = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = h * 0.085
            ..color = color;
          final o = Offset(x + h * 0.16, h * 0.16);
          if (shade != null) {
            canvas.drawCircle(
              o + drop,
              h * 0.1,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = h * 0.085
                ..color = shadow!
                ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.04),
            );
          }
          canvas.drawCircle(o, h * 0.1, ring);
        default:
          final cell = _cell(x, h * 0.52, h);
          final on = _lit[ch] ?? '';
          for (final MapEntry(:key, :value) in cell.entries) {
            if (on.contains(key)) {
              if (shade != null) canvas.drawPath(value.shift(drop), shade);
              canvas.drawPath(value, lit);
            } else if (ch != 'C') {
              canvas.drawPath(value, off);
            }
          }
      }
      x += adv;
    }
  }

  @override
  bool shouldRepaint(_SegmentPainter old) =>
      old.text != text ||
      old.color != color ||
      old.ghost != ghost ||
      old.shadow != shadow;
}

/// Soft shadow under the raised inner dial plus a bounce of the status
/// color on the "table". Static, so it's rasterized once and moved by the
/// compositor when the dial tilts.
class _DialShadowPainter extends CustomPainter {
  _DialShadowPainter({required this.c, required this.glow});

  final AppColors c;
  final Color glow;

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    final r = size.width / 2;
    final ring = r * _Dial.ringOut;
    // Soft-UI lighting from one source above: a faint light halo on the
    // upper side pairs with the shadow below, so the dial reads as raised.
    canvas.drawCircle(
      o - Offset(0, ring * 0.07),
      ring,
      Paint()
        ..color = c.highlight.withValues(alpha: c.dark ? 0.035 : 0.9)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, ring * 0.12),
    );
    // Wide ambient shadow, offset down: light comes from above.
    canvas.drawCircle(
      o + Offset(0, ring * 0.16),
      ring * 0.96,
      Paint()
        ..color = c.shadow.withValues(alpha: c.dark ? 0.65 : 0.22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, ring * 0.18),
    );
    // Tight contact shadow.
    canvas.drawCircle(
      o + Offset(0, ring * 0.04),
      ring,
      Paint()
        ..color = c.shadow.withValues(alpha: c.dark ? 0.7 : 0.14)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, ring * 0.05),
    );
    // Status color reflected around the dial.
    canvas.drawCircle(
      o + Offset(0, ring * 0.08),
      ring * 1.05,
      Paint()
        ..color = glow.withValues(alpha: c.dark ? 0.22 : 0.14)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, ring * 0.35),
    );
  }

  @override
  bool shouldRepaint(_DialShadowPainter old) => old.c != c || old.glow != glow;
}

/// The raised ring and the recessed face it holds, lit from above.
class _DialBodyPainter extends CustomPainter {
  _DialBodyPainter({required this.c, required this.glow});

  final AppColors c;
  final Color glow;

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    final r = size.width / 2;
    final dark = c.dark;
    final ro = r * _Dial.ringOut;
    final rf = r * _Dial.face;

    // Ring: matte satin grey. Depth comes from light falloff and shadow,
    // never from gloss.
    final ring = Rect.fromCircle(center: o, radius: ro);
    canvas.drawCircle(
      o,
      ro,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF2F3339), Color(0xFF212429), Color(0xFF17191D)]
              : const [Color(0xFFF5F7FA), Color(0xFFE2E6EC), Color(0xFFCFD5DD)],
        ).createShader(ring),
    );
    // Thin status-colored line on the ring's inner edge ties the dial to
    // the current state.
    canvas.drawCircle(
      o,
      rf + r * 0.012,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.012
        ..color = glow.withValues(alpha: dark ? 0.55 : 0.45),
    );

    // Face, recessed: darker at the top where the ring shades it.
    final face = Rect.fromCircle(center: o, radius: rf);
    canvas.drawCircle(
      o,
      rf,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF08090B), Color(0xFF16191D)]
              : const [Color(0xFFE6E9EE), Color(0xFFFDFDFE)],
        ).createShader(face),
    );
    canvas.save();
    canvas.clipPath(Path()..addOval(face));
    canvas.drawCircle(
      o + Offset(0, r * 0.03),
      rf + r * 0.045,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.09
        ..color = c.shadow.withValues(alpha: dark ? 0.8 : 0.16)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.045),
    );
    canvas.drawCircle(
      o,
      rf,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.25),
          radius: 0.9,
          colors: [
            glow.withValues(alpha: dark ? 0.16 : 0.08),
            glow.withValues(alpha: 0),
          ],
        ).createShader(face),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DialBodyPainter old) => old.c != c || old.glow != glow;
}

/// The tick ring and pointer. Ticks are colored by the temperature they
/// stand for (blue in the cold zone, green in the safe zone, red in the hot
/// zone, blended at the thresholds). Ticks up to the current temperature
/// light up fully, so the ring doubles as a level meter, and the one under
/// the pointer stretches toward it.
class _DialLivePainter extends CustomPainter {
  _DialLivePainter({
    required this.value,
    required this.focus,
    required this.lit,
    required this.cold,
    required this.hot,
    required this.color,
    required this.wave,
    required this.c,
  });

  final double? value;

  /// Where the lit band sits, in °C. Trails [value] slightly.
  final double focus;

  /// Overall strength of the lit band, 0–1.
  final double lit;
  final double cold;
  final double hot;
  final Color color;
  final double wave;
  final AppColors c;

  static const _start = math.pi * 0.75;
  static const _sweep = math.pi * 1.5;

  double get _lo => cold - 10;
  double get _hi => hot + 10;
  double _frac(double v) => ((v - _lo) / (_hi - _lo)).clamp(0.0, 1.0);

  static double _smooth(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Color for a temperature on the scale.
  Color _scale(double temp) {
    final toNormal = _smooth(cold - 1.5, cold + 1.5, temp);
    final toHot = _smooth(hot - 1.5, hot + 1.5, temp);
    return Color.lerp(Color.lerp(c.cold, c.normal, toNormal), c.hot, toHot)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    final r = size.width / 2;
    final dark = c.dark;
    Offset polar(double radius, double a) =>
        o + Offset(math.cos(a), math.sin(a)) * radius;

    final n = _Dial.ticks;
    final step = (_hi - _lo) / (n - 1);
    final focusF = _frac(focus);
    final off = dark ? const Color(0xFF2A2E34) : const Color(0xFFD9DDE3);
    final cap = Paint()..strokeCap = StrokeCap.round;
    final shade = Paint()
      ..strokeCap = StrokeCap.round
      ..color = c.shadow.withValues(alpha: dark ? 0.5 : 0.12)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.012);

    for (var i = 0; i < n; i++) {
      final f = i / (n - 1);
      final temp = _lo + step * i;
      final a = _start + _sweep * f;
      // Level meter: lit up to the current temperature, soft across one tick.
      final on = value == null
          ? 0.0
          : ((value! - temp) / step + 0.5).clamp(0.0, 1.0);
      // The tick under the pointer stretches toward it and brightens.
      final d = (f - focusF) * (n - 1) / 1.2;
      final near = lit * math.exp(-d * d);
      final col = Color.lerp(
        Color.lerp(off, _scale(temp), 0.35)!,
        _scale(temp),
        math.max(on, near),
      )!;
      final inner = r * (_Dial.tickIn - 0.03 * near);
      final outer = r * _Dial.tickOut;
      final width = r * _Dial.tickWidth * (1 + 0.25 * near);
      final p1 = polar(inner, a), p2 = polar(outer, a);
      canvas.drawLine(
        p1 + Offset(0, r * 0.012),
        p2 + Offset(0, r * 0.012),
        shade..strokeWidth = width,
      );
      canvas.drawLine(
        p1,
        p2,
        cap
          ..strokeWidth = width
          ..color = col,
      );
    }

    // COLD / HOT: centred under each end tick, a fixed gap below its
    // lowest point, so they never touch the ticks at any dial size.
    for (final (name, limit, col, end) in [
      ('COLD', '≤ ${cold.toStringAsFixed(0)}°', c.cold, _start),
      ('HOT', '≥ ${hot.toStringAsFixed(0)}°', c.hot, _start + _sweep),
    ]) {
      final pIn = polar(r * _Dial.tickIn, end);
      final pOut = polar(r * _Dial.tickOut, end);
      final lowest = math.max(pIn.dy, pOut.dy) + r * _Dial.tickWidth / 2;
      _label(
        canvas,
        name,
        limit,
        col,
        Offset((pIn.dx + pOut.dx) / 2, lowest + r * 0.07),
        r,
      );
    }

    if (wave > 0 && wave < 1) {
      final e = Curves.easeOutCubic.transform(wave);
      canvas.drawCircle(
        o,
        r * _Dial.ringOut + r * 0.3 * e,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * (1 - e) + 0.5
          ..color = color.withValues(alpha: 0.55 * (1 - e)),
      );
    }

    if (value == null) return;
    // Pointer: a small rounded triangle that rotates to the value.
    final a = _start + _sweep * _frac(value!);
    final tip = polar(r * _Dial.pointerTip, a);
    final across =
        Offset(-math.sin(a), math.cos(a)) * (r * _Dial.pointerHalfWidth);
    final base = polar(r * _Dial.pointerBase, a);
    final tri = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(base.dx + across.dx, base.dy + across.dy)
      ..lineTo(base.dx - across.dx, base.dy - across.dy)
      ..close();
    canvas.drawPath(
      tri.shift(Offset(0, r * 0.012)),
      Paint()
        ..color = c.shadow.withValues(alpha: dark ? 0.6 : 0.22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.012),
    );
    final body = Paint()
      ..color = dark ? c.text : const Color(0xFF1B1F24)
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(tri, body);
    canvas.drawPath(
      tri,
      body
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.012,
    );
  }

  /// Two lines centred on [topCenter]: the zone name, then its limit.
  void _label(
    Canvas canvas,
    String name,
    String limit,
    Color col,
    Offset topCenter,
    double r,
  ) {
    final fs = (r * 0.068).clamp(10.0, 13.0);
    // All-caps get +8% tracking (mobile-design quality bars: +5–10%).
    final track = fs * 0.08;
    final head = TextPainter(
      text: TextSpan(
        text: name,
        style: AppText.caption.copyWith(
          color: col,
          fontSize: fs,
          fontWeight: FontWeight.w700,
          letterSpacing: track,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final sub = TextPainter(
      text: TextSpan(
        text: limit,
        style: AppText.caption.copyWith(color: c.textFaint, fontSize: fs),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Tracking adds space after the last letter too; leave it out when
    // centring so the word sits optically centred.
    head.paint(
      canvas,
      Offset(topCenter.dx - (head.width - track) / 2, topCenter.dy),
    );
    sub.paint(
      canvas,
      Offset(
        topCenter.dx - sub.width / 2,
        topCenter.dy + head.height + r * 0.015,
      ),
    );
  }

  @override
  bool shouldRepaint(_DialLivePainter old) =>
      old.value != value ||
      old.focus != focus ||
      old.lit != lit ||
      old.cold != cold ||
      old.hot != hot ||
      old.color != color ||
      old.wave != wave ||
      old.c != c;
}

// ─────────────────────────── Animated status icon ────────────────────────────

/// HOT: the flame flickers. COLD: the snowflake turns and twinkles.
/// NORMAL: a still check. Each motion loops seamlessly (whole-number cycles
/// per period) and runs only while that state is live.
class AnimatedStatusIcon extends StatefulWidget {
  const AnimatedStatusIcon({
    super.key,
    required this.status,
    required this.size,
    required this.color,
  });

  final String status;
  final double size;
  final Color color;

  @override
  State<AnimatedStatusIcon> createState() => _AnimatedStatusIconState();
}

class _AnimatedStatusIconState extends State<AnimatedStatusIcon>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(AnimatedStatusIcon old) {
    super.didUpdateWidget(old);
    if (old.status != widget.status) _sync();
  }

  void _sync() {
    final ms = switch (widget.status) {
      'HOT' => 1600,
      'COLD' => 8000,
      _ => 0,
    };
    if (ms == 0 || MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
      _c.value = 0;
      return;
    }
    _c
      ..duration = Duration(milliseconds: ms)
      ..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final icon = Icon(
      statusIcon(status),
      size: widget.size,
      color: widget.color,
      shadows: status == 'NORMAL'
          ? null
          : [
              Shadow(
                color: widget.color.withValues(alpha: 0.6),
                blurRadius: widget.size * 0.6,
              ),
            ],
    );
    if (status == 'NORMAL') return icon;
    return AnimatedBuilder(
      animation: _c,
      child: icon,
      builder: (context, child) {
        final u = _c.value * 2 * math.pi;
        if (status == 'HOT') {
          // Flicker: uneven stretch from the base plus a slight sway.
          final sy = 1 + 0.08 * math.sin(2 * u) + 0.04 * math.sin(5 * u + 1);
          final sx = 1 - 0.05 * math.sin(3 * u + 0.6);
          return Transform(
            alignment: Alignment.bottomCenter,
            transform: Matrix4.diagonal3Values(sx, sy, 1)
              ..rotateZ(0.06 * math.sin(u)),
            child: child,
          );
        }
        // Slow turn with a gentle twinkle.
        return Transform.rotate(
          angle: u,
          child: Transform.scale(
            scale: 1 + 0.07 * math.sin(4 * u),
            child: child,
          ),
        );
      },
    );
  }
}

// ──────────────────────────── Weather effects ────────────────────────────────

/// Full-screen ambience behind the home screen: a frosty edge tint and
/// falling snow when COLD; a heat glow, blurred smoke haze rising from the
/// bottom and sweat droplets when HOT. One ticker drives it all and only
/// runs while an effect is visible. Reduced motion shows a still frame.
class WeatherEffects extends StatefulWidget {
  const WeatherEffects({super.key, required this.status});

  /// 'HOT' or 'COLD' shows that effect; anything else fades it out.
  final String? status;

  @override
  State<WeatherEffects> createState() => _WeatherEffectsState();
}

class _WeatherEffectsState extends State<WeatherEffects>
    with TickerProviderStateMixin {
  late final _cold = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  late final _hot = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late final _coldK = CurvedAnimation(
    parent: _cold,
    curve: Motion.out,
    reverseCurve: Motion.exit,
  );
  late final _hotK = CurvedAnimation(
    parent: _hot,
    curve: Motion.out,
    reverseCurve: Motion.exit,
  );
  final _time = ValueNotifier<double>(0);
  double _base = 0;
  late final Ticker _ticker = createTicker(
    (e) => _time.value = _base + e.inMicroseconds / 1e6,
  );
  final _particles = _Particles(math.Random(7));
  bool _reduce = false;

  @override
  void initState() {
    super.initState();
    _cold.addListener(_syncTicker);
    _hot.addListener(_syncTicker);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    _apply();
  }

  @override
  void didUpdateWidget(WeatherEffects old) {
    super.didUpdateWidget(old);
    if (old.status != widget.status) _apply();
  }

  void _apply() {
    final s = widget.status;
    s == 'COLD' ? _cold.forward() : _cold.reverse();
    s == 'HOT' ? _hot.forward() : _hot.reverse();
  }

  void _syncTicker() {
    final visible = _cold.value > 0 || _hot.value > 0;
    if (visible && !_reduce && !_ticker.isActive) {
      _ticker.start();
    } else if (!visible && _ticker.isActive) {
      _base = _time.value;
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _coldK.dispose();
    _hotK.dispose();
    _cold.dispose();
    _hot.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _WeatherPainter(
                  time: _time,
                  cold: _coldK,
                  hot: _hotK,
                  c: c,
                  p: _particles,
                ),
              ),
            ),
          ),
          // Smoke haze: soft shapes run through a real Gaussian blur. The
          // blur layer only exists while HOT is showing, and covers the
          // lower part of the screen where the smoke lives.
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _hot,
              builder: (context, _) {
                if (_hot.value == 0) return const SizedBox.shrink();
                return RepaintBoundary(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: FractionallySizedBox(
                      heightFactor: 0.7,
                      widthFactor: 1,
                      child: _Haze(time: _time, k: _hotK, c: c, p: _particles),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Two blurred passes, like a progressive blur: a heavy fog bank hugging
/// the bottom edge and lighter, more defined plumes rising out of it.
class _Haze extends StatelessWidget {
  const _Haze({
    required this.time,
    required this.k,
    required this.c,
    required this.p,
  });

  final ValueListenable<double> time;
  final Animation<double> k;
  final AppColors c;
  final _Particles p;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
            child: CustomPaint(
              painter: _SmokePainter(time, k, c, p, fog: true),
            ),
          ),
        ),
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: CustomPaint(
              painter: _SmokePainter(time, k, c, p, fog: false),
            ),
          ),
        ),
      ],
    );
  }
}

class _SmokePainter extends CustomPainter {
  _SmokePainter(this.time, this.k, this.c, this.p, {required this.fog})
    : super(repaint: Listenable.merge([time, k]));

  final ValueListenable<double> time;
  final Animation<double> k;
  final AppColors c;
  final _Particles p;
  final bool fog;

  @override
  void paint(Canvas canvas, Size s) {
    final t = time.value;
    final a0 = k.value;
    if (a0 <= 0) return;
    final smoke = c.dark ? const Color(0xFFCBC2B8) : const Color(0xFF8C847C);
    final warm = c.hot;
    final paint = Paint();

    if (fog) {
      // Fog bank: wide, slow-drifting ellipses along the bottom, warmed
      // slightly by the heat.
      for (var i = 0; i < 6; i++) {
        final ph = i * 1.7;
        final cx = s.width * (i / 5) + math.sin(t * 0.18 + ph) * 40;
        final cy = s.height * (0.92 - 0.05 * math.sin(t * 0.25 + ph));
        final w = s.width * (0.55 + 0.1 * math.sin(t * 0.3 + ph));
        final h = s.height * 0.22;
        final col = Color.lerp(smoke, warm, 0.25)!;
        paint.color = col.withValues(alpha: (c.dark ? 0.32 : 0.26) * a0);
        canvas.drawOval(
          Rect.fromCenter(center: Offset(cx, cy), width: w, height: h),
          paint,
        );
      }
      return;
    }

    // Plumes: each one a short chain of puffs that rises, swells and thins
    // out, swaying as it goes. The blur melts the chain into a wisp.
    for (final pf in p.puffs) {
      final u = ((t + pf.phase) % pf.life) / pf.life;
      final fade = math.sin(math.pi * u);
      for (var j = 0; j < 4; j++) {
        final v = (u - j * 0.06).clamp(0.0, 1.0);
        final sway = math.sin(t * 0.6 + pf.x * 9 + j * 0.8) * (14 + 30 * v);
        final x = pf.x * s.width + pf.drift * v + sway;
        final y = s.height * (1.05 - 0.95 * v);
        final r = (18 + 70 * v) * (0.7 + 0.6 * pf.size);
        paint.color = smoke.withValues(
          alpha: (c.dark ? 0.2 : 0.17) * fade * (1 - j * 0.18) * a0,
        );
        canvas.drawCircle(Offset(x, y), r, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SmokePainter old) => old.c != c || old.fog != fog;
}

class _Flake {
  _Flake(math.Random r)
    : x = r.nextDouble(),
      y = r.nextDouble(),
      depth = r.nextDouble(),
      phase = r.nextDouble() * math.pi * 2,
      spin = r.nextDouble() * 2 - 1;
  final double x, y, depth, phase, spin;
}

class _Puff {
  _Puff(math.Random r)
    : x = r.nextDouble(),
      life = 7 + 5 * r.nextDouble(),
      phase = r.nextDouble() * 12,
      size = r.nextDouble(),
      drift = (r.nextDouble() - 0.5) * 90;
  final double x, life, phase, size, drift;
}

class _Drop {
  _Drop(math.Random r)
    // Beads along the screen sides, where condensation on glass runs,
    // clear of the header buttons and the dial.
    : x = r.nextBool()
          ? 0.03 + 0.15 * r.nextDouble()
          : 0.82 + 0.15 * r.nextDouble(),
      y = 0.16 + 0.55 * r.nextDouble(),
      life = 3.5 + 2.5 * r.nextDouble(),
      phase = r.nextDouble() * 6,
      radius = 3 + 4 * r.nextDouble(),
      fall = 70 + 170 * r.nextDouble();
  final double x, y, life, phase, radius, fall;
}

/// Seeded once, so the scene is stable from frame to frame.
class _Particles {
  _Particles(math.Random r)
    : flakes = List.generate(46, (_) => _Flake(r)),
      puffs = List.generate(11, (_) => _Puff(r)),
      drops = List.generate(12, (_) => _Drop(r));

  final List<_Flake> flakes;
  final List<_Puff> puffs;
  final List<_Drop> drops;
}

class _WeatherPainter extends CustomPainter {
  _WeatherPainter({
    required this.time,
    required this.cold,
    required this.hot,
    required this.c,
    required this.p,
  }) : super(repaint: Listenable.merge([time, cold, hot]));

  final ValueListenable<double> time;
  final Animation<double> cold;
  final Animation<double> hot;
  final AppColors c;
  final _Particles p;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    if (cold.value > 0) _paintCold(canvas, size, t, cold.value);
    if (hot.value > 0) _paintHot(canvas, size, t, hot.value);
  }

  // ── Cold: frosty edge tint and falling snow. ──

  void _paintCold(Canvas canvas, Size s, double t, double k) {
    final ice = c.dark ? const Color(0xFFCFEBFF) : c.cold;
    _edgeGlow(canvas, s, ice, top: 0.2 * k, side: 0.14 * k, bottom: 0.2 * k);

    final snow = c.dark ? const Color(0xFFEFF8FF) : c.cold;
    final arm = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.2;
    for (final f in p.flakes) {
      // Depth drives speed, size and opacity: a parallax of near and far snow.
      final speed = 16 + 46 * f.depth;
      final y = (f.y * (s.height + 40) + t * speed) % (s.height + 40) - 20;
      final x =
          f.x * s.width +
          math.sin(t * (0.4 + 0.6 * f.depth) + f.phase) * (6 + 18 * f.depth);
      final r = 1.4 + 4.2 * f.depth;
      final a = (0.3 + 0.6 * f.depth) * k;
      if (f.depth > 0.6) {
        // Near flakes are drawn as six-armed crystals that slowly spin.
        arm.color = snow.withValues(alpha: a);
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(t * 0.6 * f.spin + f.phase);
        for (var i = 0; i < 6; i++) {
          canvas.drawLine(Offset.zero, Offset(0, -r * 1.8), arm);
          canvas.drawLine(
            Offset(0, -r * 1.1),
            Offset(r * 0.55, -r * 1.55),
            arm,
          );
          canvas.drawLine(
            Offset(0, -r * 1.1),
            Offset(-r * 0.55, -r * 1.55),
            arm,
          );
          canvas.rotate(math.pi / 3);
        }
        canvas.restore();
      } else {
        canvas.drawCircle(
          Offset(x, y),
          r * 0.7,
          Paint()..color = snow.withValues(alpha: a),
        );
      }
    }
  }

  // ── Hot: heat glow from below and sweat beading and running. ──
  // (The smoke haze is a separate blurred layer: see _Haze.)

  void _paintHot(Canvas canvas, Size s, double t, double k) {
    final pulse = 1 + 0.15 * math.sin(t * 1.4);
    _edgeGlow(
      canvas,
      s,
      c.hot,
      top: 0.08 * k,
      side: 0.1 * k,
      bottom: 0.2 * k * pulse,
    );

    final body = c.dark ? Colors.white : c.text;
    for (final d in p.drops) {
      final u = ((t + d.phase) % d.life) / d.life;
      final form = (u / 0.18).clamp(0.0, 1.0);
      final slide = ((u - 0.18) / 0.7).clamp(0.0, 1.0);
      final fade = 1 - ((u - 0.88) / 0.12).clamp(0.0, 1.0);
      final a = k * fade * Curves.easeOut.transform(form);
      if (a <= 0.01) continue;
      final rr = d.radius * (0.4 + 0.6 * Curves.easeOut.transform(form));
      final x = d.x * s.width;
      final y0 = d.y * s.height;
      final y = y0 + d.fall * slide * slide; // gravity: speeds up as it runs
      if (slide > 0) {
        // Short tapered streak right behind the drop, not the whole path.
        final tail = math.max(y0, y - rr * 9);
        canvas.drawLine(
          Offset(x, tail),
          Offset(x, y - rr),
          Paint()
            ..strokeWidth = rr * 0.5
            ..strokeCap = StrokeCap.round
            ..shader =
                LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    body.withValues(alpha: 0),
                    body.withValues(alpha: 0.12 * a),
                  ],
                ).createShader(
                  Rect.fromPoints(Offset(x - 1, tail), Offset(x + 1, y)),
                ),
        );
      }
      // Teardrop: pointed top, round bottom.
      final drop = Path()
        ..moveTo(x, y - rr * 2.1)
        ..quadraticBezierTo(x + rr * 1.05, y - rr * 0.6, x + rr, y)
        ..arcToPoint(Offset(x - rr, y), radius: Radius.circular(rr))
        ..quadraticBezierTo(x - rr * 1.05, y - rr * 0.6, x, y - rr * 2.1)
        ..close();
      canvas.drawPath(
        drop,
        Paint()..color = body.withValues(alpha: (c.dark ? 0.1 : 0.06) * a),
      );
      canvas.drawPath(
        drop,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = body.withValues(alpha: (c.dark ? 0.38 : 0.25) * a),
      );
      canvas.drawCircle(
        Offset(x - rr * 0.35, y - rr * 0.35),
        rr * 0.28,
        Paint()..color = Colors.white.withValues(alpha: 0.85 * a),
      );
    }
  }

  /// Color soaking in from the screen edges.
  void _edgeGlow(
    Canvas canvas,
    Size s,
    Color color, {
    required double top,
    required double side,
    required double bottom,
  }) {
    void band(Rect rect, Alignment from, Alignment to, double a) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: from,
            end: to,
            colors: [
              color.withValues(alpha: a.clamp(0.0, 1.0)),
              color.withValues(alpha: 0),
            ],
          ).createShader(rect),
      );
    }

    band(
      Rect.fromLTWH(0, 0, s.width, 120),
      Alignment.topCenter,
      Alignment.bottomCenter,
      top,
    );
    band(
      Rect.fromLTWH(0, s.height - 240, s.width, 240),
      Alignment.bottomCenter,
      Alignment.topCenter,
      bottom,
    );
    band(
      Rect.fromLTWH(0, 0, 60, s.height),
      Alignment.centerLeft,
      Alignment.centerRight,
      side,
    );
    band(
      Rect.fromLTWH(s.width - 60, 0, 60, s.height),
      Alignment.centerRight,
      Alignment.centerLeft,
      side,
    );
  }

  @override
  bool shouldRepaint(_WeatherPainter old) => old.c != c;
}

// ───────────────────────────────── HistoryPage ───────────────────────────────

/// The live graph on top, then every saved event grouped by day.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.monitor});

  final Monitor monitor;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

sealed class _Row {}

class _DayRow extends _Row {
  _DayRow(this.label);
  final String label;
}

class _EventRow extends _Row {
  _EventRow(this.event, {required this.first, required this.last});
  final TempEvent event;
  final bool first;
  final bool last;
}

class _HistoryPageState extends State<HistoryPage> {
  String? _filter;
  List<TempEvent> _events = const [];
  Map<String, int> _counts = const {};
  bool _loaded = false;
  int _seenVersion = -1;

  Monitor get m => widget.monitor;
  int get _total => _counts.values.fold(0, (a, b) => a + b);

  @override
  void initState() {
    super.initState();
    m.addListener(_onMonitor);
    _load();
  }

  @override
  void dispose() {
    m.removeListener(_onMonitor);
    super.dispose();
  }

  void _onMonitor() {
    if (m.dbVersion != _seenVersion) _load();
  }

  Future<void> _load() async {
    _seenVersion = m.dbVersion;
    final events = await m.db.list(status: _filter);
    final counts = await m.db.counts();
    if (!mounted) return;
    setState(() {
      _events = events;
      _counts = counts;
      _loaded = true;
    });
  }

  void _setFilter(String? f) {
    if (f == _filter) return;
    setState(() => _filter = f);
    _load();
  }

  Future<void> _confirmClear() async {
    final c = context.c;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete all events?'),
        content: Text(
          'This removes $_total ${_total == 1 ? 'event' : 'events'} from this '
          "phone. It can't be undone.",
          style: context.t.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom(foregroundColor: c.textDim),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: c.hot),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await m.clearHistory();
  }

  List<_Row> _rows() {
    final now = DateTime.now();
    final rows = <_Row>[];
    String? day;
    for (var i = 0; i < _events.length; i++) {
      final e = _events[i];
      final label = formatDay(DateTime.fromMillisecondsSinceEpoch(e.ts), now);
      final next = i + 1 < _events.length
          ? formatDay(
              DateTime.fromMillisecondsSinceEpoch(_events[i + 1].ts),
              now,
            )
          : null;
      if (label != day) rows.add(_DayRow(label));
      rows.add(_EventRow(e, first: label != day, last: next != label));
      day = label;
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final rows = _rows();
    return Scaffold(
      backgroundColor: c.bg,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverAppBar.large(
            backgroundColor: c.bg,
            // The large app bar insets its title by 16; nudge it to the 20 grid.
            title: const Padding(
              padding: EdgeInsetsDirectional.only(start: _pagePadding - 16),
              child: Text('History'),
            ),
            actions: [
              IconButton(
                tooltip: 'Delete all events',
                onPressed: _total == 0 ? null : _confirmClear,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
              const SizedBox(width: 8),
            ],
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              _pagePadding,
              4,
              _pagePadding,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: _Reveal(
                child: ListenableBuilder(
                  listenable: m,
                  builder: (context, _) => _ChartCard(
                    samples: m.samples,
                    tick: m.sampleTick,
                    reading: m.reading,
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                _pagePadding + 4,
                28,
                _pagePadding,
                10,
              ),
              child: Text('Events', style: t.label),
            ),
          ),
          SliverToBoxAdapter(
            child: _FilterBar(
              selected: _filter,
              counts: _counts,
              total: _total,
              onSelect: _setFilter,
            ),
          ),
          if (!_loaded)
            const SliverToBoxAdapter()
          else if (_events.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  _pagePadding,
                  16,
                  _pagePadding,
                  32,
                ),
                child: _filter == null
                    ? const _EmptyState(
                        icon: Icons.notifications_none_rounded,
                        title: 'No events yet',
                        body:
                            'Each time the temperature leaves or returns '
                            'to your alarm range, it is saved here.',
                      )
                    : _EmptyState(
                        icon: statusIcon(_filter!),
                        color: c.status(_filter!),
                        title:
                            'No ${statusLabel(_filter!).toLowerCase()} events',
                        body: 'Nothing has been recorded for this filter yet.',
                      ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                _pagePadding,
                0,
                _pagePadding,
                32 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final child = switch (rows[i]) {
                    _DayRow(:final label) => Padding(
                      padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
                      child: Text(label, style: t.caption),
                    ),
                    _EventRow(:final event, :final first, :final last) =>
                      _HistoryTile(event: event, first: first, last: last),
                  };
                  // Only the first screenful animates in, so scrolling stays calm.
                  if (i >= 10) return child;
                  return _Reveal(
                    key: ValueKey('$_filter-$i-${rows.length}'),
                    index: i ~/ 2,
                    child: child,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    required this.event,
    required this.first,
    required this.last,
  });

  final TempEvent event;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    const r = Radius.circular(20);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.c.surface,
        borderRadius: BorderRadius.vertical(
          top: first ? r : Radius.zero,
          bottom: last ? r : Radius.zero,
        ),
        boxShadow: _cardShadow(context.c),
      ),
      child: Column(
        children: [
          if (!first) const _InsetDivider(),
          EventTile(event: event, showDate: false),
        ],
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.selected,
    required this.counts,
    required this.total,
    required this.onSelect,
  });

  final String? selected;
  final Map<String, int> counts;
  final int total;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(_pagePadding, 0, _pagePadding, 4),
      child: Row(
        children: [
          for (final s in const [null, 'HOT', 'COLD', 'NORMAL']) ...[
            _FilterChip(
              label: s == null ? 'All' : statusLabel(s),
              count: s == null ? total : counts[s] ?? 0,
              dot: s == null ? null : c.status(s),
              selected: selected == s,
              onTap: () => onSelect(s),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.count,
    required this.dot,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color? dot;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    // Selected chips fill with their status color ("All" fills with text color).
    final accent = dot ?? c.text;
    final onAccent = c.dark ? c.bg : Colors.white;
    final fg = selected ? onAccent : c.text;
    return Pressable(
      onTap: onTap,
      semanticLabel: '$label, $count events${selected ? ', selected' : ''}',
      child: AnimatedContainer(
        duration: Motion.quick,
        curve: Motion.out,
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: selected ? accent : c.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: selected ? accent : c.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot != null) ...[
              AnimatedContainer(
                duration: Motion.quick,
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: selected ? onAccent : dot,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
            ],
            AnimatedDefaultTextStyle(
              duration: Motion.quick,
              style: t.label.copyWith(color: fg),
              child: Text(label),
            ),
            const SizedBox(width: 6),
            AnimatedDefaultTextStyle(
              duration: Motion.quick,
              style: t.caption.copyWith(
                color: selected ? onAccent.withValues(alpha: 0.7) : accent,
              ),
              child: Text('$count'),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────────── SettingsPage ──────────────────────────────

/// Alarm range, theme, and the device details that used to sit on Home.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.monitor,
    required this.settings,
    this.background,
  });

  final Monitor monitor;
  final AppSettings settings;
  final BackgroundAlerts? background;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    return Scaffold(
      backgroundColor: c.bg,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverAppBar.large(
            backgroundColor: c.bg,
            title: const Padding(
              padding: EdgeInsetsDirectional.only(start: _pagePadding - 16),
              child: Text('Settings'),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              _pagePadding,
              0,
              _pagePadding,
              32 + MediaQuery.paddingOf(context).bottom,
            ),
            sliver: SliverToBoxAdapter(
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  monitor,
                  settings.theme,
                  ?background?.enabled,
                  ?background?.allowed,
                  ?background?.widgets,
                ]),
                builder: (context, _) {
                  final r = monitor.reading;
                  final bg = background;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _SectionLabel('Alarm'),
                      _Reveal(
                        child: _Group(
                          children: [
                            _SettingsRow(
                              icon: Icons.tune_rounded,
                              color: c.normal,
                              title: 'Alarm range',
                              subtitle: r == null
                                  ? 'Connect to the sensor to change it'
                                  : 'When the alarm goes off',
                              value: r == null
                                  ? null
                                  : TextSpan(
                                      children: [
                                        TextSpan(
                                          text: '${r.cold.toStringAsFixed(0)}°',
                                          style: TextStyle(color: c.cold),
                                        ),
                                        TextSpan(
                                          text: ' – ',
                                          style: TextStyle(color: c.textFaint),
                                        ),
                                        TextSpan(
                                          text: '${r.hot.toStringAsFixed(0)}°',
                                          style: TextStyle(color: c.hot),
                                        ),
                                      ],
                                    ),
                              onTap: r == null
                                  ? null
                                  : () => showThresholdSheet(context, monitor),
                            ),
                          ],
                        ),
                      ),
                      if (bg != null) ...[
                        const _SectionLabel('Background'),
                        _Reveal(
                          index: 1,
                          child: _BackgroundGroup(
                            monitor: monitor,
                            background: bg,
                          ),
                        ),
                      ],
                      const _SectionLabel('Appearance'),
                      _Reveal(
                        index: 2,
                        child: _Group(
                          children: [
                            _SettingsRow(
                              icon: _themeIcon(settings.theme.value),
                              color: c.bluetooth,
                              title: 'Theme',
                              value: TextSpan(
                                text: _themeLabel(settings.theme.value),
                              ),
                              onTap: () => showThemeSheet(context, settings),
                            ),
                          ],
                        ),
                      ),
                      const _SectionLabel('Devices'),
                      _Reveal(
                        index: 3,
                        child: _Group(
                          children: [
                            _SettingsRow(
                              icon: Icons.speaker_rounded,
                              color: c.bluetooth,
                              title: 'Speaker',
                              subtitle: monitor.pendingSpeaker != null
                                  ? 'Connecting…'
                                  : (r?.speaker ?? false)
                                  ? 'Connected · voice alerts play here'
                                  : 'Not connected',
                              value: TextSpan(
                                text: (r?.speakerName ?? '').isEmpty
                                    ? 'Pair'
                                    : r!.speakerName,
                              ),
                              onTap: () => showSpeakerSheet(context, monitor),
                            ),
                            _SettingsRow(
                              icon: Icons.wifi_rounded,
                              color: c.normal,
                              title: 'Sensor address',
                              subtitle: monitor.demo
                                  ? 'Demo data'
                                  : switch (monitor.sensorHost) {
                                      null => 'Searching…',
                                      '192.168.4.1' => 'TempAlarm hotspot',
                                      _ => 'Same WiFi as this phone',
                                    },
                              value: TextSpan(
                                text: monitor.demo
                                    ? '—'
                                    : monitor.sensorHost ?? '—',
                              ),
                            ),
                            _SettingsRow(
                              icon: (r?.sensor ?? true)
                                  ? Icons.water_rounded
                                  : Icons.sensors_off_rounded,
                              color: (r?.sensor ?? true) ? c.cold : c.hot,
                              title: 'Water probe',
                              subtitle: 'DS18B20 sensor',
                              value: TextSpan(
                                text: r == null
                                    ? 'Unknown'
                                    : r.sensor
                                    ? 'OK'
                                    : 'Missing',
                                style: TextStyle(
                                  color: r == null
                                      ? c.textFaint
                                      : r.sensor
                                      ? c.normal
                                      : c.hot,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (monitor.demo) ...[
                        const _SectionLabel('Demo'),
                        _Reveal(
                          index: 4,
                          child: _Group(
                            children: [
                              _SettingsRow(
                                icon: Icons.play_circle_outline_rounded,
                                color: c.textDim,
                                title: 'Demo data is on',
                                subtitle: 'Readings are simulated',
                                trailing: TextButton(
                                  onPressed: () => monitor.setDemo(false),
                                  style: TextButton.styleFrom(
                                    foregroundColor: c.hot,
                                  ),
                                  child: const Text('Exit demo'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 28),
                      Center(
                        child: Text(
                          'SafeDegrees · sensor at 192.168.4.1',
                          style: t.caption,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Background alarms switch, the home-screen widget, and how to keep both
/// working (leave the app in Recents).
class _BackgroundGroup extends StatelessWidget {
  const _BackgroundGroup({required this.monitor, required this.background});

  final Monitor monitor;
  final BackgroundAlerts background;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final on = background.enabled.value;
    final blocked = on && background.allowed.value == false;
    final added = background.widgets.value > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Group(
          children: [
            _SettingsRow(
              icon: blocked
                  ? Icons.notifications_off_rounded
                  : Icons.notifications_active_rounded,
              color: blocked ? c.hot : c.normal,
              title: 'Background alarms',
              subtitle: !on
                  ? 'Only while SafeDegrees is open'
                  : blocked
                  ? 'Notifications are off · tap to allow'
                  : 'Rings and notifies from your recent apps',
              trailing: Switch.adaptive(
                value: on,
                activeTrackColor: c.normal,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  background.setEnabled(v);
                },
              ),
              onTap: blocked
                  ? background.requestPermission
                  : () => background.setEnabled(!on),
            ),
            _SettingsRow(
              icon: Icons.widgets_rounded,
              color: c.cold,
              title: 'Home screen widget',
              subtitle: BackgroundAlerts.widgetSupported
                  ? 'Live temperature without opening the app'
                  : 'Available on Android',
              value: BackgroundAlerts.widgetSupported
                  ? TextSpan(
                      text: added ? 'Added' : 'Add',
                      style: added ? TextStyle(color: c.normal) : null,
                    )
                  : null,
              onTap: BackgroundAlerts.widgetSupported
                  ? () => showWidgetSheet(context, monitor, background)
                  : null,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 16, color: c.textFaint),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Leave SafeDegrees in your recent apps to keep alarms on. '
                  'If you swipe it away, alarms stop and your phone will '
                  'tell you.',
                  style: t.caption,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _themeLabel(ThemeMode m) => switch (m) {
  ThemeMode.system => 'System',
  ThemeMode.light => 'Light',
  ThemeMode.dark => 'Dark',
};

IconData _themeIcon(ThemeMode m) => switch (m) {
  ThemeMode.system => Icons.brightness_auto_rounded,
  ThemeMode.light => Icons.light_mode_rounded,
  ThemeMode.dark => Icons.dark_mode_rounded,
};

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
    child: Text(text, style: context.t.caption),
  );
}

/// Inset grouped list: rows on one card, hairlines between them.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return _Card(
      padding: EdgeInsets.zero,
      radius: 20,
      child: Column(
        children: [
          for (final (i, row) in children.indexed) ...[
            if (i > 0) const _InsetDivider(indent: 62),
            row,
          ],
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final TextSpan? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(
          children: [
            _IconBadge(icon: icon, color: color, size: 34),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: t.label),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!, style: t.caption),
                  ],
                ],
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 8),
              // Capped, so labels get the room and values never wrap them.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text.rich(
                  value!,
                  style: t.label.copyWith(
                    color: c.textDim,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
            if (trailing != null)
              trailing!
            else if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 22, color: c.textFaint),
            ] else
              // Info-only rows keep the chevron's space so values line up.
              const SizedBox(width: 26),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Pressable(
      onTap: onTap,
      scale: 0.985,
      semanticLabel: title,
      child: row,
    );
  }
}

// ──────────────────────────────── Widget sheet ───────────────────────────────

/// Live preview of the Android home-screen widget, and the button that asks
/// the launcher to place it.
Future<void> showWidgetSheet(
  BuildContext context,
  Monitor monitor,
  BackgroundAlerts background,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 320),
      reverseDuration: Duration(milliseconds: 200),
    ),
    builder: (_) => _WidgetSheet(monitor: monitor, background: background),
  );
}

class _WidgetSheet extends StatelessWidget {
  const _WidgetSheet({required this.monitor, required this.background});

  final Monitor monitor;
  final BackgroundAlerts background;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        _pagePadding,
        0,
        _pagePadding,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([
          monitor,
          background.widgets,
          background.enabled,
        ]),
        builder: (context, _) {
          final added = background.widgets.value > 0;
          final snapshot = widgetSnapshot(
            reading: monitor.reading,
            link: monitor.link,
            demo: monitor.demo,
            now: DateTime.now(),
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Home screen widget', style: t.title),
              const SizedBox(height: 6),
              Text(
                'See the water temperature at a glance. It updates every '
                '2 seconds while SafeDegrees is open or in your recent apps.',
                style: t.body,
              ),
              const SizedBox(height: 20),
              _Reveal(child: _WidgetStage(snapshot: snapshot)),
              const SizedBox(height: 20),
              if (!background.enabled.value) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 16, color: c.hot),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Background alarms are off, so the widget only '
                        'updates while the app is open.',
                        style: t.caption,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              AnimatedSwitcher(
                duration: Motion.state,
                switchInCurve: Motion.out,
                switchOutCurve: Motion.exit,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: ScaleTransition(
                    scale: Tween(begin: 0.96, end: 1.0).animate(a),
                    child: child,
                  ),
                ),
                child: added
                    ? const _WidgetAdded(key: ValueKey('added'))
                    : KeyedSubtree(
                        key: const ValueKey('add'),
                        child: _ActionButton(
                          icon: Icons.add_to_home_screen_rounded,
                          label: 'Add to home screen',
                          iconColor: c.normal,
                          onTap: background.canPinWidget
                              ? background.pinWidget
                              : null,
                        ),
                      ),
              ),
              const SizedBox(height: 10),
              Center(
                child: Text(
                  'Or long-press your home screen, tap Widgets, '
                  'then find SafeDegrees.',
                  textAlign: TextAlign.center,
                  style: t.caption,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _WidgetAdded extends StatelessWidget {
  const _WidgetAdded({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: c.normal.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_rounded, size: 18, color: c.normal),
          const SizedBox(width: 8),
          Text(
            'On your home screen',
            style: context.t.label.copyWith(color: c.normal),
          ),
        ],
      ),
    );
  }
}

/// A slice of home screen: the widget next to a few ghost app icons.
class _WidgetStage extends StatelessWidget {
  const _WidgetStage({required this.snapshot});

  final WidgetSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ghost = c.surface.withValues(alpha: c.dark ? 0.35 : 0.6);
    Widget icon() => Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: ghost,
        borderRadius: BorderRadius.circular(14),
      ),
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_cardRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(c.cold.withValues(alpha: 0.22), c.surfaceHigh),
            Color.alphaBlend(c.normal.withValues(alpha: 0.12), c.bg),
          ],
        ),
      ),
      child: Row(
        children: [
          _WidgetPreview(snapshot: snapshot),
          const Spacer(),
          Column(
            children: [
              Row(children: [icon(), const SizedBox(width: 14), icon()]),
              const SizedBox(height: 14),
              Row(children: [icon(), const SizedBox(width: 14), icon()]),
            ],
          ),
        ],
      ),
    );
  }
}

Color _toneColor(AppColors c, String tone) => switch (tone) {
  'hot' => c.hot,
  'cold' => c.cold,
  'normal' => c.normal,
  _ => c.textFaint,
};

/// Same layout as android/app/src/main/res/layout/temp_widget.xml. New values
/// roll in from below, so a changing reading reads as live.
class _WidgetPreview extends StatelessWidget {
  const _WidgetPreview({required this.snapshot});

  final WidgetSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final tone = _toneColor(c, snapshot.tone);
    final still = MediaQuery.disableAnimationsOf(context);
    final roll = still ? Duration.zero : Motion.state;
    Widget swap(Widget child) => AnimatedSwitcher(
      duration: roll,
      switchInCurve: Motion.out,
      switchOutCurve: Motion.exit,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.35),
            end: Offset.zero,
          ).animate(a),
          child: child,
        ),
      ),
      child: child,
    );
    return Semantics(
      label: 'Widget preview: ${snapshot.temp}, ${snapshot.status}',
      child: Container(
        width: 156,
        height: 156,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.line),
          boxShadow: _cardShadow(c),
        ),
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AnimatedContainer(
                    duration: Motion.state,
                    curve: Motion.out,
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: tone,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ClipRect(
                      child: swap(
                        Text(
                          snapshot.status,
                          key: ValueKey(snapshot.status),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.caption.copyWith(
                            color: tone,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              ClipRect(
                child: swap(
                  Text(
                    snapshot.temp,
                    key: ValueKey(snapshot.temp),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 38,
                      height: 1.05,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.8,
                      color: c.text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                snapshot.detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.caption,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ──────────────────────────────── Theme sheet ────────────────────────────────

Future<void> showThemeSheet(BuildContext context, AppSettings settings) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 320),
      reverseDuration: Duration(milliseconds: 200),
    ),
    builder: (_) => _ThemeSheet(settings: settings),
  );
}

class _ThemeSheet extends StatelessWidget {
  const _ThemeSheet({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        _pagePadding,
        0,
        _pagePadding,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: settings.theme,
        builder: (context, mode, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Theme', style: t.title),
            const SizedBox(height: 6),
            Text(
              'System follows your phone’s light or dark setting.',
              style: t.body,
            ),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, m) in ThemeMode.values.indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(
                    child: _ThemeOption(
                      mode: m,
                      selected: m == mode,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        settings.setTheme(m);
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final ThemeMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    return Pressable(
      onTap: onTap,
      semanticLabel:
          '${_themeLabel(mode)} theme${selected ? ', selected' : ''}',
      child: Column(
        children: [
          AnimatedContainer(
            duration: Motion.state,
            curve: Motion.out,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: selected ? c.normal : c.line,
                width: selected ? 2 : 1,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                aspectRatio: 0.66,
                child: CustomPaint(painter: _ThemePreviewPainter(mode)),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: Motion.state,
                curve: Motion.out,
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? c.normal : Colors.transparent,
                  border: Border.all(
                    color: selected ? c.normal : c.textFaint,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: c.dark ? c.bg : Colors.white,
                      )
                    : null,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _themeLabel(mode),
                  style: t.label,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A tiny phone showing the home screen in that theme (System: split).
class _ThemePreviewPainter extends CustomPainter {
  _ThemePreviewPainter(this.mode);

  final ThemeMode mode;

  void _phone(Canvas canvas, Size s, AppColors c) {
    canvas.drawRect(Offset.zero & s, Paint()..color = c.bg);
    // Header bar.
    final bar = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        s.width * 0.12,
        s.height * 0.08,
        s.width * 0.42,
        s.height * 0.045,
      ),
      const Radius.circular(3),
    );
    canvas.drawRRect(bar, Paint()..color = c.text.withValues(alpha: 0.8));
    // Dial with its shadow.
    final o = Offset(s.width / 2, s.height * 0.5);
    final r = s.width * 0.34;
    canvas.drawCircle(
      o + Offset(0, r * 0.12),
      r,
      Paint()
        ..color = c.shadow.withValues(alpha: c.dark ? 0.6 : 0.2)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.15),
    );
    canvas.drawCircle(
      o,
      r,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: c.dark
              ? const [Color(0xFF30353C), Color(0xFF0B0C0E)]
              : const [Color(0xFFFFFFFF), Color(0xFFD2D8E0)],
        ).createShader(Rect.fromCircle(center: o, radius: r)),
    );
    canvas.drawCircle(
      o,
      r * 0.8,
      Paint()
        ..color = c.dark ? const Color(0xFF101215) : const Color(0xFFEEF1F4),
    );
    canvas.drawArc(
      Rect.fromCircle(center: o, radius: r * 0.62),
      math.pi * 0.75,
      math.pi * 0.9,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.12
        ..strokeCap = StrokeCap.round
        ..color = c.normal,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    switch (mode) {
      case ThemeMode.light:
        _phone(canvas, size, AppColors.lightColors);
      case ThemeMode.dark:
        _phone(canvas, size, AppColors.darkColors);
      case ThemeMode.system:
        // Light on the left, dark on the right, split down a diagonal.
        _phone(canvas, size, AppColors.lightColors);
        canvas.save();
        canvas.clipPath(
          Path()
            ..moveTo(size.width * 0.62, 0)
            ..lineTo(size.width, 0)
            ..lineTo(size.width, size.height)
            ..lineTo(size.width * 0.38, size.height)
            ..close(),
        );
        _phone(canvas, size, AppColors.darkColors);
        canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ThemePreviewPainter old) => old.mode != mode;
}

// ─────────────────────────────────── Chart ───────────────────────────────────

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.samples,
    required this.tick,
    required this.reading,
  });

  final List<double> samples;
  final int tick;
  final Reading? reading;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final r = reading;
    final hasRange = samples.length >= 2 && r != null;
    final lo = hasRange ? samples.reduce(math.min) : 0.0;
    final hi = hasRange ? samples.reduce(math.max) : 0.0;
    final status = r?.status ?? 'NORMAL';
    return _Card(
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconBadge(
                icon: Icons.show_chart_rounded,
                color: c.status(status),
                size: 28,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Live temperature', style: t.label),
                    Text('Last 2 minutes', style: t.caption),
                  ],
                ),
              ),
              if (hasRange) ...[
                _MinMax(
                  icon: Icons.south_rounded,
                  text: _deg(lo),
                  color: c.cold,
                ),
                const SizedBox(width: 10),
                _MinMax(
                  icon: Icons.north_rounded,
                  text: _deg(hi),
                  color: c.hot,
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 150,
            child: hasRange
                ? TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: c.status(status)),
                    duration: Motion.data,
                    curve: Motion.inOut,
                    builder: (context, color, _) => LiveChart(
                      samples: samples,
                      tick: tick,
                      cold: r.cold,
                      hot: r.hot,
                      color: color!,
                    ),
                  )
                : Center(
                    child: Text(
                      r == null
                          ? 'Waiting for the sensor…'
                          : 'Collecting readings…',
                      style: t.caption,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// "↓ 27.8°" / "↑ 34.6°": the chart's low and high, in cold and hot colors.
class _MinMax extends StatelessWidget {
  const _MinMax({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 2),
        Text(text, style: context.t.caption.copyWith(color: color)),
      ],
    );
  }
}

class LiveChart extends StatefulWidget {
  const LiveChart({
    super.key,
    required this.samples,
    required this.tick,
    required this.cold,
    required this.hot,
    required this.color,
  });

  final List<double> samples;
  final int tick;
  final double cold;
  final double hot;
  final Color color;

  @override
  State<LiveChart> createState() => _LiveChartState();
}

class _LiveChartState extends State<LiveChart>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
    value: 1,
  );
  late (double, double) _from = _range();
  late (double, double) _to = _from;

  (double, double) _range() {
    final s = widget.samples;
    return (
      math.min(s.reduce(math.min), widget.cold) - 1.5,
      math.max(s.reduce(math.max), widget.hot) + 1.5,
    );
  }

  (double, double) _current() {
    final t = Curves.easeOutCubic.transform(_c.value);
    return (_lerp(_from.$1, _to.$1, t), _lerp(_from.$2, _to.$2, t));
  }

  double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  void didUpdateWidget(LiveChart old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick ||
        old.cold != widget.cold ||
        old.hot != widget.hot) {
      _from = _current();
      _to = _range();
      // Slide only when a new sample arrived; just rescale otherwise.
      if (old.tick != widget.tick) {
        _c.forward(from: 0);
      } else {
        _c.value = 1;
        _from = _to;
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final c = context.c;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = reduce ? 1.0 : Curves.easeOutCubic.transform(_c.value);
          final (lo, hi) = reduce ? _to : _current();
          return CustomPaint(
            size: Size.infinite,
            painter: _ChartPainter(
              samples: widget.samples,
              shift: t,
              lo: lo,
              hi: hi,
              cold: widget.cold,
              hot: widget.hot,
              color: widget.color,
              c: c,
            ),
          );
        },
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.samples,
    required this.shift,
    required this.lo,
    required this.hi,
    required this.cold,
    required this.hot,
    required this.color,
    required this.c,
  });

  final List<double> samples;
  final double shift;
  final double lo;
  final double hi;
  final double cold;
  final double hot;
  final Color color;
  final AppColors c;

  static const _gutter = 34.0;
  static const _pad = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - _gutter;
    final h = size.height;
    double y(double v) => _pad + (1 - (v - lo) / (hi - lo)) * (h - _pad * 2);

    for (final (t, col) in [(hot, c.hot), (cold, c.cold)]) {
      final ty = y(t);
      _dashed(canvas, ty, w, col.withValues(alpha: 0.45));
      final tp = TextPainter(
        text: TextSpan(
          text: '${t.toStringAsFixed(0)}°',
          style: AppText.caption.copyWith(color: col.withValues(alpha: 0.9)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(w + 8, ty - tp.height / 2));
    }

    final n = samples.length;
    if (n < 2) return;
    final step = w / (Monitor.maxSamples - 1);
    Offset pt(int i) =>
        Offset(w - (n - 1 - i) * step + (1 - shift) * step, y(samples[i]));

    // Catmull-Rom spline through the samples for a smooth line.
    final line = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 0; i < n - 1; i++) {
      final p0 = pt(math.max(i - 1, 0));
      final p1 = pt(i);
      final p2 = pt(i + 1);
      final p3 = pt(math.min(i + 2, n - 1));
      final c1 = p1 + (p2 - p0) / 6;
      final c2 = p2 - (p3 - p1) / 6;
      line.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    final last = pt(n - 1);
    final fill = Path.from(line)
      ..lineTo(last.dx, h)
      ..lineTo(pt(0).dx, h)
      ..close();

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, -8, w + 8, h + 16));
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.22), color.withValues(alpha: 0)],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
    canvas.drawCircle(last, 7, Paint()..color = color.withValues(alpha: 0.25));
    canvas.drawCircle(last, 3.5, Paint()..color = color);
    canvas.restore();
  }

  void _dashed(Canvas canvas, double y, double w, Color col) {
    final paint = Paint()
      ..color = col
      ..strokeWidth = 1;
    for (double x = 0; x < w; x += 7) {
      canvas.drawLine(Offset(x, y), Offset(math.min(x + 3.5, w), y), paint);
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.samples != samples ||
      old.shift != shift ||
      old.lo != lo ||
      old.hi != hi ||
      old.cold != cold ||
      old.hot != hot ||
      old.color != color ||
      old.c != c;
}

// ─────────────────────────────────── Events ──────────────────────────────────

class EventTile extends StatelessWidget {
  const EventTile({super.key, required this.event, this.showDate = true});

  final TempEvent event;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final color = context.c.status(event.status);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          _IconBadge(icon: statusIcon(event.status), color: color),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(eventTitle(event.status), style: t.label),
                const SizedBox(height: 2),
                Text(
                  showDate ? formatTime(event.ts) : formatClock(event.ts),
                  style: t.caption,
                ),
              ],
            ),
          ),
          Text(
            _deg(event.temp),
            style: t.value.copyWith(fontSize: 15, color: color),
          ),
        ],
      ),
    );
  }
}

// ──────────────────────────────── Speaker sheet ──────────────────────────────

/// Lets the user pick the speaker the ESP32 plays its voice alerts through.
/// The ESP32 does the Bluetooth scan and pairing, not the phone.
Future<void> showSpeakerSheet(BuildContext context, Monitor m) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 320),
      reverseDuration: Duration(milliseconds: 200),
    ),
    builder: (_) => _SpeakerSheet(monitor: m),
  );
}

class _SpeakerSheet extends StatefulWidget {
  const _SpeakerSheet({required this.monitor});

  final Monitor monitor;

  @override
  State<_SpeakerSheet> createState() => _SpeakerSheetState();
}

class _SpeakerSheetState extends State<_SpeakerSheet> {
  static const _skeletonRows = 3;

  List<BtDevice> _devices = const [];
  bool _scanning = false;
  String? _error;
  String? _testResult;
  Timer? _poll;

  Monitor get m => widget.monitor;

  @override
  void initState() {
    super.initState();
    m.addListener(_onMonitor);
    if (m.reading != null) _scan();
  }

  @override
  void dispose() {
    m.removeListener(_onMonitor);
    _poll?.cancel();
    super.dispose();
  }

  void _onMonitor() {
    if (mounted) setState(() {});
  }

  Future<void> _scan() async {
    _poll?.cancel();
    setState(() {
      _scanning = true;
      _error = null;
      _devices = const [];
    });
    try {
      await m.scanSpeakers();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _error =
            "Couldn't reach the sensor. Make sure this phone and the sensor "
            'are on the same network.';
      });
      return;
    }
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _fetch());
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    try {
      final res = await m.speakers();
      if (!mounted) return;
      setState(() {
        // Discovery order, not signal order, so rows don't jump mid-scan.
        _devices = res.devices.where((d) => d.name.isNotEmpty).toList();
        _scanning = res.scanning;
      });
      if (!res.scanning) _poll?.cancel();
    } catch (_) {
      // A missed poll is fine; the next one retries.
    }
  }

  Future<void> _connect(BtDevice d) async {
    try {
      await m.connectSpeaker(d);
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't reach the sensor. Try again.");
      }
    }
  }

  Future<void> _forget() async {
    try {
      await m.forgetSpeaker();
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't reach the sensor. Try again.");
      }
    }
  }

  Future<void> _test(String v) async {
    try {
      final res = await m.testVoice(v);
      if (!mounted) return;
      setState(
        () => _testResult = res == 'playing'
            ? 'Playing ${v == 'hot' ? '“It’s hot!”' : '“It’s cold!”'} on the speaker'
            : "The speaker isn't connected",
      );
    } catch (_) {
      if (mounted) setState(() => _testResult = "Couldn't reach the sensor");
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final r = m.reading;
    final error = _error ?? m.speakerError;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          _pagePadding,
          0,
          _pagePadding,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Speaker', style: t.title),
            const SizedBox(height: 6),
            Text(
              'Your SafeDegrees sensor plays the voice alerts through this '
              'speaker. Turn the speaker on and put it in pairing mode, then '
              'pick it below.',
              style: t.body,
            ),
            const SizedBox(height: 24),
            if (r == null)
              _EmptyState(
                icon: Icons.wifi_off_rounded,
                color: c.hot,
                title: 'Sensor offline',
                body:
                    'The sensor does the Bluetooth scan, so make sure it is '
                    'online and reachable first.',
              )
            else ...[
              AnimatedSize(
                duration: Motion.state,
                curve: Motion.out,
                alignment: Alignment.topCenter,
                child: r.speakerName.isEmpty
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: _CurrentSpeaker(
                          name: r.speakerName,
                          connected: r.speaker,
                          onForget: _forget,
                          onTest: _test,
                          testResult: _testResult,
                        ),
                      ),
              ),
              Row(
                children: [
                  Expanded(child: Text('Nearby devices', style: t.label)),
                  _ScanStatus(scanning: _scanning, onScan: _scan),
                ],
              ),
              AnimatedSwitcher(
                duration: Motion.quick,
                child: error == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        key: ValueKey(error),
                        padding: const EdgeInsets.only(top: 8),
                        child: _InlineError(text: error),
                      ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: AnimatedSize(
                  duration: Motion.state,
                  curve: Motion.out,
                  alignment: Alignment.topCenter,
                  child: _deviceList(r),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _deviceList(Reading r) {
    if (_devices.isEmpty && !_scanning) {
      return _EmptyState(
        icon: Icons.bluetooth_searching_rounded,
        color: context.c.bluetooth,
        title: 'No speakers found',
        body:
            'Make sure the speaker is on and in pairing mode, then scan again.',
        action: ('Scan again', _scan),
      );
    }
    final pending = m.pendingSpeaker;
    // While scanning, placeholder rows hold the space that found devices
    // fill in, so the sheet doesn't shrink and grow as results arrive.
    final placeholders = _scanning
        ? math.max(0, _skeletonRows - _devices.length)
        : 0;
    return _Card(
      padding: EdgeInsets.zero,
      radius: 20,
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const BouncingScrollPhysics(),
        itemCount: _devices.length + placeholders,
        separatorBuilder: (_, _) => const _InsetDivider(),
        itemBuilder: (context, i) {
          if (i >= _devices.length) return _SkeletonRow(index: i);
          final d = _devices[i];
          final state = pending?.addr == d.addr
              ? _PairState.connecting
              : r.speaker && r.speakerName == d.name
              ? _PairState.connected
              : _PairState.idle;
          return _Reveal(
            key: ValueKey(d.addr),
            child: _DeviceRow(
              device: d,
              state: state,
              onTap: pending == null && state == _PairState.idle
                  ? () => _connect(d)
                  : null,
            ),
          );
        },
      ),
    );
  }
}

enum _PairState { idle, connecting, connected }

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.device,
    required this.state,
    required this.onTap,
  });

  final BtDevice device;
  final _PairState state;
  final VoidCallback? onTap;

  (IconData, String) get _signal => device.rssi >= -60
      ? (Icons.signal_cellular_alt_rounded, 'Strong signal')
      : device.rssi >= -75
      ? (Icons.signal_cellular_alt_2_bar_rounded, 'Good signal')
      : (Icons.signal_cellular_alt_1_bar_rounded, 'Weak signal');

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    final (signalIcon, signalText) = _signal;
    final (subtitle, subtitleColor) = switch (state) {
      _PairState.connecting => ('Connecting…', c.textFaint),
      _PairState.connected => ('Connected', c.normal),
      _PairState.idle => (signalText, c.textFaint),
    };
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          _SpeakerBadge(connected: state == _PairState.connected, size: 40),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.name,
                  style: t.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                AnimatedSwitcher(
                  duration: Motion.quick,
                  child: Text(
                    subtitle,
                    key: ValueKey(subtitle),
                    style: t.caption.copyWith(color: subtitleColor),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox.square(
            dimension: 22,
            child: AnimatedSwitcher(
              duration: Motion.state,
              switchInCurve: Motion.out,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(
                  scale: Tween(begin: 0.6, end: 1.0).animate(a),
                  child: child,
                ),
              ),
              child: switch (state) {
                _PairState.connecting => Padding(
                  key: const ValueKey('spin'),
                  padding: const EdgeInsets.all(2),
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.bluetooth,
                  ),
                ),
                _PairState.connected => Icon(
                  Icons.check_rounded,
                  key: const ValueKey('ok'),
                  size: 22,
                  color: c.normal,
                ),
                _PairState.idle => Icon(
                  signalIcon,
                  key: const ValueKey('signal'),
                  size: 18,
                  color: c.textFaint,
                ),
              },
            ),
          ),
        ],
      ),
    );
    // A connected or connecting row stays fully visible; Pressable would dim it.
    if (state != _PairState.idle) {
      return Semantics(label: '${device.name}, $subtitle', child: row);
    }
    return Pressable(
      onTap: onTap,
      scale: 0.98,
      semanticLabel: '${device.name}, $signalText. Connect',
      child: row,
    );
  }
}

class _CurrentSpeaker extends StatelessWidget {
  const _CurrentSpeaker({
    required this.name,
    required this.connected,
    required this.onForget,
    required this.onTest,
    required this.testResult,
  });

  final String name;
  final bool connected;
  final VoidCallback onForget;
  final Future<void> Function(String v) onTest;
  final String? testResult;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    return _Card(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 16),
      child: Column(
        children: [
          Row(
            children: [
              _SpeakerBadge(connected: connected, size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: t.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    AnimatedSwitcher(
                      duration: Motion.quick,
                      child: Text(
                        connected
                            ? 'Connected · alerts play here'
                            : 'Not connected · turn it on to reconnect',
                        key: ValueKey(connected),
                        style: t.caption.copyWith(
                          color: connected ? c.normal : c.textFaint,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: onForget,
                style: TextButton.styleFrom(foregroundColor: c.textDim),
                child: const Text('Forget'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                Expanded(
                  child: _ActionButton(
                    icon: statusIcon('HOT'),
                    iconColor: c.hot,
                    label: 'Test hot',
                    onTap: connected ? () => onTest('hot') : null,
                  ),
                ),
                const SizedBox(width: _gap),
                Expanded(
                  child: _ActionButton(
                    icon: statusIcon('COLD'),
                    iconColor: c.cold,
                    label: 'Test cold',
                    onTap: connected ? () => onTest('cold') : null,
                  ),
                ),
              ],
            ),
          ),
          AnimatedSize(
            duration: Motion.state,
            curve: Motion.out,
            child: testResult == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 10, right: 8),
                    child: Text(
                      testResult!,
                      textAlign: TextAlign.center,
                      style: t.caption,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ScanStatus extends StatelessWidget {
  const _ScanStatus({required this.scanning, required this.onScan});

  final bool scanning;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    return SizedBox(
      height: 44,
      child: AnimatedSwitcher(
        duration: Motion.quick,
        child: scanning
            ? Row(
                key: const ValueKey('scanning'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: c.textDim,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('Scanning…', style: t.caption),
                ],
              )
            : Pressable(
                key: const ValueKey('idle'),
                onTap: onScan,
                semanticLabel: 'Scan again',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh_rounded, size: 16, color: c.textDim),
                      const SizedBox(width: 6),
                      Text(
                        'Scan again',
                        style: t.caption.copyWith(color: c.textDim),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// Static placeholder row standing in for a device the scan hasn't found yet.
class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    final line = context.c.line;
    Widget block(double w, double h, double r) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: line,
        borderRadius: BorderRadius.circular(r),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          block(40, 40, 12),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              block(140.0 - (index % 3) * 24, 12, 6),
              const SizedBox(height: 8),
              block(72, 10, 5),
            ],
          ),
        ],
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline_rounded, size: 16, color: c.hot),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: context.t.caption.copyWith(color: c.hot)),
        ),
      ],
    );
  }
}

/// Rounded speaker glyph that lights up blue while a speaker is connected.
class _SpeakerBadge extends StatelessWidget {
  const _SpeakerBadge({required this.connected, required this.size});

  final bool connected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return AnimatedContainer(
      duration: Motion.state,
      curve: Motion.out,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: connected ? c.bluetooth.withValues(alpha: 0.16) : c.surfaceHigh,
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: connected ? c.bluetooth : c.textDim),
        duration: Motion.state,
        curve: Motion.out,
        builder: (context, col, _) =>
            Icon(Icons.speaker_rounded, size: size * 0.5, color: col),
      ),
    );
  }
}

// ─────────────────────────────── Threshold sheet ─────────────────────────────

Future<void> showThresholdSheet(BuildContext context, Monitor m) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 320),
      reverseDuration: Duration(milliseconds: 200),
    ),
    builder: (_) => _ThresholdSheet(monitor: m),
  );
}

class _ThresholdSheet extends StatefulWidget {
  const _ThresholdSheet({required this.monitor});

  final Monitor monitor;

  @override
  State<_ThresholdSheet> createState() => _ThresholdSheetState();
}

class _ThresholdSheetState extends State<_ThresholdSheet> {
  static const _minGap = 2.0;

  late RangeValues _v = RangeValues(
    widget.monitor.reading?.cold ?? 20,
    widget.monitor.reading?.hot ?? 35,
  );
  bool _saving = false;

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _saving = true);
    try {
      await widget.monitor.setThresholds(hot: _v.end, cold: _v.start);
      nav.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Alarm range saved')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't reach the sensor. Try again.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = context.t;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        _pagePadding,
        0,
        _pagePadding,
        20 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Alarm range', style: t.title),
          const SizedBox(height: 6),
          Text(
            'The phone alarm and voice alerts go off when the water '
            'temperature leaves this range.',
            style: t.body,
          ),
          const SizedBox(height: 28),
          Row(
            children: [
              Expanded(
                child: _ThresholdValue(
                  label: 'Cold at or below',
                  value: _v.start,
                  color: c.cold,
                ),
              ),
              Expanded(
                child: _ThresholdValue(
                  label: 'Hot at or above',
                  value: _v.end,
                  color: c.hot,
                  end: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          RangeSlider(
            values: _v,
            min: 0,
            max: 50,
            divisions: 100,
            onChanged: _saving
                ? null
                : (v) {
                    if (v.end - v.start < _minGap) return;
                    if (v != _v) HapticFeedback.selectionClick();
                    setState(() => _v = v);
                  },
          ),
          const SizedBox(height: 4),
          Text('Resets to 20°–35° when the sensor restarts.', style: t.caption),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: AnimatedSwitcher(
              duration: Motion.quick,
              child: _saving
                  ? SizedBox.square(
                      key: const ValueKey('saving'),
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.bg,
                      ),
                    )
                  : const Text('Save', key: ValueKey('save')),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThresholdValue extends StatelessWidget {
  const _ThresholdValue({
    required this.label,
    required this.value,
    required this.color,
    this.end = false,
  });

  final String label;
  final double value;
  final Color color;
  final bool end;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Column(
      crossAxisAlignment: end
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(label, style: t.caption),
        const SizedBox(height: 4),
        Text(_deg(value), style: t.value.copyWith(color: color)),
      ],
    );
  }
}

// ───────────────────────────── Shared building blocks ────────────────────────

/// Layered soft shadow for raised surfaces, lit from above like the dial.
List<BoxShadow> _cardShadow(AppColors c) => c.dark
    ? [
        BoxShadow(
          color: c.shadow.withValues(alpha: 0.35),
          blurRadius: 14,
          offset: const Offset(0, 6),
        ),
      ]
    : [
        BoxShadow(
          color: c.shadow.withValues(alpha: 0.06),
          blurRadius: 2,
          offset: const Offset(0, 1),
        ),
        BoxShadow(
          color: c.shadow.withValues(alpha: 0.08),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ];

class _Card extends StatelessWidget {
  const _Card({
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = _cardRadius,
  });

  final Widget child;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      clipBehavior: Clip.antiAlias,
      padding: padding,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.line),
        boxShadow: _cardShadow(c),
      ),
      child: child,
    );
  }
}

class _InsetDivider extends StatelessWidget {
  const _InsetDivider({this.indent = 70});

  final double indent;

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, thickness: 1, indent: indent, color: context.c.line);
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.body,
    this.color,
    this.action,
  });

  final IconData icon;
  final Color? color;
  final String title;
  final String body;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return _Card(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          _IconBadge(icon: icon, color: color ?? context.c.normal, size: 48),
          const SizedBox(height: 14),
          Text(title, style: t.label),
          const SizedBox(height: 6),
          Text(body, textAlign: TextAlign.center, style: t.body),
          if (action case (final label, final onTap)) ...[
            const SizedBox(height: 16),
            _ActionButton(
              icon: Icons.refresh_rounded,
              label: label,
              onTap: onTap,
            ),
          ],
        ],
      ),
    );
  }
}

/// Icon on a soft tint of its own color; the app's one icon treatment.
class _IconBadge extends StatelessWidget {
  const _IconBadge({
    required this.icon,
    required this.color,
    this.size = 40,
    this.child,
  });

  final IconData icon;
  final Color color;
  final double size;

  /// Replaces the icon, e.g. with a spinner.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: Motion.state,
      curve: Motion.out,
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: child ?? Icon(icon, size: size * 0.5, color: color),
    );
  }
}

/// Raised round button, lit from above like the dial.
class _RoundButtonFace extends StatelessWidget {
  const _RoundButtonFace({required this.child, this.tint, this.glow = false});

  final Widget child;

  /// Overrides the face color (e.g. the Bluetooth blue when connected).
  final Color? tint;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final top = tint == null
        ? (c.dark ? const Color(0xFF23262B) : Colors.white)
        : Color.alphaBlend(tint!.withValues(alpha: 0.22), c.surface);
    final bottom = tint == null
        ? (c.dark ? const Color(0xFF131518) : const Color(0xFFE8EBF0))
        : Color.alphaBlend(tint!.withValues(alpha: 0.12), c.surface);
    return AnimatedContainer(
      duration: Motion.state,
      curve: Motion.out,
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ),
        border: Border.all(color: tint?.withValues(alpha: 0.5) ?? c.line),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: c.dark ? 0.45 : 0.12),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
          BoxShadow(
            color: (tint ?? Colors.transparent).withValues(
              alpha: glow ? 0.35 : 0,
            ),
            blurRadius: 18,
          ),
        ],
      ),
      child: child,
    );
  }
}

/// Header shortcut to the speaker sheet. Lit blue while the ESP32 has a
/// speaker connected, dimmed while it doesn't.
class _BluetoothButton extends StatelessWidget {
  const _BluetoothButton({
    required this.connected,
    required this.connecting,
    required this.onTap,
  });

  final bool connected;
  final bool connecting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final label = connected
        ? 'Speaker connected'
        : connecting
        ? 'Connecting to speaker'
        : 'No speaker connected. Pair a speaker';
    return Tooltip(
      message: label,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        scale: 0.92,
        child: AnimatedOpacity(
          opacity: connected || connecting ? 1 : 0.4,
          duration: Motion.state,
          curve: Motion.out,
          child: _RoundButtonFace(
            tint: connected ? c.bluetooth : null,
            glow: connected,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedSwitcher(
                  duration: Motion.quick,
                  child: connecting
                      ? SizedBox.square(
                          key: const ValueKey('ring'),
                          dimension: 42,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: c.bluetooth,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                AnimatedSwitcher(
                  duration: Motion.state,
                  switchInCurve: Motion.out,
                  switchOutCurve: Motion.exit,
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: ScaleTransition(
                      scale: Tween(begin: 0.8, end: 1.0).animate(a),
                      child: child,
                    ),
                  ),
                  child: Icon(
                    connected
                        ? Icons.bluetooth_connected_rounded
                        : Icons.bluetooth_rounded,
                    key: ValueKey(connected),
                    size: 22,
                    color: connected ? c.bluetooth : c.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onTap: onTap,
        semanticLabel: tooltip,
        scale: 0.92,
        child: _RoundButtonFace(
          child: Icon(icon, size: 22, color: context.c.text),
        ),
      ),
    );
  }
}

/// Button that shows a spinner while its async action runs.
class _ActionButton extends StatefulWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final Color? iconColor;

  /// Null disables the button.
  final FutureOr<void> Function()? onTap;

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onTap!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Pressable(
      onTap: _busy || widget.onTap == null ? null : _run,
      semanticLabel: widget.label,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: c.surfaceHigh,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.line),
        ),
        alignment: Alignment.center,
        child: AnimatedSwitcher(
          duration: Motion.quick,
          child: _busy
              ? SizedBox.square(
                  key: const ValueKey('busy'),
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.textDim,
                  ),
                )
              : Row(
                  key: const ValueKey('idle'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      widget.icon,
                      size: 18,
                      color: widget.iconColor ?? c.text,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.label,
                        style: context.t.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Scales down on touch-down for instant feedback, with a light haptic tick.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.semanticLabel,
    this.scale = 0.97,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                widget.onTap!();
              }
            : null,
        child: AnimatedScale(
          scale: _down ? widget.scale : 1,
          duration: Motion.press,
          curve: Motion.out,
          child: AnimatedOpacity(
            opacity: enabled ? 1 : 0.5,
            duration: Motion.quick,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Fades and rises content in once, staggered by [index] (capped at 5).
class _Reveal extends StatefulWidget {
  const _Reveal({super.key, this.index = 0, required this.child});

  final int index;
  final Widget child;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Motion.enter);
  late final _curve = CurvedAnimation(parent: _c, curve: Motion.out);
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    _delay = Timer(Motion.stagger * math.min(widget.index, 5), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return FadeTransition(
      opacity: _curve,
      child: AnimatedBuilder(
        animation: _curve,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 16 * (1 - _curve.value)),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}
