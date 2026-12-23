@TestOn('windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/connection_backend.dart';
import 'package:hopper/services/win_registry.dart';
import 'package:hopper/services/windows_system_proxy.dart';
import 'package:hopper/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _expectBytes(StreamIterator<int> input, List<int> expected) async {
  for (final byte in expected) {
    expect(await input.moveNext().timeout(const Duration(seconds: 3)), isTrue);
    expect(input.current, byte);
  }
}

void main() {
  const proxy = Proxy(
    id: 'one',
    host: '127.0.0.1',
    port: 1,
    type: ProxyType.http,
  );
  const options = BackendOptions(reconnect: false);
  const local = BackendOptions(mode: ConnectMode.local, reconnect: false);
  const saved = <String, Object?>{
    'enable': 1,
    'server': 'previous.test:1234',
    'override': 'локальная.сеть;*.test',
  };
  late WindowsSystemProxy system;
  late WindowsBackend backend;
  late SharedPreferences prefs;
  late String path;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    final uniqueId = DateTime.now().microsecondsSinceEpoch;
    system = WindowsSystemProxy.forTests(uniqueId);
    path = 'Software\\HopperTest-$uniqueId';
    backend = WindowsBackend(prefs, system: system);
    expect(WinRegistry.open(WinRegistry.hkcu, path, (_) => true), isNull);
    system.restore(saved);
    expect(system.read(), saved);
  });

  tearDown(() async {
    await backend.stop();
    final delete = DynamicLibrary.open('advapi32.dll')
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<Utf16>),
          int Function(int, Pointer<Utf16>)
        >('RegDeleteKeyW');
    expect(
      using(
        (arena) =>
            delete(WinRegistry.hkcu, path.toNativeUtf16(allocator: arena)),
      ),
      0,
    );
  });

  test(
    'mixed proxy works and restores existing registry values on stop',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response
          ..write('through Hopper')
          ..close();
      });
      expect(
        await backend.start([proxy.copyWith(port: server.port)], options),
        isNull,
      );
      final active = system.read();
      final endpoint = active['server'] as String;
      expect(active['enable'], 1);
      expect(endpoint, startsWith('127.0.0.1:'));
      expect(active['override'], contains('172.31.*'));
      final browser = HttpClient()..findProxy = (_) => 'PROXY $endpoint';
      addTearDown(() => browser.close(force: true));
      await backend.updatePreferences(reconnect: true, showSpeed: false);
      await backend.updatePreferences(reconnect: false, showSpeed: false);
      expect(system.read(), active);
      final request = await browser.getUrl(Uri.parse('http://hopper.test/'));
      expect(
        await (await request.close()).transform(utf8.decoder).join(),
        'through Hopper',
      );
      await backend.stop();
      expect(system.read(), saved);
      expect(prefs.getKeys(), isEmpty);
      await expectLater(
        Socket.connect('127.0.0.1', int.parse(endpoint.split(':').last)),
        throwsA(isA<SocketException>()),
      );
    },
  );

  test('local mode serves HTTP without taking over Windows settings', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..write('manual ${request.uri.path}')
        ..close();
    });
    final upstream = proxy.copyWith(port: server.port);
    expect(await backend.prepare(local), isNull);
    expect(await backend.start([upstream], local), isNull);
    final port = backend.listeningPort!;
    expect(port, greaterThan(0));
    expect(system.read(), saved);
    expect(prefs.getKeys(), isEmpty);
    final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse('http://hopper.test/proxy'));
    expect(
      await (await request.close()).transform(utf8.decoder).join(),
      'manual /proxy',
    );
    system.enable('changed.by.user:1080');
    final changed = system.read();
    await backend.updatePreferences(reconnect: true, showSpeed: true);
    expect(await backend.start([upstream], local), isNull);
    expect(backend.listeningPort, port);
    expect(system.read(), changed);
    await backend.stop();
    expect(backend.listeningPort, isNull);
    expect(system.read(), changed);
    expect(prefs.getKeys(), isEmpty);
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
  });

  test(
    'SOCKS5 session survives system to local and back on the same port',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final upstream = proxy.copyWith(port: server.port);
      final accepted = server.first;
      expect(await backend.start([upstream], options), isNull);
      final port = backend.listeningPort!;
      final client = await Socket.connect('127.0.0.1', port);
      addTearDown(client.destroy);
      final received = StreamIterator(client.expand((bytes) => bytes));
      client.add([5, 1, 0]);
      await _expectBytes(received, [5, 0]);
      client.add([5, 1, 0, 1, 192, 0, 2, 1, 1, 187]);
      final remote = await accepted.timeout(const Duration(seconds: 3));
      addTearDown(remote.destroy);
      final sent = StreamIterator(remote.expand((bytes) => bytes));
      await _expectBytes(
        sent,
        ascii.encode(
          'CONNECT 192.0.2.1:443 HTTP/1.1\r\nHost: 192.0.2.1:443\r\n\r\n',
        ),
      );
      remote.write('HTTP/1.1 200 OK\r\n\r\n');
      await _expectBytes(received, [5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
      expect(await backend.prepare(local), isNull);
      expect(system.read(), saved);
      expect(prefs.getKeys(), isEmpty);
      expect(await backend.start([upstream], local), isNull);
      expect(backend.listeningPort, port);
      client.add([1, 2, 3]);
      await _expectBytes(sent, [1, 2, 3]);
      expect(system.read(), saved);
      expect(await backend.start([upstream], options), isNull);
      expect(system.read()['server'], '127.0.0.1:$port');
      remote.add([4, 5, 6]);
      await _expectBytes(received, [4, 5, 6]);
      await backend.stop();
      expect(system.read(), saved);
      expect(prefs.getKeys(), isEmpty);
    },
  );

  test('local mode ignores saved TUN rules and persists the port', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response.close());
    final reserved = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = reserved.port;
    await reserved.close();
    await prefs.setString(
      'hopper.state.v1',
      jsonEncode({
        'proxies': [proxy.copyWith(port: server.port).toJson()],
        'connectMode': 'system',
        'appsMode': 'only',
        'pickedApps': [],
      }),
    );
    final app = await AppState.load(backend: backend);
    addTearDown(app.dispose);
    app.connectMode = ConnectMode.local;
    app.localPort = port;
    await app.connect();
    expect(app.status, ConnectionStatus.on);
    expect(backend.listeningPort, port);
    expect(app.localEndpoint, '127.0.0.1:$port');
    expect(system.read(), saved);
    expect(prefs.containsKey('hopper.windows.proxyBackup'), isFalse);
    await app.disconnect();
    final reloaded = await AppState.load(backend: backend);
    addTearDown(reloaded.dispose);
    expect(reloaded.connectMode, ConnectMode.local);
    expect(reloaded.localPort, port);
    expect(reloaded.lanAccess, isFalse);
    expect(reloaded.appsMode, AppsMode.only);
    expect(reloaded.pickedApps, isEmpty);
    expect(system.read(), saved);
  });

  test('switching to local respects a proxy chosen outside Hopper', () async {
    expect(await backend.start([proxy], options), isNull);
    system.enable('other.test:8765');
    final other = system.read();
    expect(await backend.start([proxy], local), isNull);
    expect(system.read(), other);
    expect(prefs.getKeys(), isEmpty);
    await backend.stop();
    expect(system.read(), other);
  });

  test('an occupied local port leaves Windows settings intact', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final error = await backend.start([
      proxy,
    ], BackendOptions(mode: ConnectMode.local, localPort: server.port));
    expect(error, contains(server.port.toString()));
    expect(backend.listeningPort, isNull);
    expect(system.read(), saved);
    expect(prefs.getKeys(), isEmpty);
  });

  test('recover an interrupted session with previously unset values', () async {
    system.restore(const {});
    final original = system.read();
    expect(original.values, everyElement(isNull));
    expect(await backend.start([proxy], options), isNull);
    await WindowsBackend(prefs, system: system).recover();
    expect(system.read(), original);
    expect(prefs.getKeys(), isEmpty);
  });

  test('keep settings changed by another program during connection', () async {
    expect(await backend.start([proxy], options), isNull);
    system.enable('other.test:8765');
    await backend.stop();
    expect(system.read()['server'], 'other.test:8765');
    expect(prefs.getKeys(), isEmpty);
  });

  test('a port collision leaves existing options intact', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final error = await backend.start([
      proxy,
    ], BackendOptions(localPort: server.port));
    expect(error, contains(server.port.toString()));
    expect(system.read(), saved);
    expect(prefs.getKeys(), isEmpty);
  });
}
