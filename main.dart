import 'dart:async';
import 'package:adhan/adhan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

final notifications = FlutterLocalNotificationsPlugin();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Africa/Algiers'));
  const android = AndroidInitializationSettings('@mipmap/ic_launcher');
  const settings = InitializationSettings(android: android);
  await notifications.initialize(settings: settings);
  runApp(const AlSafaApp());
}

class AlSafaApp extends StatelessWidget {
  const AlSafaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'الصفى',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF8F7F4),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF789B91),
          surface: const Color(0xFFF8F7F4),
        ),
        fontFamily: 'sans-serif',
      ),
      home: const PrayerHome(),
    );
  }
}

class PrayerHome extends StatefulWidget {
  const PrayerHome({super.key});

  @override
  State<PrayerHome> createState() => _PrayerHomeState();
}

class _PrayerHomeState extends State<PrayerHome> {
  Position? position;
  PrayerTimes? prayerTimes;
  String city = 'يرجى تحديد الموقع';
  String status = 'فعّل الموقع لحساب مواقيت الصلاة';
  bool loading = false;
  bool brown = false;
  bool adhanEnabled = true;
  Timer? ticker;
  DateTime now = DateTime.now();

  static const prayerNames = {
    'Fajr': 'الفجر',
    'Sunrise': 'الشروق',
    'Dhuhr': 'الظهر',
    'Asr': 'العصر',
    'Maghrib': 'المغرب',
    'Isha': 'العشاء',
  };

  Color get accent => brown
      ? const Color(0xFF98704E)
      : const Color(0xFF789B91);

  @override
  void initState() {
    super.initState();
    _loadPreferences();
    ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => now = DateTime.now());
    });
    _requestLocation();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      brown = prefs.getBool('brown_theme') ?? false;
      adhanEnabled = prefs.getBool('adhan_enabled') ?? true;
    });
  }

  Future<void> _requestLocation() async {
    setState(() {
      loading = true;
      status = 'جارٍ تحديد الموقع...';
    });
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) throw Exception('يرجى تشغيل خدمة الموقع في الهاتف');
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw Exception('يجب السماح للتطبيق بالوصول إلى الموقع');
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 20),
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('lat', p.latitude);
      await prefs.setDouble('lon', p.longitude);
      position = p;
      city = 'موقعك الحالي';
      _calculate();
      await _schedulePrayerAlerts();
      if (mounted) setState(() => status = 'تم تحديث مواقيت الصلاة');
    } catch (e) {
      final prefs = await SharedPreferences.getInstance();
      final lat = prefs.getDouble('lat');
      final lon = prefs.getDouble('lon');
      if (lat != null && lon != null) {
        position = Position(
          latitude: lat, longitude: lon, timestamp: DateTime.now(),
          accuracy: 0, altitude: 0, heading: 0, speed: 0,
          speedAccuracy: 0,
          altitudeAccuracy: 0, headingAccuracy: 0,
        );
        city = 'آخر موقع محفوظ';
        _calculate();
        await _schedulePrayerAlerts();
        if (mounted) setState(() => status = 'تعذر تحديث الموقع؛ عُرض آخر موقع محفوظ');
      } else {
        if (mounted) setState(() => status = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _calculate() {
    final p = position;
    if (p == null) return;
    final coordinates = Coordinates(p.latitude, p.longitude);
    final params = CalculationMethod.muslim_world_league.getParameters();
    params.madhab = Madhab.shafi;
    prayerTimes = PrayerTimes.today(coordinates, params);
    if (mounted) setState(() {});
  }

  DateTime? _timeFor(String key) {
    final p = prayerTimes;
    if (p == null) return null;
    switch (key) {
      case 'Fajr': return p.fajr;
      case 'Sunrise': return p.sunrise;
      case 'Dhuhr': return p.dhuhr;
      case 'Asr': return p.asr;
      case 'Maghrib': return p.maghrib;
      case 'Isha': return p.isha;
    }
    return null;
  }

  Map<String, DateTime> _todayPrayers() => {
    'Fajr': prayerTimes!.fajr,
    'Dhuhr': prayerTimes!.dhuhr,
    'Asr': prayerTimes!.asr,
    'Maghrib': prayerTimes!.maghrib,
    'Isha': prayerTimes!.isha,
  };

  MapEntry<String, DateTime>? _nextPrayer() {
    if (prayerTimes == null) return null;
    final upcoming = _todayPrayers().entries.where((e) => e.value.isAfter(now)).toList();
    if (upcoming.isNotEmpty) return upcoming.first;
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final coords = Coordinates(position!.latitude, position!.longitude);
    final params = CalculationMethod.muslim_world_league.getParameters();
    params.madhab = Madhab.shafi;
    final next = PrayerTimes(
      coords,
      DateComponents(tomorrow.year, tomorrow.month, tomorrow.day),
      params,
    );
    return MapEntry('Fajr', next.fajr);
  }

  String _countdown(DateTime target) {
    var diff = target.difference(now);
    if (diff.isNegative) diff = Duration.zero;
    final h = diff.inHours.toString().padLeft(2, '0');
    final m = (diff.inMinutes % 60).toString().padLeft(2, '0');
    final s = (diff.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _schedulePrayerAlerts() async {
    if (prayerTimes == null) return;
    await notifications.cancelAll();
    final android = notifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
    await android?.requestExactAlarmsPermission();

    if (!adhanEnabled) {
      await _showOngoingStatus();
      return;
    }

    final schedule = <MapEntry<String, DateTime>>[
      ..._todayPrayers().entries,
    ];
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final coords = Coordinates(position!.latitude, position!.longitude);
    final params = CalculationMethod.muslim_world_league.getParameters();
    params.madhab = Madhab.shafi;
    final tomorrowTimes = PrayerTimes(
      coords,
      DateComponents(tomorrow.year, tomorrow.month, tomorrow.day),
      params,
    );
    schedule.add(MapEntry('Fajr', tomorrowTimes.fajr));

    var id = 1;
    for (final entry in schedule) {
      if (entry.value.isBefore(DateTime.now())) continue;
      await notifications.zonedSchedule(
        id++,
        'حان وقت صلاة ${prayerNames[entry.key]}',
        'حيّ على الصلاة',
        tz.TZDateTime.from(entry.value, tz.local),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'adhan_channel',
            'تنبيهات الأذان',
            channelDescription: 'تنبيه عند دخول وقت الصلاة',
            importance: Importance.max,
            priority: Priority.max,
            playSound: true,
            category: AndroidNotificationCategory.alarm,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        payload: entry.key,
      );
    }
    await _showOngoingStatus();
  }

  Future<void> _showOngoingStatus() async {
    final next = _nextPrayer();
    if (next == null) return;
    await notifications.show(
      99,
      'الصفى • الصلاة القادمة: ${prayerNames[next.key]}',
      'المتبقي ${_countdown(next.value)}  •  ${DateFormat('HH:mm').format(next.value)}',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'persistent_channel',
          'مواقيت الصلاة',
          channelDescription: 'بطاقة مواقيت الصلاة القادمة',
          importance: Importance.low,
          priority: Priority.low,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          playSound: false,
        ),
      ),
    );
  }

  Future<void> _toggleAdhan(bool value) async {
    setState(() => adhanEnabled = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('adhan_enabled', value);
    await _schedulePrayerAlerts();
  }

  Future<void> _toggleBrown(bool value) async {
    setState(() => brown = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('brown_theme', value);
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final next = _nextPrayer();
    final themeColor = accent;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text('الصفى', style: TextStyle(
          color: themeColor, fontWeight: FontWeight.bold, fontSize: 25)),
        centerTitle: true,
        actions: [
          IconButton(
            onPressed: () => showModalBottomSheet(
              context: context,
              builder: (_) => _settingsSheet(),
            ),
            icon: Icon(Icons.settings_outlined, color: themeColor),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _requestLocation,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: themeColor,
                borderRadius: BorderRadius.circular(25),
              ),
              child: Column(
                children: [
                  const Text('الصلاة القادمة', style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 8),
                  Text(next == null ? '—' : prayerNames[next.key]!,
                    style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Text(next == null ? '--:--:--' : _countdown(next.value),
                    style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(next == null ? status : 'موعدها ${DateFormat('HH:mm').format(next.value)}',
                    style: const TextStyle(color: Colors.white70)),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Icon(Icons.location_on_outlined, color: themeColor),
                const SizedBox(width: 6),
                Expanded(child: Text(city, style: const TextStyle(fontWeight: FontWeight.w600))),
                IconButton(onPressed: loading ? null : _requestLocation,
                  icon: loading
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(Icons.my_location, color: themeColor)),
              ],
            ),
            const SizedBox(height: 8),
            const Text('مواقيت الصلاة اليوم', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            ...prayerNames.entries.map((entry) {
              final time = _timeFor(entry.key);
              final isNext = next?.key == entry.key;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                decoration: BoxDecoration(
                  color: isNext ? themeColor.withOpacity(.12) : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: isNext ? themeColor : Colors.black12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.access_time, color: themeColor),
                    const SizedBox(width: 12),
                    Expanded(child: Text(entry.value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                    Text(time == null ? '--:--' : DateFormat('HH:mm').format(time),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: themeColor)),
                  ],
                ),
              );
            }),
            const SizedBox(height: 10),
            Text(status, textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black54, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _settingsSheet() {
    return StatefulBuilder(builder: (context, setSheetState) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('الإعدادات', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
            SwitchListTile(
              title: const Text('تفعيل تنبيهات الأذان'),
              subtitle: const Text('تنبيه عند دخول وقت كل صلاة'),
              value: adhanEnabled,
              onChanged: (v) async {
                await _toggleAdhan(v);
                setSheetState(() {});
              },
            ),
            SwitchListTile(
              title: const Text('اللون البني'),
              subtitle: const Text('تغيير لون التطبيق إلى البني الهادئ'),
              value: brown,
              onChanged: (v) async {
                await _toggleBrown(v);
                setSheetState(() {});
              },
            ),
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('طريقة الحساب'),
              subtitle: Text('رابطة العالم الإسلامي • المذهب الشافعي'),
            ),
          ],
        ),
      );
    });
  }
}
