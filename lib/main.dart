import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:convert';
import 'package:url_launcher/url_launcher.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.init();
  await NotificationService.requestPermissions();
  await NotificationService.scheduleWeekendReminders();
  runApp(const AlcoholTrackerApp());
}

final ValueNotifier<bool> appDarkMode = ValueNotifier(true);

// ============================================================
// NOTIFICATION SERVICE
// ============================================================
class NotificationService {
  static bool _initialized = false;

  static Future<void> init() async {
    // Notifications only work on iOS/Android, not web
    _initialized = false;
  }

  static Future<void> requestPermissions() async {}

  static Future<void> scheduleDrinkReminder(int minutesDelay) async {}

  static Future<void> cancelDrinkReminder() async {}

  static Future<void> schedulePauseEnd(int minutes) async {}

  static Future<void> cancelPauseEnd() async {}

  static Future<void> scheduleWeekendReminders() async {}
}

class AlcoholTrackerApp extends StatelessWidget {
  const AlcoholTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: appDarkMode,
      builder: (context, isDark, _) {
        return MaterialApp(
          title: 'LimitApp',
          debugShowCheckedModeBanner: false,
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1D9E75),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF071412),
        cardColor: const Color(0xFF0D2420),
      ),
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF185FA5),
          brightness: Brightness.light,
        ).copyWith(
          onSurface: const Color(0xFF111110),
          onSurfaceVariant: const Color(0xFF444441),
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF5F3EE),
        cardColor: Colors.white,
      ),
      home: const TrackingScreen(),
        );
      },
    );
  }
}

class AppSettings {
  double limit;
  double weightKg;
  bool isMale;

  String buddyPhone;
  String buddyName;
  bool isDarkMode;
  int reminderMinutes;

  AppSettings({this.limit = 5.0, this.weightKg = 70.0, this.isMale = true, this.buddyPhone = '', this.buddyName = '', this.isDarkMode = true, this.reminderMinutes = 30});

  Map<String, dynamic> toJson() => {
    'limit': limit,
    'weightKg': weightKg,
    'isMale': isMale,
    'buddyPhone': buddyPhone,
    'buddyName': buddyName,
    'isDarkMode': isDarkMode,
    'reminderMinutes': reminderMinutes,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    limit: json['limit'] ?? 5.0,
    weightKg: json['weightKg'] ?? 70.0,
    isMale: json['isMale'] ?? true,
    buddyPhone: json['buddyPhone'] ?? '',
    buddyName: json['buddyName'] ?? '',
    isDarkMode: json['isDarkMode'] ?? true,
    reminderMinutes: json['reminderMinutes'] ?? 30,
  );
}

class DrinkEntry {
  final String name;
  final double units;
  final DateTime time;

  DrinkEntry({required this.name, required this.units, required this.time});

  Map<String, dynamic> toJson() => {
    'name': name,
    'units': units,
    'time': time.toIso8601String(),
  };

  factory DrinkEntry.fromJson(Map<String, dynamic> json) => DrinkEntry(
    name: json['name'],
    units: json['units'],
    time: DateTime.parse(json['time']),
  );
}

// --- Session (ein abgeschlossener Abend) ---
class SessionEntry {
  final DateTime date;
  final double totalUnits;
  final double limit;

  SessionEntry({required this.date, required this.totalUnits, required this.limit});

  bool get underLimit => totalUnits <= limit;

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String(),
    'totalUnits': totalUnits,
    'limit': limit,
  };

  factory SessionEntry.fromJson(Map<String, dynamic> json) => SessionEntry(
    date: DateTime.parse(json['date']),
    totalUnits: json['totalUnits'],
    limit: json['limit'],
  );
}

// ============================================================
// TRACKING SCREEN
// ============================================================
class TrackingScreen extends StatefulWidget {
  const TrackingScreen({super.key});

  @override
  State<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends State<TrackingScreen> {
  AppSettings _settings = AppSettings();
  List<DrinkEntry> _drinks = [];
  List<SessionEntry> _sessions = [];
  Timer? _timer;
  bool _loaded = false;
  DateTime? _lastSessionDate;

  @override
  void initState() {
    super.initState();
    _loadData();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // --- Persistenz ---
  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();

    // Einstellungen laden
    final settingsJson = prefs.getString('settings');
    if (settingsJson != null) {
      _settings = AppSettings.fromJson(jsonDecode(settingsJson));
    }

    // Drinks laden — "Neuer Tag" beginnt um 06:00 Uhr
    final drinksJson = prefs.getString('drinks_today');
    if (drinksJson != null) {
      final List<dynamic> list = jsonDecode(drinksJson);
      final currentDrinks = list
          .map((e) => DrinkEntry.fromJson(e))
          .toList();

      // Prüfen ob alte Session archiviert werden muss
      final oldDrinks = currentDrinks.where((d) => !_isSameSession(d.time)).toList();
      if (oldDrinks.isNotEmpty) {
        final oldUnits = oldDrinks.fold(0.0, (sum, d) => sum + d.units);
        final oldDate = oldDrinks.last.time;
        _archiveSession(oldDate, oldUnits, prefs);
      }

      _drinks = currentDrinks.where((d) => _isSameSession(d.time)).toList();
    }

    // Sessions laden
    final sessionsJson = prefs.getString('sessions_history');
    if (sessionsJson != null) {
      final List<dynamic> list = jsonDecode(sessionsJson);
      _sessions = list.map((e) => SessionEntry.fromJson(e)).toList();
    }

    // Theme beim Start anwenden
    WidgetsBinding.instance.addPostFrameCallback((_) {
      appDarkMode.value = _settings.isDarkMode;
    });
    setState(() => _loaded = true);
  }

  Future<void> _saveData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('settings', jsonEncode(_settings.toJson()));
    await prefs.setString(
        'drinks_today', jsonEncode(_drinks.map((d) => d.toJson()).toList()));
    await prefs.setString(
        'sessions_history', jsonEncode(_sessions.map((s) => s.toJson()).toList()));
  }

  void _archiveSession(DateTime date, double units, SharedPreferences prefs) {
    // Nur archivieren wenn noch nicht vorhanden
    final sessionDay = DateTime(date.year, date.month, date.day);
    final exists = _sessions.any((s) =>
        s.date.year == sessionDay.year &&
        s.date.month == sessionDay.month &&
        s.date.day == sessionDay.day);
    if (!exists && units > 0) {
      _sessions.add(SessionEntry(
        date: sessionDay,
        totalUnits: units,
        limit: _settings.limit,
      ));
      // Max 90 Sessions behalten
      if (_sessions.length > 90) {
        _sessions.removeAt(0);
      }
    }
  }

  // "Session-Tag" — beginnt um 06:00, endet am nächsten Tag um 05:59
  DateTime get _sessionStart {
    final now = DateTime.now();
    // Wenn es vor 06:00 ist, gehört es noch zur Session vom Vortag
    if (now.hour < 6) {
      return DateTime(now.year, now.month, now.day - 1, 6, 0);
    }
    return DateTime(now.year, now.month, now.day, 6, 0);
  }

  bool _isSameSession(DateTime time) {
    final start = _sessionStart;
    final end = start.add(const Duration(hours: 24));
    return time.isAfter(start) && time.isBefore(end);
  }

  // --- Berechnungen ---
  double get _totalUnits => _drinks.fold(0.0, (sum, d) => sum + d.units);
  double get _progress => (_totalUnits / _settings.limit).clamp(0.0, 1.0);

  double get _estimatedBAC {
    double r = _settings.isMale ? 0.68 : 0.55;
    double totalAlcoholG = _drinks.fold(0.0, (sum, d) {
      double hoursAgo = DateTime.now().difference(d.time).inMinutes / 60.0;
      double grams = d.units * 10.0;
      double metabolised = 0.15 * hoursAgo * _settings.weightKg / 100;
      return sum + (grams - metabolised).clamp(0.0, double.infinity);
    });
    double bac = totalAlcoholG / (_settings.weightKg * r * 10);
    return bac.clamp(0.0, double.infinity);
  }

  String get _soberTime {
    double bac = _estimatedBAC;
    if (bac < 0.3) return 'Jetzt nüchtern';
    double hoursLeft = (bac - 0.3) / 0.15;
    final soberAt = DateTime.now().add(Duration(minutes: (hoursLeft * 60).round()));
    return 'ca. ${soberAt.hour.toString().padLeft(2, '0')}:${soberAt.minute.toString().padLeft(2, '0')} Uhr';
  }

  Color get _progressColor {
    if (_progress < 0.5) return Theme.of(context).colorScheme.primary;
    if (_progress < 0.8) return const Color(0xFFBA7517);
    return const Color(0xFFA32D2D);
  }

  String? get _warningText {
    if (_progress >= 1.0) return '🚨 Limit erreicht! Bitte trink kein weiteres Getränk.';
    if (_progress >= 0.8) return '⚠️ Noch ${(_settings.limit - _totalUnits).toStringAsFixed(1)} Units bis zum Limit.';
    if (_progress >= 0.5) return '📊 Halbzeit — bleib bewusst beim Trinken.';
    return null;
  }

  int _drinksInLastMinutes(int minutes) {
    final cutoff = DateTime.now().subtract(Duration(minutes: minutes));
    return _drinks.where((d) => d.time.isAfter(cutoff)).length;
  }

  int get _secondsUntilNextDrink {
    if (_drinks.isEmpty) return 0;
    final last = _drinks.last.time;
    final recommended = last.add(const Duration(minutes: 30));
    final diff = recommended.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  String? get _paceWarningText {
    final last30 = _drinksInLastMinutes(30);
    final last15 = _drinksInLastMinutes(15);
    if (last15 >= 2) return '🔴 Sehr schnelles Tempo! $last15 Drinks in 15 Min.';
    if (last30 >= 3) return '🟠 Hohes Tempo! $last30 Drinks in 30 Min.';
    if (last30 >= 2) return '🟡 Etwas langsamer — $last30 Drinks in 30 Min.';
    return null;
  }

  bool get _paceIsCritical => _drinksInLastMinutes(15) >= 2;
  bool get _paceIsWarning => _drinksInLastMinutes(30) >= 2;

  void _addDrink(String name, double units) {
    setState(() {
      _drinks.add(DrinkEntry(name: name, units: units, time: DateTime.now()));
    });
    _saveData();
    // Erinnerung planen (nur wenn Drinks vorhanden)
    NotificationService.scheduleDrinkReminder(_settings.reminderMinutes);
  }

  void _undoLast() {
    if (_drinks.isEmpty) return;
    setState(() => _drinks.removeLast());
    _saveData();
    if (_drinks.isEmpty) NotificationService.cancelDrinkReminder();
  }

  void _openStats() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StatsScreen(
          sessions: _sessions,
          settings: _settings,
          todayDrinks: _drinks,
        ),
      ),
    );
  }

  void _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SettingsScreen(settings: _settings)),
    );
    _saveData();
    setState(() {});
  }

  bool _buddyNotified = false;

  // Pause Timer
  DateTime? _pauseEndTime;
  Timer? _pauseTimer;

  int get _pauseSecondsLeft {
    if (_pauseEndTime == null) return 0;
    final diff = _pauseEndTime!.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  bool get _pauseActive => _pauseSecondsLeft > 0;

  void _startPause(int minutes) {
    setState(() {
      _pauseEndTime = DateTime.now().add(Duration(minutes: minutes));
    });
    NotificationService.schedulePauseEnd(minutes);
  }

  void _cancelPause() {
    setState(() => _pauseEndTime = null);
    NotificationService.cancelPauseEnd();
  }

  Future<void> _openWhatsApp() async {
    final phone = _settings.buddyPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (phone.isEmpty) return;
    final bac = _estimatedBAC.toStringAsFixed(2);
    final units = _totalUnits.toStringAsFixed(1);
    final msg = Uri.encodeComponent(
      'Hey, ich wollte dich kurz informieren: Ich habe heute mein Trinklimit erreicht ($units Units, BAK ca. $bac‰). Alles gut, ich pass auf mich auf! 🙏'
    );
    final url = Uri.parse('https://wa.me/$phone?text=$msg');
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
      setState(() => _buddyNotified = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(),
              const SizedBox(height: 24),
              _buildProgressCard(),
              const SizedBox(height: 16),
              if (_warningText != null) _buildWarning(),
              if (_warningText != null) const SizedBox(height: 16),
              if (_progress >= 1.0 && _settings.buddyPhone.isNotEmpty) _buildBuddyBanner(),
              if (_progress >= 1.0 && _settings.buddyPhone.isNotEmpty) const SizedBox(height: 16),
              if (_paceWarningText != null) _buildPaceWarning(),
              if (_paceWarningText != null) const SizedBox(height: 16),
              _buildBACCard(),
              const SizedBox(height: 24),
              if (_pauseActive) _buildPauseTimer(),
              if (_pauseActive) const SizedBox(height: 16),
              _buildDrinkButtons(),
              const SizedBox(height: 16),
              if (!_pauseActive) _buildPauseButtons(),
              if (!_pauseActive && _drinks.isNotEmpty) const SizedBox(height: 16),
              _buildDrinkHistory(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('LimitApp',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
            Text(
              _drinks.isEmpty ? 'Abend noch nicht gestartet' : 'Abend läuft',
              style: TextStyle(fontSize: 13, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441)),
            ),
          ],
        ),
        Row(
          children: [
            if (_drinks.isNotEmpty)
              TextButton.icon(
                onPressed: _undoLast,
                icon: const Icon(Icons.undo, size: 16),
                label: const Text('Rückgängig'),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).brightness == Brightness.dark ? Colors.white54 : const Color(0xFF5F5E5A),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
            IconButton(
              onPressed: _openStats,
              icon: Icon(Icons.bar_chart_outlined, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441)),
              tooltip: 'Statistik',
            ),
            IconButton(
              onPressed: _openSettings,
              icon: Icon(Icons.settings_outlined, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441)),
              tooltip: 'Einstellungen',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProgressCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_totalUnits.toStringAsFixed(1)} Units',
                style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: _progressColor),
              ),
              Text(
                'Limit: ${_settings.limit.toStringAsFixed(0)}',
                style: TextStyle(fontSize: 14, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: _progress,
              minHeight: 10,
              backgroundColor: Theme.of(context).colorScheme.outline.withOpacity(0.15),
              valueColor: AlwaysStoppedAnimation<Color>(_progressColor),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${(_progress * 100).toStringAsFixed(0)}% deines Limits',
            style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441)),
          ),
        ],
      ),
    );
  }

  Widget _buildWarning() {
    Color bg;
    if (_progress >= 1.0) bg = const Color(0xFFA32D2D).withOpacity(0.18);
    else if (_progress >= 0.8) bg = const Color(0xFFBA7517).withOpacity(0.16);
    else bg = Theme.of(context).colorScheme.primary.withOpacity(0.1);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(_warningText!, style: TextStyle(fontSize: 14, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
    );
  }

  Widget _buildBuddyBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF3B6D11).withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF3B6D11).withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.people_outline, size: 16, color: Color(0xFF639922)),
              const SizedBox(width: 8),
              Text(
                _settings.buddyName.isNotEmpty
                    ? '${_settings.buddyName} informieren?'
                    : 'Buddy informieren?',
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Du hast dein Limit erreicht. Soll dein Buddy Bescheid wissen?',
            style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441)),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _buddyNotified ? null : _openWhatsApp,
              icon: Icon(_buddyNotified ? Icons.check : Icons.send, size: 16),
              label: Text(_buddyNotified ? 'Nachricht geöffnet' : 'WhatsApp öffnen'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _buddyNotified
                    ? const Color(0xFF3B6D11)
                    : const Color(0xFF25D366),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaceWarning() {
    final secs = _secondsUntilNextDrink;
    final mins = secs ~/ 60;
    final remSecs = secs % 60;
    final countdown = secs > 0
        ? ' Warte noch ${mins}:${remSecs.toString().padLeft(2, '0')} min.'
        : '';
    Color bg = _paceIsCritical ? const Color(0xFFA32D2D).withOpacity(0.15) : const Color(0xFFBA7517).withOpacity(0.12);
    Color borderColor = _paceIsCritical ? const Color(0xFFE24B4A) : const Color(0xFFBA7517);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor.withOpacity(0.7), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_paceWarningText!, style: TextStyle(fontSize: 14, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
          if (countdown.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Icon(Icons.timer_outlined, size: 14, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441)),
                  const SizedBox(width: 6),
                  Text(
                    countdown,
                    style: TextStyle(
                      fontSize: 13,
                      color: _paceIsCritical ? const Color(0xFFE24B4A) : const Color(0xFFBA7517),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBACCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.15)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Blutalkohol (ca.)',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
                const SizedBox(height: 4),
                Text('${_estimatedBAC.toStringAsFixed(2)} ‰',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nüchtern',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
                const SizedBox(height: 4),
                Text(_soberTime,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDrinkButtons() {
    final drinks = [
      {'label': '🍺 Bier 3dl', 'units': 0.75},
      {'label': '🍺 Bier 5dl', 'units': 1.0},
      {'label': '🍾 Prosecco', 'units': 1.0},
      {'label': '🍷 Weiss Wein', 'units': 1.0},
      {'label': '🍷 Rosé Wein', 'units': 1.0},
      {'label': '🍷 Rot Wein', 'units': 0.8},
      {'label': '🥤 Longdrink', 'units': 1.5},
      {'label': '🍹 Cocktail', 'units': 1.5},
      {'label': '🥃 Shot', 'units': 1.5},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Getränk hinzufügen',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.6,
          children: drinks.map((d) {
            return GestureDetector(
              onTap: _pauseActive ? null : () => _addDrink(d['label'] as String, d['units'] as double),
              child: Container(
                decoration: BoxDecoration(
                  color: _pauseActive
                      ? Theme.of(context).colorScheme.primary.withOpacity(0.05)
                      : _paceIsCritical
                          ? const Color(0xFFA32D2D).withOpacity(0.12)
                          : _paceIsWarning
                              ? const Color(0xFFBA7517).withOpacity(0.1)
                              : Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _paceIsCritical
                        ? const Color(0xFFA32D2D).withOpacity(0.4)
                        : _paceIsWarning
                            ? const Color(0xFFBA7517).withOpacity(0.3)
                            : Theme.of(context).colorScheme.outline.withOpacity(0.15),
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(d['label'] as String, style: TextStyle(fontSize: 13, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
                    const SizedBox(height: 4),
                    Text('${(d['units'] as double).toStringAsFixed(1)} U',
                        style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildPauseTimer() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final secs = _pauseSecondsLeft;
    final mins = secs ~/ 60;
    final remSecs = secs % 60;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0D1A2A) : const Color(0xFFEBF3FB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withOpacity(0.4),
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(children: [
                Icon(Icons.pause_circle_outline,
                    color: Theme.of(context).colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text('Pause läuft',
                    style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF111110),
                    )),
              ]),
              TextButton(
                onPressed: _cancelPause,
                child: Text('Abbrechen',
                    style: TextStyle(fontSize: 12,
                        color: Theme.of(context).colorScheme.primary)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '${mins.toString().padLeft(2, '0')}:${remSecs.toString().padLeft(2, '0')}',
            style: TextStyle(
              fontSize: 52, fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
              letterSpacing: 4,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: _pauseEndTime != null
                  ? _pauseSecondsLeft /
                      _pauseEndTime!.difference(
                          _pauseEndTime!.subtract(Duration(
                              minutes: _pauseEndTime!
                                      .difference(DateTime.now())
                                      .inMinutes +
                                  1))).inSeconds.toDouble().clamp(0.001, 9999)
                  : 0,
              minHeight: 8,
              backgroundColor:
                  Theme.of(context).colorScheme.primary.withOpacity(0.15),
              valueColor: AlwaysStoppedAnimation<Color>(
                  Theme.of(context).colorScheme.primary),
            ),
          ),
          const SizedBox(height: 8),
          Text('Drink-Buttons gesperrt bis die Pause endet',
              style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? Colors.white.withOpacity(0.45)
                      : const Color(0xFF444441))),
        ],
      ),
    );
  }

  Widget _buildPauseButtons() {
    if (_drinks.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Pause einlegen',
            style: TextStyle(
              fontSize: 16, fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : const Color(0xFF111110),
            )),
        const SizedBox(height: 10),
        Row(children: [
          _pauseButton(30, '30 Min'),
          const SizedBox(width: 10),
          _pauseButton(60, '1 Std'),
          const SizedBox(width: 10),
          _pauseButton(120, '2 Std'),
        ]),
      ],
    );
  }

  Widget _pauseButton(int minutes, String label) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: GestureDetector(
        onTap: () => _startPause(minutes),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0D1A2A) : const Color(0xFFEBF3FB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Theme.of(context).colorScheme.primary.withOpacity(0.3),
            ),
          ),
          child: Column(
            children: [
              Icon(Icons.pause_circle_outline,
                  color: Theme.of(context).colorScheme.primary, size: 20),
              const SizedBox(height: 4),
              Text(label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Theme.of(context).colorScheme.primary,
                  )),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDrinkHistory() {
    if (_drinks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Verlauf heute',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
        const SizedBox(height: 12),
        ..._drinks.reversed.map((d) {
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.1)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(d.name, style: TextStyle(fontSize: 14, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
                Row(
                  children: [
                    Text(
                      '${d.time.hour.toString().padLeft(2, '0')}:${d.time.minute.toString().padLeft(2, '0')}',
                      style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441)),
                    ),
                    const SizedBox(width: 12),
                    Text('+${d.units.toStringAsFixed(1)}',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w500, color: Color(0xFF185FA5))),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

// ============================================================
// EINSTELLUNGEN SCREEN
// ============================================================
class SettingsScreen extends StatefulWidget {
  final AppSettings settings;
  const SettingsScreen({super.key, required this.settings});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late double _limit;
  late double _weight;
  late bool _isMale;
  late TextEditingController _buddyNameController;
  late TextEditingController _buddyPhoneController;
  late bool _isDarkMode;
  late int _reminderMinutes;

  @override
  void initState() {
    super.initState();
    _limit = widget.settings.limit;
    _weight = widget.settings.weightKg;
    _isMale = widget.settings.isMale;
    _buddyNameController = TextEditingController(text: widget.settings.buddyName);
    _buddyPhoneController = TextEditingController(text: widget.settings.buddyPhone);
    _isDarkMode = widget.settings.isDarkMode;
    _reminderMinutes = widget.settings.reminderMinutes;
  }

  @override
  void dispose() {
    _buddyNameController.dispose();
    _buddyPhoneController.dispose();
    super.dispose();
  }

  void _save() {
    widget.settings.limit = _limit;
    widget.settings.weightKg = _weight;
    widget.settings.isMale = _isMale;
    widget.settings.buddyName = _buddyNameController.text.trim();
    widget.settings.buddyPhone = _buddyPhoneController.text.trim();
    widget.settings.isDarkMode = _isDarkMode;
    widget.settings.reminderMinutes = _reminderMinutes;
    appDarkMode.value = _isDarkMode;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.arrow_back_ios_new, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441), size: 20),
                  ),
                  const SizedBox(width: 8),
                  Text('Einstellungen',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
                ],
              ),
              const SizedBox(height: 32),

              _buildSectionTitle('Trinklimit pro Abend'),
              const SizedBox(height: 12),
              _buildCard(
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('${_limit.toStringAsFixed(0)} Units',
                            style: const TextStyle(
                                fontSize: 28, fontWeight: FontWeight.bold, color: Color(0xFF185FA5))),
                        Text('ca. ${_limit.toStringAsFixed(0)} Bier (5dl)',
                            style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: Theme.of(context).colorScheme.primary,
                        inactiveTrackColor: Colors.white12,
                        thumbColor: Theme.of(context).colorScheme.primary,
                        overlayColor: Theme.of(context).colorScheme.primary.withOpacity(0.2),
                      ),
                      child: Slider(
                        value: _limit,
                        min: 1,
                        max: 10,
                        divisions: 9,
                        onChanged: (v) => setState(() => _limit = v),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('1', style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.35) : const Color(0xFF5F5E5A))),
                        Text('10', style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.35) : const Color(0xFF5F5E5A))),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline, size: 14, color: Color(0xFF185FA5)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'WHO-Empfehlung: max. 2 Units pro Tag für Frauen, 3 für Männer.',
                              style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              _buildSectionTitle('Körpergewicht'),
              const SizedBox(height: 12),
              _buildCard(
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('${_weight.toStringAsFixed(0)} kg',
                            style: TextStyle(
                                fontSize: 28, fontWeight: FontWeight.bold, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
                        Text('für BAK-Berechnung',
                            style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
                        inactiveTrackColor: Theme.of(context).colorScheme.onSurface.withOpacity(0.1),
                        thumbColor: Theme.of(context).colorScheme.onSurface,
                        overlayColor: Theme.of(context).colorScheme.onSurface.withOpacity(0.1),
                      ),
                      child: Slider(
                        value: _weight,
                        min: 40,
                        max: 140,
                        divisions: 100,
                        onChanged: (v) => setState(() => _weight = v),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('40 kg', style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.35) : const Color(0xFF5F5E5A))),
                        Text('140 kg', style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.35) : const Color(0xFF5F5E5A))),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              _buildSectionTitle('Biologisches Geschlecht'),
              const SizedBox(height: 4),
              Text('Beeinflusst die Widmark-Formel für die BAK-Schätzung.',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _buildGenderButton('Männlich', true, Icons.male)),
                  const SizedBox(width: 12),
                  Expanded(child: _buildGenderButton('Weiblich', false, Icons.female)),
                ],
              ),

              const SizedBox(height: 24),

              _buildSectionTitle('Buddy-Modus'),
              const SizedBox(height: 4),
              Text('Wird per WhatsApp informiert wenn du dein Limit erreichst.',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
              const SizedBox(height: 12),
              _buildCard(
                child: Column(
                  children: [
                    TextField(
                      controller: _buddyNameController,
                      style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110), fontSize: 14),
                      decoration: InputDecoration(
                        labelText: 'Name des Buddys',
                        labelStyle: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441), fontSize: 13),
                        prefixIcon: Icon(Icons.person_outline, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.35) : const Color(0xFF5F5E5A), size: 20),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF185FA5)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _buddyPhoneController,
                      keyboardType: TextInputType.phone,
                      style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110), fontSize: 14),
                      decoration: InputDecoration(
                        labelText: 'Handynummer (z.B. +41791234567)',
                        labelStyle: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441), fontSize: 13),
                        prefixIcon: Icon(Icons.phone_outlined, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.35) : const Color(0xFF5F5E5A), size: 20),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF185FA5)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3B6D11).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline, size: 13, color: Color(0xFF639922)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Nummer mit Ländervorwahl eingeben, z.B. +41 für die Schweiz.',
                              style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              _buildSectionTitle('Erinnerung'),
              const SizedBox(height: 4),
              Text('Erinnert dich wenn du seit X Minuten keinen Drink erfasst hast.',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
              const SizedBox(height: 12),
              _buildCard(
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _reminderMinutes >= 60 ? '${_reminderMinutes ~/ 60} Std' : '$_reminderMinutes Min',
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary),
                        ),
                        Text('nach letztem Drink',
                            style: TextStyle(fontSize: 12, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(children: [
                      _reminderChip(30, '30 Min'),
                      const SizedBox(width: 8),
                      _reminderChip(60, '1 Std'),
                      const SizedBox(width: 8),
                      _reminderChip(120, '2 Std'),
                      const SizedBox(width: 8),
                      _reminderChip(180, '3 Std'),
                    ]),
                  ],
                ),
              ),

              const SizedBox(height: 24),
              _buildSectionTitle('Erscheinungsbild'),
              const SizedBox(height: 12),
              _buildCard(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _isDarkMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                          color: _isDarkMode ? const Color(0xFF7F77DD) : const Color(0xFFBA7517),
                          size: 22,
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _isDarkMode ? 'Dunkles Design' : 'Helles Design',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                            ),
                            Text(
                              _isDarkMode ? 'Dunkel für den Ausgang' : 'Hell für tagsüber',
                              style: TextStyle(fontSize: 11, color: Colors.grey.withOpacity(0.6)),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Switch(
                      value: _isDarkMode,
                      onChanged: (v) {
                        setState(() => _isDarkMode = v);
                        appDarkMode.value = v;
                      },
                      activeColor: Theme.of(context).colorScheme.primary,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              const SizedBox(height: 40),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('Einstellungen speichern',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reminderChip(int minutes, String label) {
    final isSelected = _reminderMinutes == minutes;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _reminderMinutes = minutes),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? Theme.of(context).colorScheme.primary.withOpacity(0.15)
                : Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outline.withOpacity(0.2),
              width: isSelected ? 1.5 : 0.5,
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
              color: isSelected
                  ? Theme.of(context).colorScheme.primary
                  : (isDark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(title,
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110)));
  }

  Widget _buildCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.15)),
      ),
      child: child,
    );
  }

  Widget _buildGenderButton(String label, bool isMale, IconData icon) {
    final isSelected = _isMale == isMale;
    return GestureDetector(
      onTap: () => setState(() => _isMale = isMale),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: isSelected ? Theme.of(context).colorScheme.primary.withOpacity(0.1) : Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outline.withOpacity(0.2),
            width: isSelected ? 1.5 : 0.5,
          ),
        ),
        child: Column(
          children: [
            Icon(icon, color: isSelected ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurface.withOpacity(0.35), size: 28),
            const SizedBox(height: 6),
            Text(label,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                    color: isSelected ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurface.withOpacity(0.5))),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// STATISTIK SCREEN
// ============================================================
class StatsScreen extends StatefulWidget {
  final List<SessionEntry> sessions;
  final AppSettings settings;
  final List<DrinkEntry> todayDrinks;

  const StatsScreen({
    super.key,
    required this.sessions,
    required this.settings,
    required this.todayDrinks,
  });

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  int _weekOffset = 0; // 0 = aktuelle Woche, -1 = letzte Woche, etc.

  bool get _isCurrentWeek => _weekOffset == 0;

  String get _weekLabel {
    if (_weekOffset == 0) return 'Diese Woche';
    if (_weekOffset == -1) return 'Letzte Woche';
    final monday = _mondayOfWeek;
    final sunday = monday.add(const Duration(days: 6));
    return '${monday.day}.${monday.month} – ${sunday.day}.${sunday.month}';
  }

  // Montag der aktuellen (oder versetzten) Woche
  DateTime get _mondayOfWeek {
    final now = DateTime.now();
    final base = now.subtract(Duration(days: _weekOffset.abs() * 7));
    // Wochentag: 1=Mo, 7=So
    final daysFromMonday = base.weekday - 1;
    return DateTime(base.year, base.month, base.day - daysFromMonday);
  }

  // 7 Tage Mo–So aufbereiten
  List<Map<String, dynamic>> get _weekDays {
    final days = <Map<String, dynamic>>[];
    final monday = _mondayOfWeek;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    for (int i = 0; i < 7; i++) {
      final day = monday.add(Duration(days: i));
      final dayStart = DateTime(day.year, day.month, day.day);
      final isToday = dayStart == today && _weekOffset == 0;
      final isFuture = dayStart.isAfter(today);

      double units = 0;
      if (isToday) {
        units = widget.todayDrinks.fold(0.0, (sum, d) => sum + d.units);
      } else if (!isFuture) {
        final session = widget.sessions.where((s) =>
            s.date.year == dayStart.year &&
            s.date.month == dayStart.month &&
            s.date.day == dayStart.day).firstOrNull;
        units = session?.totalUnits ?? 0; // 0 wenn kein Drink an dem Tag
      }

      final dayNames = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
      days.add({
        'label': isToday ? 'Heute' : dayNames[day.weekday - 1],
        'date': '${day.day}.${day.month}',
        'units': units,
        'isToday': isToday,
        'isFuture': isFuture,
        'hasData': !isFuture, // vergangene Tage immer als "bekannt" behandeln
        'underLimit': !isFuture && units <= widget.settings.limit,
        'overLimit': !isFuture && units > widget.settings.limit,
      });
    }
    return days;
  }

  double get _weekAverage {
    final withData = _weekDays.where((d) => d['hasData']).toList();
    if (withData.isEmpty) return 0;
    return withData.fold(0.0, (sum, d) => sum + (d['units'] as double)) / withData.length;
  }

  int get _daysUnderLimit => _weekDays.where((d) => d['underLimit'] == true).length;

  int get _streak {
    int streak = 0;
    final allSessions = [...widget.sessions];
    final now = DateTime.now();
    for (int i = 0; i < 30; i++) {
      final day = now.subtract(Duration(days: i));
      final dayStart = DateTime(day.year, day.month, day.day);
      if (i == 0) {
        final todayUnits = widget.todayDrinks.fold(0.0, (sum, d) => sum + d.units);
        if (todayUnits > 0 && todayUnits <= widget.settings.limit) { streak++; continue; }
        else if (todayUnits == 0) continue;
        else break;
      }
      final session = allSessions.where((s) =>
          s.date.year == dayStart.year &&
          s.date.month == dayStart.month &&
          s.date.day == dayStart.day).firstOrNull;
      if (session == null) continue;
      if (session.underLimit) streak++;
      else break;
    }
    return streak;
  }

  @override
  Widget build(BuildContext context) {
    final days = _weekDays;
    final maxUnits = days.fold(0.0, (m, d) => (d['units'] as double) > m ? d['units'] as double : m);
    final barMax = maxUnits > widget.settings.limit ? maxUnits * 1.15 : widget.settings.limit * 1.3;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.arrow_back_ios_new, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.5) : const Color(0xFF444441), size: 20),
                  ),
                  const SizedBox(width: 8),
                  Text('Statistik',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
                ],
              ),
              const SizedBox(height: 24),

              // Summary cards
              Row(
                children: [
                  Expanded(child: _statCard('Ø pro Abend', '${_weekAverage.toStringAsFixed(1)} U', Icons.show_chart)),
                  const SizedBox(width: 12),
                  Expanded(child: _statCard('Unter Limit', '$_daysUnderLimit / 7', Icons.check_circle_outline)),
                  const SizedBox(width: 12),
                  Expanded(child: _statCard('Streak', '$_streak Tage', Icons.local_fire_department_outlined)),
                ],
              ),
              const SizedBox(height: 24),

              // Bar chart
              // Week navigation
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.15)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      onPressed: () => setState(() => _weekOffset--),
                      icon: const Icon(Icons.chevron_left, color: Colors.white70),
                      tooltip: 'Vorherige Woche',
                    ),
                    Column(
                      children: [
                        Text(_weekLabel,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
                        if (!_isCurrentWeek)
                          Text(
                            '${_weekDays.first['date']} – ${_weekDays.last['date']}',
                            style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441)),
                          ),
                      ],
                    ),
                    IconButton(
                      onPressed: _isCurrentWeek ? null : () => setState(() => _weekOffset++),
                      icon: Icon(Icons.chevron_right,
                          color: _isCurrentWeek ? Colors.white24 : Colors.white70),
                      tooltip: 'Nächste Woche',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.15)),
                ),
                child: Column(
                  children: [
                    SizedBox(
                      height: 180,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: days.map((day) {
                          final units = day['units'] as double;
                          final ratio = barMax > 0 ? (units / barMax).clamp(0.0, 1.0) : 0.0;
                          final limitRatio = (widget.settings.limit / barMax).clamp(0.0, 1.0);

                          Color barColor;
                          if (day['isFuture'] as bool) {
                            barColor = Colors.white.withOpacity(0.05);
                          } else if (day['overLimit'] as bool) {
                            barColor = const Color(0xFFA32D2D);
                          } else {
                            barColor = Theme.of(context).colorScheme.primary;
                          }
                          if (day['isToday'] as bool) {
                            barColor = barColor.withOpacity(1.0);
                          }

                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: Stack(
                                alignment: Alignment.bottomCenter,
                                children: [
                                  // Limit-Linie
                                  Positioned(
                                    bottom: 180 * limitRatio - 1,
                                    left: 0,
                                    right: 0,
                                    child: Container(
                                      height: 1,
                                      color: Colors.white.withOpacity(0.15),
                                    ),
                                  ),
                                  // Bar
                                  FractionallySizedBox(
                                    heightFactor: ratio > 0 ? ratio : 0.02,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: barColor,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Labels
                    Row(
                      children: days.map((day) {
                        return Expanded(
                          child: Text(
                            day['label'] as String,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              color: (day['isToday'] as bool)
                                  ? (Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))
                                  : (Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.4) : const Color(0xFF5F5E5A)),
                              fontWeight: (day['isToday'] as bool)
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    // Legende
                    Row(
                      children: [
                        _legendDot(Theme.of(context).colorScheme.primary, 'Unter Limit'),
                        const SizedBox(width: 16),
                        _legendDot(const Color(0xFFA32D2D), 'Über Limit'),
                        const Spacer(),
                        Container(
                          width: 20,
                          height: 1,
                          color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.35) : const Color(0xFF5F5E5A),
                        ),
                        const SizedBox(width: 6),
                        Text('Limit (${widget.settings.limit.toStringAsFixed(0)} U)',
                            style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Session-Verlauf
              if (widget.sessions.isNotEmpty) ...[
                Text('Vergangene Abende',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
                const SizedBox(height: 12),
                ...widget.sessions.reversed.take(10).map((s) {
                  final dayNames = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
                  final dayName = dayNames[s.date.weekday - 1];
                  final dateStr = '$dayName, ${s.date.day}.${s.date.month}.${s.date.year}';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.1)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          s.underLimit ? Icons.check_circle : Icons.cancel,
                          size: 16,
                          color: s.underLimit ? const Color(0xFF639922) : const Color(0xFFA32D2D),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(dateStr,
                              style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.7))),
                        ),
                        Text(
                          '${s.totalUnits.toStringAsFixed(1)} Units',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: s.underLimit ? const Color(0xFF639922) : const Color(0xFFA32D2D),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ] else
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardColor,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.15)),
                  ),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(Icons.bar_chart, size: 40, color: Colors.white.withOpacity(0.2)),
                        const SizedBox(height: 12),
                        Text(
                          'Noch keine vergangenen Abende.\nNach dem ersten Abend erscheint hier dein Verlauf.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statCard(String label, String value, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 8),
          Text(value,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF111110))),
          const SizedBox(height: 2),
          Text(label,
              style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withOpacity(0.45) : const Color(0xFF444441))),
      ],
    );
  }
}