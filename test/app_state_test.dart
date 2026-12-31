import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/connection_backend.dart';
import 'package:hopper/services/profile_store.dart';
import 'package:hopper/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeBackend extends ConnectionBackend {
  final calls = <String>[];
  final preferences = <(bool, bool)>[];
  final probed = Completer<void>();
  final started = Completer<void>();
  Completer<String?>? slowProbe, slowStart;
  BackendOptions? options;
  String? error;

  @override
  bool get routesTraffic => true;
  @override
  bool get perAppRouting => true;
  @override
  Future<void> recover() async {}
  @override
  Future<String?> probe(List<Proxy> chain) async {
    if (!probed.isCompleted) probed.complete();
    final pending = slowProbe;
    slowProbe = null;
    if (pending != null) return pending.future;
    return error;
  }

  @override
  Future<String?> start(List<Proxy> chain, BackendOptions options) async {
    this.options = options;
    calls.add(chain.map((e) => e.id).join('>'));
    if (!started.isCompleted) started.complete();
    return slowStart?.future;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
  }

  @override
  Future<void> updatePreferences({
    required bool reconnect,
    required bool showSpeed,
  }) async {
    preferences.add((reconnect, showSpeed));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const a = Proxy(
    id: 'a',
    host: '127.0.0.1',
    port: 1080,
    type: ProxyType.socks5,
  );
  const b = Proxy(
    id: 'b',
    host: '127.0.0.1',
    port: 8080,
    type: ProxyType.http,
    viaId: 'a',
  );
  late AppState state;
  late FakeBackend backend;
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'hopper.state.v1': jsonEncode({
        'proxies': [a.toJson(), b.toJson()],
        'selected': 'a',
        'connectMode': 'tun',
      }),
    });
    backend = FakeBackend();
    state = await AppState.load(backend: backend);
  });
  tearDown(() => state.dispose());

  test(
    'app-only selection switches to TUN and restarts once with no older rules',
    () async {
      state.connectMode = ConnectMode.system;
      state.setProgramRule(AppsMode.only, {});
      expect(state.connectMode, ConnectMode.system);
      state.setProgramRule(AppsMode.only, {'other.exe'});
      state.connectMode = ConnectMode.local;
      await state.connect();
      expect(backend.options?.mode, ConnectMode.local);
      final applied = Completer<String?>();
      backend.slowStart = applied;
      state.setProgramRule(AppsMode.only, {'Chat.EXE'});
      await state.flush();
      await Future<void>.delayed(Duration.zero);
      expect(backend.options?.mode, ConnectMode.tun);
      expect(backend.options?.appsMode, AppsMode.only);
      expect(backend.options?.apps, {'chat.exe'});
      expect(backend.calls, ['a', 'a']);
      applied.complete(null);
      final reloaded = await AppState.load(backend: FakeBackend());
      addTearDown(reloaded.dispose);
      expect(reloaded.connectMode, ConnectMode.tun);
      expect(reloaded.pickedApps, {'chat.exe'});
    },
  );

  test('bulk import keeps every proxy independently selectable', () async {
    final links = <String>[];
    for (var i = 0; i < 12; i++) {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      listener.listen((s) => s.destroy());
      addTearDown(listener.close);
      links.add('http://127.0.0.1:${listener.port}#Test$i');
    }
    final batch = Proxy.parseAll(links.join('\n'));
    state.select(b.id);
    final updates = <int>[];
    state.addListener(() => updates.add(state.proxies.length));
    expect(
      state.importAll(batch.map((p) => p.copyWith(id: b.id)).toList()),
      12,
    );
    expect(state.importAll(batch), 0);
    expect(updates, [14]);
    expect(state.selected?.id, b.id);
    expect(state.selected?.viaId, a.id);
    expect(state.proxies.map((p) => p.id).toSet(), hasLength(14));
    for (final p in state.proxies) {
      state.select(p.id);
      expect(state.selected, same(p));
    }
    expect(await state.flush(), isTrue);
  });

  test(
    'repair duplicate IDs before ping, edit, selection and removal',
    () async {
      final live = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      live.listen((s) => s.destroy());
      addTearDown(live.close);
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = closed.port;
      await closed.close();
      final rows = [
        a.copyWith(port: closedPort, name: 'first'),
        a.copyWith(port: live.port, name: 'second'),
        b,
      ];
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        ProfileStore.key,
        jsonEncode({
          'proxies': rows.map((p) => p.toJson()).toList(),
          'selected': 'a',
        }),
      );
      final fixed = await AppState.load(backend: backend);
      addTearDown(fixed.dispose);
      final second = fixed.proxies[1];
      expect(second.id, isNot('a'));
      expect(fixed.selected?.name, 'first');
      expect(fixed.chainFor(fixed.byId('b')!).first.name, 'first');
      expect(await fixed.flush(), isTrue);
      final reloaded = await AppState.load(backend: FakeBackend());
      addTearDown(reloaded.dispose);
      expect(reloaded.proxies[1].id, second.id);
      expect(reloaded.proxies[1].name, 'second');
      await Future.wait([
        fixed.checkOne(fixed.proxies.first),
        fixed.checkOne(second),
      ]);
      expect(fixed.pingOf('a'), isA<PingFailed>());
      expect(fixed.pingOf(second.id), isA<PingOk>());
      fixed.select(second.id);
      await fixed.connect();
      expect(backend.calls, [second.id]);
      await fixed.disconnect();
      fixed.upsert(second.copyWith(name: 'edited'));
      expect(fixed.proxies.first.name, 'first');
      fixed.remove(second.id);
      expect(fixed.proxies.map((p) => p.id), ['a', 'b']);
      expect(fixed.byId('b')?.viaId, 'a');
      await fixed.flush();
    },
  );

  test(
    'preferences keep the active session and coalesce rapid edits',
    () async {
      await state.connect();
      state.reconnect = false;
      state.speedInNotification = false;
      await state.flush();
      await Future<void>.delayed(Duration.zero);
      expect(backend.preferences, [(false, false)]);
      state.reconnect = true;
      await state.flush();
      await Future<void>.delayed(Duration.zero);
      expect(backend.preferences.last, (true, false));
      expect(backend.calls, ['a']);
      expect(state.status, ConnectionStatus.on);
    },
  );

  test(
    'pending preference change cannot reopen a disconnected tunnel',
    () async {
      await state.connect();
      state.speedInNotification = false;
      await state.disconnect();
      await state.flush();
      expect(backend.preferences, isEmpty);
      expect(backend.calls, ['a', 'stop']);
    },
  );

  test(
    'a setting changed while starting is applied to the new session',
    () async {
      final slow = backend.slowStart = Completer();
      final pending = state.connect();
      await backend.started.future;
      state.reconnect = false;
      await state.flush();
      expect(backend.preferences, isEmpty);
      slow.complete(null);
      await pending;
      await Future<void>.delayed(Duration.zero);
      expect(backend.calls, ['a']);
      expect(backend.preferences, [(false, true)]);
    },
  );

  test('cancel while probing does not wait for a slow handshake', () async {
    final slow = backend.slowProbe = Completer();
    final first = state.connect();
    await backend.probed.future;
    await state.disconnect().timeout(const Duration(seconds: 1));
    slow.complete(null);
    await first;
    expect(state.status, ConnectionStatus.off);
    expect(backend.calls, ['stop']);
  });

  test('cancel during native startup always tears the tunnel down', () async {
    final slow = backend.slowStart = Completer();
    final start = state.connect();
    await backend.started.future;
    final stop = state.disconnect();
    slow.complete(null);
    await Future.wait([start, stop]);
    expect(state.status, ConnectionStatus.off);
    expect(backend.calls, ['a', 'stop']);
  });

  test('a late probe does not override the selected chain', () async {
    final slow = backend.slowProbe = Completer();
    final start = state.connect();
    await backend.probed.future;
    state.select('b');
    await backend.started.future;
    slow.complete('late failure');
    await start;
    await Future<void>.delayed(Duration.zero);
    expect(state.status, ConnectionStatus.on);
    expect(state.lastError, isNull);
    expect(backend.calls, ['a>b']);
    state.remove('a');
    await Future<void>.delayed(Duration.zero);
    expect(state.status, ConnectionStatus.off);
    expect(backend.calls.last, 'stop');
    expect(state.selected?.viaId, isNull);
  });

  test('only mode never starts for an empty set', () async {
    state.appsMode = AppsMode.only;
    await state.connect();
    expect(state.status, ConnectionStatus.off);
    expect(backend.started.isCompleted, isFalse);
    state.toggleApp('test.exe');
    await state.connect();
    expect(backend.options?.apps, {'test.exe'});
    final saved = await AppState.load(backend: FakeBackend());
    expect(saved.appsMode, AppsMode.only);
    expect(saved.pickedApps, {'test.exe'});
    saved.dispose();
  });

  test('refuse cyclic and dangling routes', () {
    expect(state.canRouteVia(a, 'b'), isFalse);
    expect(state.canRouteVia(b, 'a'), isTrue);
    expect(state.canRouteVia(a, 'missing'), isFalse);
    expect(
      () => state.upsert(a.copyWith(viaId: () => 'b')),
      throwsArgumentError,
    );
  });

  test(
    'migrate old credentials and serialize edits with Windows DPAPI',
    () async {
      final original = a.copyWith(
        username: 'Пользователь',
        password: 'password-123',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        ProfileStore.key,
        jsonEncode({
          'proxies': [original.toJson()],
        }),
      );
      final migrated = await AppState.load(backend: FakeBackend());
      addTearDown(migrated.dispose);
      expect(migrated.selected?.password, original.password);
      expect(
        prefs.getString(ProfileStore.key),
        startsWith(ProfileStore.prefix),
      );
      expect(
        prefs.getString(ProfileStore.key),
        isNot(contains('password-123')),
      );
      migrated.localPort = 7011;
      migrated.localPort = 7012;
      expect(await migrated.flush(), isTrue);
      final restored = await AppState.load(backend: FakeBackend());
      addTearDown(restored.dispose);
      expect(restored.selected?.toJson(), original.toJson());
      expect(restored.localPort, 7012);
    },
    skip: !Platform.isWindows,
  );

  test('an unreadable profile is preserved on a settings change', () async {
    const bad = '${ProfileStore.prefix}missing-contents';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(ProfileStore.key, bad);
    final locked = await AppState.load(backend: FakeBackend());
    addTearDown(locked.dispose);
    expect(locked.lastError, isNotNull);
    locked.localPort = 7013;
    expect(await locked.flush(), isFalse);
    expect(prefs.getString(ProfileStore.key), bad);
  });

  test('release the listener even if reconnect is disabled', () async {
    state.reconnect = false;
    await state.connect();
    backend.onStatus!(ConnectionStatus.off, 'Нет адаптера');
    await Future<void>.delayed(Duration.zero);
    expect(backend.calls, ['a', 'stop']);
    expect(state.status, ConnectionStatus.off);
    expect(state.lastError, 'Нет адаптера');
  }, skip: !Platform.isWindows);

  test('external disconnect and error are reflected in the UI', () async {
    await state.connect();
    backend.onStatus!(ConnectionStatus.off, 'Отозвано разрешение');
    expect(state.status, ConnectionStatus.off);
    expect(state.lastError, 'Отозвано разрешение');
    await state.disconnect();
    expect(state.lastError, isNull);
  });
}
