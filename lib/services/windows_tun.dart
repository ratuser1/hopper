import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../models/proxy.dart';
import '../state/app_state.dart' show AppsMode;
import 'local_bridge.dart';
import 'tun_policy.dart';

/// Bindings live in hopper.exe. No shell commands or user-provided configuration
/// files are passed to an elevated process.
abstract final class _Native {
  static final _dll = DynamicLibrary.executable();
  static final isAdmin = _dll.lookupFunction<Int32 Function(), int Function()>(
    'HopperIsAdmin',
  );
  static final alive = _dll.lookupFunction<Int32 Function(), int Function()>(
    'HopperAlive',
  );
  static final stop = _dll.lookupFunction<Void Function(), void Function()>(
    'HopperStop',
  );
  static final _start = _dll
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('HopperStart');
  static final _uplink = _dll
      .lookupFunction<
        Int32 Function(Int32, Pointer<Uint8>),
        int Function(int, Pointer<Uint8>)
      >('HopperUplink');
  static final _process = _dll
      .lookupFunction<
        Int32 Function(Int32, Int32, Pointer<Uint8>, Pointer<Utf16>, Uint32),
        int Function(int, int, Pointer<Uint8>, Pointer<Utf16>, int)
      >('HopperProcess');

  static int start(String config, bool mapped) => using(
    (arena) => _start(config.toNativeUtf8(allocator: arena), mapped ? 1 : 0),
  );

  static InternetAddress? uplink(bool v6) => using((arena) {
    final bytes = arena<Uint8>(v6 ? 16 : 4);
    if (_uplink(v6 ? 1 : 0, bytes) == 0) return null;
    return InternetAddress.fromRawAddress(
      Uint8List.fromList(bytes.asTypedList(v6 ? 16 : 4)),
    );
  });

  static String? owner(bool udp, bool ipv6, Uint8List endpoints) =>
      using((arena) {
        final bytes = arena<Uint8>(endpoints.length);
        bytes.asTypedList(endpoints.length).setAll(0, endpoints);
        final path = arena<Uint16>(32768).cast<Utf16>();
        final length = _process(udp ? 1 : 0, ipv6 ? 1 : 0, bytes, path, 32768);
        if (length < 0) throw const SocketException('Петля маршрутизации');
        return length == 0 ? null : path.toDartString(length: length);
      });
}

class WindowsTun {
  WindowsTun(this.onLost);
  final void Function(String) onLost;
  LocalBridge? _internal;
  Timer? _watch;
  bool _started = false;

  static bool get isAdmin => _Native.isAdmin() != 0;

  static String configuration(
    int port,
    String secret,
    bool split,
  ) => jsonEncode({
    'tunnel': {
      'name': 'Hopper',
      'mtu': 1500,
      'ipv4': '198.18.0.1',
      'ipv6': 'fd89:686f:7070::1',
    },
    'socks5': {
      'address': '127.0.0.1',
      'port': port,
      'username': 'hopper',
      'password': secret,
      'udp': 'udp',
      'source-address': split,
    },
    // hev cannot put both a mapped domain and a source address in one header.
    // Per-process mode retains the system resolver.
    if (!split)
      'mapdns': {
        'address': '198.18.0.2',
        'port': 53,
        'network': '198.19.0.0',
        'netmask': '255.255.0.0',
        'cache-size': 10000,
      },
    'misc': {'log-level': 'error', 'max-session-count': 1024},
  });

  static Future<(TunPolicy, List<Proxy>)> prepare(
    List<Proxy> chain,
    AppsMode mode,
    Set<String> programs,
  ) async {
    final policy = TunPolicy(
      mode: mode,
      apps: programs,
      owner: _Native.owner,
      ipv4: _Native.uplink(false),
      ipv6: _Native.uplink(true),
    );
    final first = chain.first;
    final ips = await InternetAddress.lookup(first.host)
        .timeout(const Duration(seconds: 8));
    for (final ip in ips) {
      if (!ip.isLoopback &&
          (ip.type == InternetAddressType.IPv4 ? policy.ipv4 : policy.ipv6) ==
              null) {
        continue;
      }
      return (policy, [first.copyWith(host: ip.address), ...chain.skip(1)]);
    }
    throw const SocketException(
      'Нет маршрута к прокси через исходный сетевой интерфейс',
    );
  }

  static Future<int> _launch(String config, bool mapped) =>
      Isolate.run(() => _Native.start(config, mapped));

  Future<String?> start(List<Proxy> chain, TunPolicy policy) async {
    final random = Random.secure();
    final secret = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final listener = LocalBridge(secret: secret, policy: policy);
    _internal = listener;
    final port = await listener.start(chain);
    final result = await _launch(
      configuration(port, secret, policy.split),
      !policy.split,
    );
    if (result != 0) {
      return switch (result) {
        1 => 'Для TUN запустите Hopper от имени администратора.',
        2 => 'Адаптер Hopper уже используется.',
        3 => 'В папке Hopper нет библиотеки hev. Распакуйте архив целиком.',
        5 => 'Не удалось настроить DNS адаптера. Проверьте версию Windows.',
        6 => 'Не удалось создать временные маршруты TUN.',
        _ => 'Не удалось открыть Wintun. Проверьте драйвер и настройки IPv6.',
      };
    }
    _started = true;
    _watch = Timer.periodic(const Duration(seconds: 2), (timer) {
      if (_Native.alive() == 0) {
        timer.cancel();
        onLost('Виртуальный адаптер остановлен');
      }
    });
    return null;
  }

  static void _shutdown() => _Native.stop();

  Future<void> stop() async {
    _watch?.cancel();
    _watch = null;
    if (_started) {
      await Isolate.run(_shutdown);
      _started = false;
    }
    await _internal?.stop();
    _internal = null;
  }
}
