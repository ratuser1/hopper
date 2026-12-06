import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/proxy.dart';
import 'local_bridge.dart';
import 'windows_system_proxy.dart';

/// Как на этой платформе пускать трафик через прокси.
abstract class ConnectionBackend {
  static ConnectionBackend forPlatform(SharedPreferences prefs) =>
      Platform.isWindows ? _WindowsBackend(prefs) : _PreviewBackend();

  /// Трафик действительно идёт через прокси (а не только проверка).
  bool get routesTraffic;

  /// Раздельная маршрутизация по приложениям.
  bool get perAppRouting;

  /// При запуске: прибрать за прошлым сеансом, если он упал «подключённым».
  Future<void> recover();

  /// Подключиться (или переключиться на другой сервер). Текст ошибки или null.
  Future<String?> start(Proxy p);

  Future<void> stop();
}

/// Android до этапа 2: туннеля ещё нет, только проверка сервера.
class _PreviewBackend implements ConnectionBackend {
  @override
  bool get routesTraffic => false;
  @override
  bool get perAppRouting => true;
  @override
  Future<void> recover() async {}
  @override
  Future<String?> start(Proxy p) => LocalBridge.probe(p);
  @override
  Future<void> stop() async {}
}

/// Windows: локальный мост + системный прокси.
class _WindowsBackend implements ConnectionBackend {
  _WindowsBackend(this._prefs);

  final SharedPreferences _prefs;
  final _bridge = LocalBridge();

  /// Что было в системных настройках до нас. Лежит на диске, пока мы включены:
  /// если Hopper упадёт, при следующем запуске настройки вернутся.
  static const _backupKey = 'hopper.windows.proxyBackup';

  @override
  bool get routesTraffic => true;
  @override
  bool get perAppRouting => false;

  @override
  Future<void> recover() async {
    final raw = _prefs.getString(_backupKey);
    if (raw == null) return;
    try {
      WindowsSystemProxy.restore(jsonDecode(raw) as Map<String, Object?>);
    } finally {
      await _prefs.remove(_backupKey);
    }
  }

  @override
  Future<String?> start(Proxy p) async {
    final err = await LocalBridge.probe(p);
    if (err != null) return err;
    try {
      if (_bridge.running) {
        _bridge.switchTo(p);
        return null;
      }
      final port = await _bridge.start(p);
      if (_prefs.getString(_backupKey) == null) {
        await _prefs.setString(
          _backupKey,
          jsonEncode(WindowsSystemProxy.read()),
        );
      }
      WindowsSystemProxy.enable('127.0.0.1:$port');
      return null;
    } catch (e) {
      await stop();
      return 'Не удалось включить системный прокси: $e';
    }
  }

  @override
  Future<void> stop() async {
    await _bridge.stop();
    await recover();
  }
}
