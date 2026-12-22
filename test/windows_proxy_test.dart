@TestOn('windows')
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/connection_backend.dart';
import 'package:hopper/services/win_registry.dart';
import 'package:hopper/services/windows_system_proxy.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const proxy = Proxy(
    id: 'one',
    host: '127.0.0.1',
    port: 1,
    type: ProxyType.http,
  );
  const options = BackendOptions(reconnect: false);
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
