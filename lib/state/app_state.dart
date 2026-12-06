import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/proxy.dart';
import '../services/connection_backend.dart';
import '../services/ping.dart';

enum ConnectionStatus { off, connecting, on }

/// Какие приложения пускать через прокси.
enum AppsMode {
  all('Все'),
  only('Только эти'),
  except('Кроме этих');

  const AppsMode(this.label);
  final String label;
}

/// Всё состояние приложения + сохранение на диск.
class AppState extends ChangeNotifier {
  AppState._(this._prefs) : _backend = ConnectionBackend.forPlatform(_prefs);

  final SharedPreferences _prefs;
  final ConnectionBackend _backend;

  /// Трафик реально идёт через прокси (Windows) или пока только проверка (Android).
  bool get routesTraffic => _backend.routesTraffic;

  /// Есть ли экран «Приложения» на этой платформе.
  bool get perAppRouting => _backend.perAppRouting;

  static Future<AppState> load() async {
    final s = AppState._(await SharedPreferences.getInstance());
    s._restore();
    try {
      await s._backend.recover();
    } catch (e) {
      debugPrint('Hopper: не удалось вернуть системные настройки: $e');
    }
    return s;
  }

  // ---------- Прокси ----------

  List<Proxy> _proxies = [];
  List<Proxy> get proxies => List.unmodifiable(_proxies);

  String? _selectedId;
  Proxy? get selected {
    for (final p in _proxies) {
      if (p.id == _selectedId) return p;
    }
    return _proxies.isEmpty ? null : _proxies.first;
  }

  final Map<String, PingResult> _pings = {};
  PingResult? pingOf(String id) => _pings[id];

  bool _checkingAll = false;
  bool get checkingAll => _checkingAll;

  void select(String id) {
    if (_selectedId == id) return;
    _selectedId = id;
    _save();
    notifyListeners();
    // Подключены — переключаемся на новый сервер.
    if (_status == ConnectionStatus.on) connect();
  }

  /// Добавляет новый или обновляет существующий (по id).
  Proxy upsert(Proxy p) {
    final i = _proxies.indexWhere((e) => e.id == p.id);
    late Proxy saved;
    if (p.id.isEmpty || i < 0) {
      saved = Proxy(
        id: DateTime.now().microsecondsSinceEpoch.toRadixString(36),
        type: p.type,
        host: p.host,
        port: p.port,
        name: p.name,
        username: p.username,
        password: p.password,
      );
      _proxies.add(saved);
      _selectedId ??= saved.id;
    } else {
      saved = p;
      _proxies[i] = p;
      _pings.remove(p.id);
    }
    _save();
    notifyListeners();
    checkOne(saved);
    return saved;
  }

  void remove(String id) {
    _proxies.removeWhere((p) => p.id == id);
    _pings.remove(id);
    if (_selectedId == id) {
      _selectedId = _proxies.isEmpty ? null : _proxies.first.id;
      if (_status != ConnectionStatus.off) disconnect();
    }
    _save();
    notifyListeners();
  }

  /// Импорт списка ссылок. Дубликаты (тот же тип+адрес+логин) пропускаются.
  int importAll(List<Proxy> list) {
    var added = 0;
    for (final p in list) {
      final dup = _proxies.any(
        (e) =>
            e.type == p.type &&
            e.address == p.address &&
            e.username == p.username,
      );
      if (!dup) {
        upsert(p);
        added++;
      }
    }
    return added;
  }

  String exportAll() => _proxies.map((p) => p.toUri()).join('\n');

  Future<void> checkOne(Proxy p) async {
    _pings[p.id] = const PingPending();
    notifyListeners();
    final r = await pingProxy(p);
    if (!_proxies.any((e) => e.id == p.id)) return;
    _pings[p.id] = r;
    notifyListeners();
  }

  Future<void> checkAll() async {
    if (_checkingAll) return;
    _checkingAll = true;
    notifyListeners();
    // Минимум одна полная анимация иконки, даже если всё ответило мгновенно.
    await Future.wait([
      ..._proxies.map(checkOne),
      Future<void>.delayed(const Duration(milliseconds: 700)),
    ]);
    _checkingAll = false;
    notifyListeners();
  }

  // ---------- Подключение ----------
  //
  // Windows: локальный мост + системный прокси — трафик идёт по-настоящему.
  // Android: туннель (VpnService + tun2socks) — следующий этап; пока
  // «Подключить» только проверяет сервер (пинг, тип, логин/пароль).

  ConnectionStatus _status = ConnectionStatus.off;
  ConnectionStatus get status => _status;

  String? _lastError;
  String? get lastError => _lastError;

  int _connectSeq = 0;

  Future<void> connect() async {
    final p = selected;
    if (p == null) {
      _lastError = 'Сначала добавьте прокси';
      notifyListeners();
      return;
    }
    final seq = ++_connectSeq;
    _status = ConnectionStatus.connecting;
    _lastError = null;
    notifyListeners();

    final results = await Future.wait([
      pingProxy(p),
      // Чтобы анимация подключения успела «прожиться».
      Future<PingResult>.delayed(
        const Duration(milliseconds: 900),
        () => const PingPending(),
      ),
    ]);
    if (seq != _connectSeq) return; // отменили или переподключились
    final r = results.first;
    _pings[p.id] = r;
    if (r is! PingOk) {
      _fail('${p.title} не отвечает');
      return;
    }
    final err = await _backend.start(p);
    if (seq != _connectSeq) return;
    if (err != null) {
      _fail(err);
      return;
    }
    _status = ConnectionStatus.on;
    notifyListeners();
  }

  void _fail(String message) {
    _status = ConnectionStatus.off;
    _lastError = message;
    notifyListeners();
    unawaited(_backend.stop());
  }

  Future<void> disconnect() async {
    _connectSeq++;
    _status = ConnectionStatus.off;
    _lastError = null;
    notifyListeners();
    await _backend.stop();
  }

  void toggleConnection() =>
      _status == ConnectionStatus.off ? connect() : disconnect();

  // ---------- Приложения ----------

  AppsMode _appsMode = AppsMode.all;
  AppsMode get appsMode => _appsMode;
  set appsMode(AppsMode m) {
    _appsMode = m;
    _save();
    notifyListeners();
  }

  Set<String> _pickedApps = {};
  Set<String> get pickedApps => Set.unmodifiable(_pickedApps);

  void toggleApp(String pkg) {
    _pickedApps.contains(pkg) ? _pickedApps.remove(pkg) : _pickedApps.add(pkg);
    _save();
    notifyListeners();
  }

  // ---------- Настройки ----------

  bool _autostart = false;
  bool get autostart => _autostart;
  set autostart(bool v) => _set(() => _autostart = v);

  bool _reconnect = true;
  bool get reconnect => _reconnect;
  set reconnect(bool v) => _set(() => _reconnect = v);

  bool _speedInNotification = true;
  bool get speedInNotification => _speedInNotification;
  set speedInNotification(bool v) => _set(() => _speedInNotification = v);

  /// Пока по умолчанию светлая: тёмная тема ещё не вычитана по макетам.
  ThemeMode _themeMode = ThemeMode.light;
  ThemeMode get themeMode => _themeMode;
  set themeMode(ThemeMode m) => _set(() => _themeMode = m);

  void _set(VoidCallback f) {
    f();
    _save();
    notifyListeners();
  }

  // ---------- Сохранение ----------

  static const _key = 'hopper.state.v1';

  void _restore() {
    final raw = _prefs.getString(_key);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      _proxies = (j['proxies'] as List? ?? const [])
          .map((e) => Proxy.fromJson((e as Map).cast<String, Object?>()))
          .toList();
      _selectedId = j['selected'] as String?;
      _appsMode = AppsMode.values.asNameMap()[j['appsMode']] ?? AppsMode.all;
      _pickedApps = (j['pickedApps'] as List? ?? const [])
          .cast<String>()
          .toSet();
      _autostart = j['autostart'] as bool? ?? false;
      _reconnect = j['reconnect'] as bool? ?? true;
      _speedInNotification = j['speed'] as bool? ?? true;
      _themeMode = ThemeMode.values.asNameMap()[j['theme']] ?? ThemeMode.light;
    } catch (e) {
      debugPrint('Hopper: не удалось прочитать настройки: $e');
    }
  }

  void _save() {
    unawaited(
      _prefs.setString(
        _key,
        jsonEncode({
          'proxies': _proxies.map((p) => p.toJson()).toList(),
          'selected': _selectedId,
          'appsMode': _appsMode.name,
          'pickedApps': _pickedApps.toList(),
          'autostart': _autostart,
          'reconnect': _reconnect,
          'speed': _speedInNotification,
          'theme': _themeMode.name,
        }),
      ),
    );
  }
}

/// Доступ к состоянию из любого виджета: `AppScope.of(context)`.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Без подписки на изменения (для обработчиков нажатий).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
