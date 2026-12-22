import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/proxy.dart';
import '../state/app_state.dart' show ConnectMode, AppsMode, ConnectionStatus;
import 'local_bridge.dart';
import 'windows_system_proxy.dart';
import 'windows_tun.dart';

class BackendOptions {
  const BackendOptions({
    this.mode = ConnectMode.system,
    this.localPort = 0,
    this.lan = false,
    this.reconnect = true,
    this.appsMode = AppsMode.all,
    this.apps = const {},
  });

  final ConnectMode mode;
  final int localPort;
  final bool lan;
  final bool reconnect;
  final AppsMode appsMode;
  final Set<String> apps;
}

/// Как на этой платформе пускать трафик через прокси.
abstract class ConnectionBackend {
  static ConnectionBackend forPlatform(SharedPreferences prefs) =>
      Platform.isWindows
      ? WindowsBackend(prefs)
      : Platform.isAndroid
      ? _AndroidBackend()
      : _UnsupportedBackend();

  void Function(ConnectionStatus, String?)? onStatus;
  void cancelPending() {}
  Future<void> updatePreferences({
    required bool reconnect,
    required bool showSpeed,
  }) async {}
  Future<String?> prepare(BackendOptions options) async => null;
  Future<String?> probe(List<Proxy> chain) => LocalBridge.probe(chain);
  void dispose() {}

  /// Трафик действительно идёт через прокси (а не только проверка).
  bool get routesTraffic;

  /// Экран «Приложения» есть (на Windows работает в режиме TUN).
  bool get perAppRouting;

  /// При запуске: прибрать за прошлым сеансом, если он упал «подключённым».
  Future<void> recover();

  /// Подключиться (или переключиться на другой сервер). Текст ошибки или null.
  /// [chain] — [первый прыжок, …, сервер].
  Future<String?> start(List<Proxy> chain, BackendOptions options);

  Future<void> stop();
}

class _UnsupportedBackend extends ConnectionBackend {
  @override
  bool get routesTraffic => false;
  @override
  bool get perAppRouting => true;
  @override
  Future<void> recover() async {}
  @override
  Future<String?> start(List<Proxy> chain, BackendOptions options) =>
      Future.value('Эта платформа пока не поддерживается');
  @override
  Future<void> stop() async {}
}

class _AndroidBackend extends ConnectionBackend {
  static const _channel = MethodChannel('hopper/vpn');
  bool _starting = false;

  @override
  bool get routesTraffic => true;
  @override
  bool get perAppRouting => true;

  @override
  Future<void> recover() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'status') return;
      final args = call.arguments as Map;
      final status = ConnectionStatus.values.byName(args['status'] as String);
      onStatus?.call(status, args['error'] as String?);
    });
    final status = await _channel.invokeMethod<String>('status');
    onStatus?.call(ConnectionStatus.values.byName(status ?? 'off'), null);
  }

  @override
  Future<String?> start(List<Proxy> chain, BackendOptions options) async {
    _starting = true;
    try {
      await _channel.invokeMethod<void>('start');
      return null;
    } on PlatformException catch (e) {
      return e.message ?? 'Не удалось запустить VPN';
    } finally {
      _starting = false;
    }
  }

  @override
  void cancelPending() {
    if (_starting) stop().ignore();
  }

  @override
  Future<void> updatePreferences({
    required bool reconnect,
    required bool showSpeed,
  }) => _channel.invokeMethod<void>('preferences', {
    'reconnect': reconnect,
    'speed': showSpeed,
  });

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  @override
  void dispose() => _channel.setMethodCallHandler(null);
}

/// Windows: a mixed listener is available in both modes. Only system proxy
/// mode changes WinINET. A second, private listener receives packets from hev.
class WindowsBackend extends ConnectionBackend {
  WindowsBackend(this._prefs, {this.system = const WindowsSystemProxy()});

  final WindowsSystemProxy system;

  final SharedPreferences _prefs;
  LocalBridge? _bridge;
  WindowsTun? _tun;
  BackendOptions? _options;
  Timer? _checkNetwork;
  List<Proxy>? _activeChain;
  static const _backupKey = 'hopper.windows.proxyBackup';

  @override
  bool get routesTraffic => true;
  @override
  bool get perAppRouting => true;

  @override
  Future<void> recover() async {
    final raw = _prefs.getString(_backupKey);
    if (raw == null) return;
    final saved = jsonDecode(raw) as Map<String, Object?>;
    final installed = saved['installed'];
    final current = system.read();
    // A proxy chosen by the user or another program takes precedence.
    if (installed == null || current['server'] == installed) {
      system.restore({
        ...saved,
        if (installed != null && current['enable'] == 0) 'enable': 0,
      });
    }
    await _prefs.remove(_backupKey);
  }

  @override
  Future<String?> prepare(BackendOptions options) async {
    if (_tun != null) await stop();
    if (options.mode == ConnectMode.tun && !WindowsTun.isAdmin) {
      return 'Для TUN запустите Hopper от имени администратора.';
    }
    return null;
  }

  @override
  Future<String?> start(List<Proxy> chain, BackendOptions options) async {
    _checkNetwork?.cancel();
    if (options.mode == ConnectMode.system &&
        _bridge?.running == true &&
        _options?.mode == options.mode &&
        _options?.localPort == options.localPort &&
        _options?.lan == options.lan) {
      _bridge!.switchTo(chain);
      _watch(chain, options.reconnect);
      return null;
    }
    await stop();
    _options = options;
    try {
      if (options.mode == ConnectMode.tun) {
        final (policy, resolved) = await WindowsTun.prepare(
          chain,
          options.appsMode,
          options.apps,
        );
        final tunnel = WindowsTun(
          (message) => onStatus?.call(ConnectionStatus.off, message),
        );
        _tun = tunnel;
        _bridge = LocalBridge(policy: policy);
        await _listen(resolved, options);
        final error = await tunnel.start(resolved, policy);
        if (error == null) _watch(resolved, options.reconnect);
        return error;
      }
      _bridge = LocalBridge();
      final port = await _listen(chain, options);
      final endpoint = '127.0.0.1:$port';
      final saved = system.read();
      final backedUp = await _prefs.setString(
        _backupKey,
        jsonEncode({...saved, 'installed': endpoint}),
      );
      if (!backedUp) return 'Не удалось сохранить текущие настройки Windows';
      system.enable(endpoint);
      _watch(chain, options.reconnect);
      return null;
    } on SocketException catch (e) {
      return e.message;
    } on TimeoutException {
      return 'Не удалось определить адрес сервера';
    } catch (e) {
      return 'Не удалось запустить прокси: $e';
    }
  }

  Future<int> _listen(List<Proxy> chain, BackendOptions options) async {
    try {
      return await _bridge!.start(
        chain,
        port: options.localPort,
        lan: options.lan,
      );
    } on SocketException {
      throw SocketException(
        'Не удалось открыть порт ${options.localPort}. Выберите другой локальный порт.',
      );
    }
  }

  @override
  Future<void> updatePreferences({
    required bool reconnect,
    required bool showSpeed,
  }) async {
    final chain = _activeChain;
    if (chain != null) _watch(chain, reconnect);
  }

  void _watch(List<Proxy> chain, bool reconnect) {
    _activeChain = chain;
    _checkNetwork?.cancel();
    _checkNetwork = null;
    if (!reconnect) return;
    var missed = 0;
    final listener = _bridge!;
    _checkNetwork = Timer.periodic(const Duration(seconds: 30), (timer) async {
      final error = await LocalBridge.probe(
        chain,
        policy: listener.policy,
      ).timeout(const Duration(seconds: 15), onTimeout: () => 'Нет ответа');
      if (!timer.isActive || listener != _bridge) return;
      if (error == null) {
        missed = 0;
        return;
      }
      if (++missed < 2) return;
      timer.cancel();
      onStatus?.call(
        ConnectionStatus.off,
        'Связь потеряна. Повторяем подключение…',
      );
    });
  }

  @override
  Future<void> stop() async {
    _activeChain = null;
    _checkNetwork?.cancel();
    _checkNetwork = null;
    await _tun?.stop();
    _tun = null;
    try {
      await recover();
    } finally {
      await _bridge?.stop();
      _bridge = null;
      _options = null;
    }
  }
}
