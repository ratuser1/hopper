import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/connection_backend.dart';
import 'package:hopper/services/linux_system_proxy.dart';
import 'package:hopper/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('IceWM uses local mode and never activates Windows TUN', () async {
    final backend = LinuxBackend(
      prefs,
      system: LinuxSystemProxy(prefs, desktop: 'IceWM'),
    );
    await prefs.setString(
      'hopper.state.v1',
      jsonEncode({'connectMode': 'tun'}),
    );
    final state = await AppState.load(backend: backend);
    addTearDown(state.dispose);
    expect(state.desktopModes, [ConnectMode.local]);
    state.connectMode = ConnectMode.tun;
    expect(state.connectMode, ConnectMode.local);
    expect(state.perAppRouting, isFalse);
    expect(
      await backend.prepare(const BackendOptions(mode: ConnectMode.tun)),
      isNotNull,
    );
  });

  test(
    'Linux local listener forwards HTTP, rejects a busy port and closes',
    () async {
      final backend = LinuxBackend(
        prefs,
        system: LinuxSystemProxy(prefs, desktop: 'IceWM'),
      );
      addTearDown(backend.stop);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response
          ..write('Hopper Linux')
          ..close();
      });
      final p = Proxy(
        id: 'a',
        host: '127.0.0.1',
        port: server.port,
        type: ProxyType.http,
      );
      const local = BackendOptions(mode: ConnectMode.local, reconnect: false);
      expect(await backend.start([p], local), isNull);
      final port = backend.listeningPort!;
      final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(Uri.parse('http://hopper.test/'));
      expect(
        await (await request.close()).transform(utf8.decoder).join(),
        'Hopper Linux',
      );
      await backend.stop();
      expect(backend.listeningPort, isNull);
      expect(
        await backend.start([
          p,
        ], BackendOptions(mode: ConnectMode.local, localPort: server.port)),
        isNotNull,
      );
      expect(prefs.getKeys(), isEmpty);
    },
  );

  group('GNOME settings with an isolated keyfile', () {
    late Map<String, String> env;
    late LinuxSystemProxy proxy;
    Future<String> settings(String command, String key, [String? value]) async {
      final result = await Process.run('gsettings', [
        command,
        'org.gnome.system.proxy${key.contains('.') ? '.${key.split('.').first}' : ''}',
        key.split('.').last,
        ?value,
      ], environment: env);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      return (result.stdout as String).trim();
    }

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('hopper-gnome-');
      addTearDown(() => dir.delete(recursive: true));
      env = {'XDG_CONFIG_HOME': dir.path, 'GSETTINGS_BACKEND': 'keyfile'};
      proxy = LinuxSystemProxy(
        prefs,
        desktop: 'ubuntu:GNOME',
        environment: env,
      );
      await settings('set', 'http.host', "'before.test'");
      await settings('set', 'http.use-authentication', 'true');
      await settings('set', 'mode', "'auto'");
    });
    test(
      'restores previous settings after crash and partially applied changes',
      () async {
        expect(await proxy.enable(38473), isNull);
        expect(await settings('get', 'mode'), "'manual'");
        expect(await settings('get', 'http.use-authentication'), 'false');
        for (final type in ['http', 'https', 'socks']) {
          expect(await settings('get', '$type.port'), '38473');
          expect(await settings('get', '$type.host'), "'127.0.0.1'");
        }
        await settings('set', 'http.port', '8080');
        await LinuxSystemProxy(
          prefs,
          desktop: 'GNOME',
          environment: env,
        ).restore();
        expect(await settings('get', 'http.host'), "'before.test'");
        expect(await settings('get', 'http.use-authentication'), 'true');
        expect(await settings('get', 'mode'), "'auto'");
        expect(prefs.getKeys(), isEmpty);
      },
    );
    test('does not overwrite a new proxy chosen outside Hopper', () async {
      expect(await proxy.enable(38473), isNull);
      await settings('set', 'http.host', "'other.test'");
      await settings('set', 'http.port', '8989');
      await proxy.restore();
      expect(await settings('get', 'http.host'), "'other.test'");
      expect(await settings('get', 'http.port'), '8989');
      expect(await settings('get', 'mode'), "'manual'");
      expect(await settings('get', 'https.host'), "''");
      expect(prefs.getKeys(), isEmpty);
    });
  }, skip: !Platform.isLinux);
}
