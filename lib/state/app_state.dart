import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/availability.dart';
import '../models/proxy.dart';
import '../services/connection_backend.dart';
import '../services/local_bridge.dart';
import '../services/ping.dart';
import '../services/profile_store.dart';
import '../services/windows_updates.dart';
import 'availability_checks.dart';

enum ConnectionStatus { off, connecting, on }

/// Какие приложения пускать через прокси.
enum AppsMode {
  all('Все'),
  only('Только эти'),
  except('Кроме этих');

  const AppsMode(this.label);
  final String label;
}

/// Как программы подключаются к Hopper на компьютере.
enum ConnectMode {
  system('Системный прокси', 'Системный'),
  tun('Весь трафик (TUN)', 'TUN'),
  local('Локальный прокси', 'Прокси');

  const ConnectMode(this.label, this.shortLabel);
  final String label;
  final String shortLabel;
}

/// Всё состояние приложения + сохранение на диск.
class AppState extends ChangeNotifier {
  AppState._(this._profiles, this._backend);

  final ProfileStore _profiles;
  bool _storageLocked = false;
  final ConnectionBackend _backend;

  /// Поддерживается ли подключение на этой платформе.
  bool get routesTraffic => _backend.routesTraffic;

  /// Выбор приложений работает (Android — да; Windows — только в TUN).
  bool get perAppRouting => _backend.perAppRouting;

  bool get linuxDesktop => _backend is LinuxBackend;

  WindowsUpdates? _windowsUpdates;
  WindowsUpdates? get windowsUpdates => _windowsUpdates;

  List<ConnectMode> get desktopModes => switch (_backend) {
    LinuxBackend(:final system) => [
      if (system.available) ConnectMode.system,
      ConnectMode.local,
    ],
    _ => ConnectMode.values,
  };

  static Future<AppState> load({ConnectionBackend? backend}) async {
    final prefs = await SharedPreferences.getInstance();
    final s = AppState._(
      ProfileStore(prefs),
      backend ?? ConnectionBackend.forPlatform(prefs),
    );
    s._backend.onStatus = s._externalStatus;
    if (Platform.isWindows && s._backend is WindowsBackend) {
      s._windowsUpdates = WindowsUpdates(prefs);
    }
    await s._restore();
    if (!s.desktopModes.contains(s.connectMode)) {
      s._connectMode = ConnectMode.local;
    }
    if (Platform.isAndroid) {
      // Android owns the enabled launcher component across app restarts.
      try {
        s._darkIcon = await _iconChannel.invokeMethod<bool>('isDark') ?? false;
      } on PlatformException {
        // Keep the last saved value if PackageManager is unavailable.
      }
    }
    try {
      await s._backend.recover();
    } catch (e) {
      s._lastError = 'Не удалось восстановить состояние подключения: $e';
    }
    return s;
  }

  // ---------- Прокси ----------

  List<Proxy> _proxies = [];
  List<Proxy> get proxies => List.unmodifiable(_proxies);

  // Windows can return the same timestamp for an entire clipboard import.
  // Reserve existing IDs first, then allocate one per row, even in one tick.
  final _reservedIds = <String>{};
  int _nextId = DateTime.now().microsecondsSinceEpoch;

  String _allocateId() {
    while (true) {
      final id = (_nextId++).toRadixString(36);
      if (_reservedIds.add(id)) return id;
    }
  }

  bool _repairIds() {
    for (final p in _proxies) {
      _reservedIds.add(p.id);
      if (p.viaId != null) _reservedIds.add(p.viaId!);
    }
    // byId and selected have always returned the first match. Leave its ID
    // intact so selection and existing chain references keep their meaning.
    final seen = <String>{};
    var changed = false;
    for (var i = 0; i < _proxies.length; i++) {
      final p = _proxies[i];
      if (p.id.isNotEmpty && seen.add(p.id)) continue;
      _proxies[i] = p.copyWith(id: _allocateId());
      changed = true;
    }
    return changed;
  }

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

  late final availability = AvailabilityChecks(
    _backend.checkTarget,
    onFinished: _save,
  );

  void setChecks(CheckSettings value) =>
      _set(() => availability.configure(value));

  void checkSites({Proxy? proxy, bool draft = false}) {
    availability.start({
      for (final p in proxy == null ? _proxies : [proxy])
        if (canRouteVia(p, p.viaId)) (draft ? '' : p.id): chainFor(p),
    });
  }

  Proxy? byId(String? id) {
    for (final p in _proxies) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Не разрешаем переключению маршрута молча отбросить один из узлов.
  bool canRouteVia(Proxy p, String? viaId) {
    final ids = {p.id};
    var next = viaId;
    while (next != null) {
      if (!ids.add(next) || ids.length > 6) return false;
      final item = byId(next);
      if (item == null) return false;
      next = item.viaId;
    }
    return true;
  }

  List<Proxy> chainFor(Proxy p) {
    final chain = <Proxy>[p];
    var cur = byId(p.viaId);
    while (cur != null && chain.length < 6 && !chain.contains(cur)) {
      chain.insert(0, cur);
      cur = byId(cur.viaId);
    }
    return chain;
  }

  void select(String id) {
    if (_selectedId == id || byId(id) == null) return;
    _selectedId = id;
    _save();
    notifyListeners();
    // Подключены — переключаемся на новый сервер.
    if (_status != ConnectionStatus.off) connect();
  }

  /// Добавляет новый или обновляет существующий (по id).
  Proxy upsert(Proxy p) {
    if (p.error != null || !canRouteVia(p, p.viaId)) {
      throw ArgumentError(p.error ?? 'Недопустимая цепочка прокси');
    }
    final i = _proxies.indexWhere((e) => e.id == p.id);
    late Proxy saved;
    if (p.id.isEmpty || i < 0) {
      saved = p.copyWith(id: _allocateId());
      _proxies.add(saved);
      _selectedId ??= saved.id;
    } else {
      saved = p;
      _proxies[i] = p;
      _pings.remove(p.id);
      availability.invalidate(p.id);
    }
    _save();
    notifyListeners();
    checkOne(saved);
    if (i >= 0 && selected != null && chainFor(selected!).contains(saved)) {
      _restartIfOn();
    }
    return saved;
  }

  void remove(String id) {
    if (selected != null &&
        chainFor(selected!).any((e) => e.id == id) &&
        _status != ConnectionStatus.off) {
      disconnect();
    }
    _proxies.removeWhere((p) => p.id == id);
    // Кто ходил через удалённый — теперь напрямую.
    _proxies = [
      for (final p in _proxies)
        p.viaId == id ? p.copyWith(viaId: () => null) : p,
    ];
    _pings.remove(id);
    availability.invalidate(id);
    if (_selectedId == id) {
      _selectedId = _proxies.isEmpty ? null : _proxies.first.id;
    }
    _save();
    notifyListeners();
  }

  /// Импорт списка ссылок. Дубликаты (тот же тип+адрес+логин) пропускаются.
  int importAll(List<Proxy> list) {
    // Imported IDs never identify existing rows. Publish the entire list and
    // its selection together, including when a protected profile is saved.
    final seen = {for (final p in _proxies) (p.type, p.address, p.username)};
    final added = <Proxy>[];
    for (final p in list) {
      final key = (p.type, p.address, p.username);
      if (p.error != null || seen.contains(key)) continue;
      final row = p.copyWith(id: _allocateId());
      if (!canRouteVia(row, row.viaId)) continue;
      seen.add(key);
      added.add(row);
    }
    if (added.isEmpty) return 0;
    _proxies.addAll(added);
    _selectedId ??= added.first.id;
    for (final p in added) {
      _pings[p.id] = const PingPending();
    }
    _save();
    notifyListeners();
    for (final p in added) {
      unawaited(_finishPing(p));
    }
    return added.length;
  }

  Future<void> checkOne(Proxy p) {
    _pings[p.id] = const PingPending();
    notifyListeners();
    return _finishPing(p);
  }

  Future<void> _finishPing(Proxy p) async {
    final r = await measure(p);
    if (_disposed || !identical(byId(p.id), p)) return;
    _pings[p.id] = r;
    notifyListeners();
  }

  /// Пинг: напрямую — время TCP-соединения; через цепочку — время,
  /// за которое удалось дойти до сервера через все прыжки.
  Future<PingResult> measure(Proxy p) async {
    if (p.viaId == null || byId(p.viaId) == null) return pingProxy(p);
    final sw = Stopwatch()..start();
    final err = await LocalBridge.probe(chainFor(p));
    return err == null ? PingOk(sw.elapsedMilliseconds) : const PingFailed();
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
    if (!_disposed) notifyListeners();
  }

  // ---------- Подключение ----------

  ConnectionStatus _status = ConnectionStatus.off;
  ConnectionStatus get status => _status;
  String? _lastError;
  String? get lastError => _lastError;

  int _connectSeq = 0;
  bool _disposed = false;
  bool _busy = false;
  Future<void> _operations = Future.value();
  Future<bool> _saved = Future.value(true);
  Future<bool> flush() => _saved;
  Timer? _retry;
  Completer<String?>? _pendingProbe;

  void _externalStatus(ConnectionStatus status, String? error) {
    if (_disposed || _busy) return;
    _status = status;
    _lastError = error;
    if ((Platform.isWindows || Platform.isLinux) &&
        status == ConnectionStatus.off &&
        error != null) {
      // Release the previous listener, routes and WinINET settings even when
      // the user has disabled automatic recovery.
      _retry?.cancel();
      final seq = ++_connectSeq;
      _busy = true;
      _queue(seq, () async {
        await _backend.stop();
        if (!_disposed && seq == _connectSeq && reconnect) {
          _retry = Timer(
            const Duration(seconds: 5),
            () => connect(retrying: true),
          );
        }
      });
    }
    notifyListeners();
  }

  // Native start/stop must never overlap. Slow probes are cancellable by
  // generation, so a late reply cannot undo a disconnect or server change.
  Future<void> _queue(int seq, Future<void> Function() action) {
    return _operations = _operations.then((_) async {
      if (seq != _connectSeq) return;
      try {
        await action();
      } catch (e) {
        if (seq != _connectSeq) return;
        _status = ConnectionStatus.off;
        _lastError = 'Ошибка подключения: $e';
        try {
          await _backend.stop();
        } catch (_) {
          _lastError = 'Проверьте системные настройки прокси: $e';
        }
      } finally {
        if (seq == _connectSeq) {
          _busy = false;
          if (!_disposed) notifyListeners();
        }
      }
    });
  }

  Future<void> connect({bool retrying = false}) async {
    _retry?.cancel();
    final p = selected;
    if (p == null) {
      _lastError = 'Сначала добавьте прокси';
      notifyListeners();
      return;
    }
    final seq = ++_connectSeq;
    _busy = true;
    _status = ConnectionStatus.connecting;
    _lastError = null;
    notifyListeners();

    _pendingProbe?.complete(null);
    _pendingProbe = null;
    final options = BackendOptions(
      mode: connectMode,
      localPort: localPort,
      lan: lanAccess,
      appsMode: appsMode,
      apps: pickedApps,
      reconnect: reconnect,
    );
    final chain = chainFor(p);
    await _queue(seq, () async {
      String? error;
      final perApp =
          perAppRouting &&
          (_backend is! DesktopBackend || options.mode == ConnectMode.tun);
      if (options.appsMode == AppsMode.only && options.apps.isEmpty && perApp) {
        error = 'Выберите хотя бы одно приложение';
      } else if (!canRouteVia(p, p.viaId) ||
          chain.any((e) => e.error != null)) {
        error = 'Проверьте адреса и цепочку прокси';
      } else if (!await _saved) {
        error = 'Настройки не сохранились. Проверьте свободное место.';
      }
      if (seq != _connectSeq) return;
      error ??= await _backend.prepare(options);
      if (seq != _connectSeq) return;
      if (error == null) {
        final timer = Stopwatch()..start();
        final cancel = _pendingProbe = Completer<String?>();
        error = await Future.any([_backend.probe(chain), cancel.future]);
        if (seq != _connectSeq) return;
        _pendingProbe = null;
        _pings[p.id] = error == null
            ? PingOk(timer.elapsedMilliseconds.clamp(1, 99999))
            : const PingFailed();
      }
      error ??= await _backend.start(chain, options);
      if (seq != _connectSeq) return;
      if (error != null) {
        await _backend.stop();
        if (seq != _connectSeq) return;
        _lastError = error;
        _status = ConnectionStatus.off;
        if (retrying && reconnect && seq == _connectSeq) {
          _retry = Timer(
            const Duration(seconds: 10),
            () => connect(retrying: true),
          );
        }
      } else {
        _status = ConnectionStatus.on;
      }
    });
  }

  Future<void> disconnect() {
    _retry?.cancel();
    final seq = ++_connectSeq;
    _busy = true;
    _status = ConnectionStatus.off;
    _lastError = null;
    notifyListeners();
    _pendingProbe?.complete(null);
    _pendingProbe = null;
    _backend.cancelPending();
    return _queue(seq, _backend.stop);
  }

  void toggleConnection() =>
      _status == ConnectionStatus.off ? connect() : disconnect();

  void _restartIfOn() {
    if (_status != ConnectionStatus.off) connect();
  }

  @override
  void dispose() {
    _disposed = true;
    _windowsUpdates?.dispose();
    availability.dispose();
    ++_connectSeq;
    _retry?.cancel();
    _pendingProbe?.complete(null);
    _backend.dispose();
    super.dispose();
  }

  // ---------- Приложения ----------

  AppsMode _appsMode = AppsMode.all;
  AppsMode get appsMode => _appsMode;
  set appsMode(AppsMode m) {
    if (m == _appsMode) return;
    _appsMode = m;
    _save();
    notifyListeners();
    if (_backend is! DesktopBackend || connectMode == ConnectMode.tun) {
      _restartIfOn();
    }
  }

  Set<String> _pickedApps = {};
  Set<String> get pickedApps => Set.unmodifiable(_pickedApps);

  /// Apply a Windows rule in one save and at most one reconnect. Never start a
  /// tunnel while the user is still choosing the first item in an empty list.
  void setProgramRule(AppsMode mode, Set<String> programs) {
    if (!perAppRouting || !desktopModes.contains(ConnectMode.tun)) return;
    final keys = {for (final program in programs) program.toLowerCase()};
    final tun = mode != AppsMode.all && keys.isNotEmpty;
    if (mode == _appsMode &&
        keys.length == _pickedApps.length &&
        keys.containsAll(_pickedApps) &&
        (!tun || connectMode == ConnectMode.tun)) {
      return;
    }
    _set(() {
      _appsMode = mode;
      _pickedApps = keys;
      if (tun) _connectMode = ConnectMode.tun;
    });
    if (connectMode == ConnectMode.tun) _restartIfOn();
  }

  void toggleApp(String pkg) {
    _pickedApps.contains(pkg) ? _pickedApps.remove(pkg) : _pickedApps.add(pkg);
    _save();
    notifyListeners();
    if (appsMode != AppsMode.all &&
        (_backend is! DesktopBackend || connectMode == ConnectMode.tun)) {
      _restartIfOn();
    }
  }

  // ---------- Настройки ----------

  bool _autostart = false;
  bool get autostart => _autostart;
  set autostart(bool v) => _set(() => _autostart = v);

  bool _reconnect = true;
  bool get reconnect => _reconnect;
  set reconnect(bool v) {
    if (_reconnect == v) return;
    _set(() => _reconnect = v);
    if (!v) _retry?.cancel();
    _updatePreferences();
  }

  bool _speedInNotification = true;
  bool get speedInNotification => _speedInNotification;
  set speedInNotification(bool v) {
    if (_speedInNotification == v) return;
    _set(() => _speedInNotification = v);
    _updatePreferences();
  }

  // Neither setting changes the route. Let a pending start finish, and skip
  // an obsolete update if the user has already switched or disconnected.
  int _preferenceRevision = 0;
  void _updatePreferences() {
    if (_status == ConnectionStatus.off) return;
    final revision = ++_preferenceRevision;
    final session = _connectSeq;
    final saved = _saved;
    unawaited(
      _operations.then((_) async {
        if (!await saved ||
            _disposed ||
            revision != _preferenceRevision ||
            session != _connectSeq ||
            _status == ConnectionStatus.off) {
          return;
        }
        try {
          await _backend.updatePreferences(
            reconnect: reconnect,
            showSpeed: speedInNotification,
          );
        } catch (_) {
          if (!_disposed &&
              session == _connectSeq &&
              revision == _preferenceRevision) {
            _lastError = 'Настройки применятся при следующем подключении.';
            notifyListeners();
          }
        }
      }),
    );
  }

  // ----- Компьютер -----

  ConnectMode _connectMode = ConnectMode.system;
  ConnectMode get connectMode => _connectMode;
  set connectMode(ConnectMode m) {
    if (m == _connectMode || !desktopModes.contains(m)) return;
    _set(() => _connectMode = m);
    _restartIfOn();
  }

  bool _startWithSystem = false;
  bool get startWithSystem => _startWithSystem;
  set startWithSystem(bool v) => _set(() => _startWithSystem = v);

  bool _closeToTray = true;
  bool get closeToTray => _closeToTray;
  set closeToTray(bool v) => _set(() => _closeToTray = v);

  bool _lanAccess = false;
  bool get lanAccess => _lanAccess;
  set lanAccess(bool v) {
    _set(() => _lanAccess = v);
    _restartIfOn();
  }

  /// Порт моста (SOCKS5 + HTTP). 0 — любой свободный.
  int _localPort = 7890;
  int get localPort => _localPort;
  int get effectiveLocalPort => _status == ConnectionStatus.on
      ? _backend.listeningPort ?? localPort
      : localPort;
  String get localEndpoint => '127.0.0.1:$effectiveLocalPort';

  set localPort(int v) {
    if (v == _localPort) return;
    _set(() => _localPort = v);
    _restartIfOn();
  }

  /// Программы, добавленные вручную через «Выбрать .exe» (полные пути).
  List<String> _customExes = [];
  List<String> get customExes => List.unmodifiable(_customExes);
  void addCustomExe(String path) {
    if (_customExes.any((e) => e.toLowerCase() == path.toLowerCase())) return;
    _set(() => _customExes = [..._customExes, path]);
  }

  ThemeMode _themeMode = ThemeMode.light;
  ThemeMode get themeMode => _themeMode;
  set themeMode(ThemeMode m) => _set(() => _themeMode = m);

  static const _iconChannel = MethodChannel('hopper/icon');
  bool _darkIcon = false;
  bool get darkIcon => _darkIcon;

  Future<void> setDarkIcon(bool value) async {
    if (value == _darkIcon) return;
    if (Platform.isAndroid) {
      await _iconChannel.invokeMethod<void>('setDark', value);
    }
    if (!_disposed) _set(() => _darkIcon = value);
  }

  void _set(VoidCallback f) {
    f();
    _save();
    notifyListeners();
  }

  // ---------- Сохранение ----------

  Future<void> _restore() async {
    try {
      final raw = await _profiles.read();
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, Object?>;
      _proxies = (j['proxies'] as List? ?? const [])
          .map((e) => Proxy.fromJson((e as Map).cast<String, Object?>()))
          .toList();
      final repairedIds = _repairIds();
      _selectedId = j['selected'] as String?;
      _selectedId = selected?.id;
      _appsMode = AppsMode.values.asNameMap()[j['appsMode']] ?? AppsMode.all;
      _pickedApps = (j['pickedApps'] as List? ?? const [])
          .cast<String>()
          .map((key) => _backend is WindowsBackend ? key.toLowerCase() : key)
          .toSet();
      _autostart = j['autostart'] as bool? ?? false;
      _reconnect = j['reconnect'] as bool? ?? true;
      _speedInNotification = j['speed'] as bool? ?? true;
      _themeMode = ThemeMode.values.asNameMap()[j['theme']] ?? ThemeMode.light;
      _darkIcon = j['darkIcon'] == true;
      _connectMode =
          ConnectMode.values.asNameMap()[j['connectMode']] ??
          ConnectMode.system;
      _startWithSystem = j['startWithSystem'] as bool? ?? false;
      _closeToTray = j['closeToTray'] as bool? ?? true;
      _lanAccess = j['lan'] as bool? ?? false;
      _localPort = j['localPort'] as int? ?? 7890;
      _customExes = (j['customExes'] as List? ?? const []).cast<String>();
      availability.configure(CheckSettings.fromJson(j['checks']));
      if (!repairedIds) {
        availability.restore(j['checkResults'], chainFor, _proxies);
      }
      if (repairedIds ||
          (!_profiles.protected && _proxies.any((p) => p.hasAuth))) {
        _save();
        await flush();
      }
    } catch (_) {
      // Do not replace an unreadable snapshot with an empty one on startup.
      _storageLocked = true;
      _saved = Future.value(false);
      _lastError = 'Не удалось открыть сохранённые профили. Проверьте доступ к хранилищу.';
    }
  }

  void _save() {
    if (_storageLocked) return;
    final sensitive = _proxies.any((p) => p.hasAuth);
    final data = jsonEncode({
      'proxies': _proxies.map((p) => p.toJson()).toList(),
      'selected': _selectedId,
      'appsMode': _appsMode.name,
      'pickedApps': _pickedApps.toList(),
      'autostart': _autostart,
      'reconnect': _reconnect,
      'speed': _speedInNotification,
      'theme': _themeMode.name,
      'darkIcon': _darkIcon,
      'connectMode': _connectMode.name,
      'startWithSystem': _startWithSystem,
      'closeToTray': _closeToTray,
      'lan': _lanAccess,
      'localPort': _localPort,
      'customExes': _customExes,
      'checks': availability.settings.toJson(),
      'checkResults': availability.snapshot(),
    });
    // Serialise writes: a slow OS key operation must not undo a newer edit.
    _saved = _saved
        .then((_) => _profiles.save(data, sensitive: sensitive))
        .catchError((Object _) => false);
    final current = _saved;
    current.then((ok) {
      if (!ok && !_disposed && identical(_saved, current)) {
        _lastError =
            'Не удалось сохранить настройки. Проверьте доступ к хранилищу.';
        notifyListeners();
      }
    });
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
