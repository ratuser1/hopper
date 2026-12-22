import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/local_bridge.dart';
import 'package:hopper/services/tun_policy.dart';
import 'package:hopper/services/windows_tun.dart';
import 'package:hopper/state/app_state.dart';

final _loop = InternetAddress.loopbackIPv4;
const _timeout = Duration(seconds: 4);

class _Peer {
  _Peer(this.socket)
    : _bytes = StreamIterator(socket.expand<int>((chunk) => chunk)) {
    addTearDown(socket.destroy);
  }
  final Socket socket;
  final StreamIterator<int> _bytes;

  Future<List<int>> read(int length) async {
    final result = <int>[];
    while (result.length < length) {
      if (!await _bytes.moveNext().timeout(_timeout)) break;
      result.add(_bytes.current);
    }
    return result;
  }
}

Future<_Peer> _connect(int port, {String key = 'secret'}) async {
  final peer = _Peer(await Socket.connect(_loop, port));
  peer.socket.add([5, 1, 2]);
  expect(await peer.read(2), [5, 2]);
  peer.socket.add([
    1,
    6,
    ...ascii.encode('hopper'),
    key.length,
    ...ascii.encode(key),
  ]);
  return peer;
}

Future<RawDatagramSocket> _udp([InternetAddress? address]) async {
  final socket = await RawDatagramSocket.bind(address ?? _loop, 0);
  socket.writeEventsEnabled = false;
  addTearDown(socket.close);
  return socket;
}

Future<Datagram> _receive(RawDatagramSocket socket) async {
  final data = Completer<Datagram>();
  socket.listen((event) {
    if (event != RawSocketEvent.read || data.isCompleted) return;
    final packet = socket.receive();
    if (packet != null) data.complete(packet);
  });
  return data.future.timeout(_timeout);
}

void main() {
  const base = Proxy(
    id: 'one',
    type: ProxyType.socks5,
    host: '127.0.0.1',
    port: 1,
  );
  const source = [127, 0, 0, 1, 0x12, 0x34];
  final payload = ascii.encode('hopper echo');
  final calls = <(bool, bool, List<int>)>[];
  setUp(calls.clear);

  Future<LocalBridge> bridge(Proxy server, {bool selected = false}) async {
    final policy = TunPolicy(
      mode: AppsMode.only,
      apps: const {'hopper-test.exe'},
      owner: (udp, v6, endpoints) {
        calls.add((udp, v6, endpoints.toList()));
        return selected ? r'C:\Test\Hopper-Test.EXE' : r'C:\Other.exe';
      },
    );
    final local = LocalBridge(secret: 'secret', policy: policy);
    addTearDown(local.stop);
    await local.start([server]);
    return local;
  }

  Future<(_Peer, int)> associate(int port) async {
    final peer = await _connect(port);
    expect(await peer.read(2), [1, 0]);
    peer.socket.add([5, 3, 0, 1, 0, 0, 0, 0, 0, 0]);
    final reply = await peer.read(10);
    expect(reply.take(8), [5, 0, 0, 1, 127, 0, 0, 1]);
    return (peer, reply[8] << 8 | reply[9]);
  }

  test(
    'private listener refuses unauthenticated and wrong-password peers',
    () async {
      final local = await bridge(base);
      final peer = _Peer(await Socket.connect(_loop, local.port));
      peer.socket.add([5, 1, 0]);
      expect(await peer.read(2), [5, 255]);
      final second = await _connect(local.port, key: 'bad');
      expect(await second.read(2), [1, 1]);
      expect(calls, isEmpty);
    },
  );

  test('split listener refuses TCP requests with no source address', () async {
    final local = await bridge(base);
    final peer = await _connect(local.port);
    expect(await peer.read(2), [1, 0]);
    peer.socket.add([5, 1, 0, 1, 127, 0, 0, 1, 0, 80]);
    expect((await peer.read(10))[1], isNonZero);
    expect(calls, isEmpty);
  });

  test(
    'unselected TCP program uses a direct socket and keeps early data',
    () async {
      final target = await ServerSocket.bind(_loop, 0);
      addTearDown(target.close);
      target.listen((peer) => peer.listen(peer.add, onDone: peer.destroy));
      final local = await bridge(base);
      final peer = await _connect(local.port);
      expect(await peer.read(2), [1, 0]);
      final dest = [127, 0, 0, 1, target.port >> 8, target.port & 255];
      peer.socket.add([5, 1, 0, 0x11, ...source, ...dest, ...payload]);
      expect((await peer.read(10)).take(2), [5, 0]);
      expect(await peer.read(payload.length), payload);
      expect(calls.single.$1, isFalse);
      expect(calls.single.$2, isFalse);
      expect(calls.single.$3, [...source, ...dest]);
      expect(local.bytesDown, payload.length);
      await local.stop();
      expect(await peer.read(1), isEmpty);
    },
  );

  test('large early payload survives slow TCP and orderly close', () async {
    final target = await ServerSocket.bind(_loop, 0);
    addTearDown(target.close);
    target.listen((peer) async {
      await Future<void>.delayed(const Duration(milliseconds: 90));
      await for (final chunk in peer) {
        peer.add(chunk);
        await peer.flush();
      }
      await peer.close();
    });
    final local = await bridge(base);
    final socket = await Socket.connect(_loop, local.port);
    addTearDown(socket.destroy);
    final response = socket.fold(
      BytesBuilder(copy: false),
      (b, d) => b..add(d),
    );
    final large = Uint8List(3 * 1024 * 1024);
    for (var i = 0; i < large.length; i++) {
      large[i] = i & 255;
    }
    socket.add([
      5,
      1,
      2,
      1,
      6,
      ...ascii.encode('hopper'),
      6,
      ...ascii.encode('secret'),
      5,
      1,
      0,
      0x11,
      ...source,
      127,
      0,
      0,
      1,
      target.port >> 8,
      target.port & 255,
    ]);
    socket.add(large);
    await socket.close();
    final bytes = (await response.timeout(const Duration(seconds: 12)))
        .takeBytes();
    expect(bytes.length, large.length + 14);
    expect(bytes.take(6), [5, 2, 1, 0, 5, 0]);
    for (var i = 0; i < large.length; i++) {
      if (bytes[i + 14] != large[i]) fail('Unexpected byte at offset $i');
    }
    expect(local.bytesUp, large.length);
    expect(local.bytesDown, large.length);
  });

  for (final v6 in [false, true]) {
    test(
      'unselected UDP program gets a direct IPv${v6 ? 6 : 4} reply',
      () async {
        final address = v6 ? InternetAddress.loopbackIPv6 : _loop;
        final target = await _udp(address), client = await _udp();
        final local = await bridge(base);
        final (_, port) = await associate(local.port);
        final src = [...address.rawAddress, 0x12, 0x34];
        final dest = [
          ...address.rawAddress,
          target.port >> 8,
          target.port & 255,
        ];
        final incoming = _receive(target);
        client.send(
          [0, 0, 0, v6 ? 0x44 : 0x11, ...src, ...dest, ...payload],
          _loop,
          port,
        );
        final packet = await incoming;
        expect(packet.data, payload);
        expect(calls.single.$1, isTrue);
        expect(calls.single.$2, v6);
        expect(calls.single.$3, [...src, ...dest]);
        final reply = _receive(client);
        target.send(packet.data, packet.address, packet.port);
        expect((await reply).data, [0, 0, 0, v6 ? 4 : 1, ...dest, ...payload]);
      },
    );
  }

  test(
    'selected UDP program goes through SOCKS5 with a standard address',
    () async {
      final server = await ServerSocket.bind(_loop, 0);
      addTearDown(server.close);
      final relay = await _udp(), client = await _udp();
      final local = await bridge(
        base.copyWith(port: server.port),
        selected: true,
      );
      final (peer, port) = await associate(local.port);
      const dest = [192, 0, 2, 1, 0, 53];
      final accepted = server.first.timeout(_timeout);
      client.send([0, 0, 0, 0x11, ...source, ...dest, ...payload], _loop, port);
      final control = _Peer(await accepted);
      expect(await control.read(3), [5, 1, 0]);
      control.socket.add([5, 0]);
      expect(await control.read(10), [5, 3, 0, 1, 0, 0, 0, 0, 0, 0]);
      final incoming = _receive(relay);
      control.socket.add([
        5,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        relay.port >> 8,
        relay.port & 255,
      ]);
      final packet = await incoming;
      expect(packet.data, [0, 0, 0, 1, ...dest, ...payload]);
      final reply = _receive(client);
      relay.send(packet.data, packet.address, packet.port);
      expect((await reply).data, packet.data);
      peer.socket.destroy();
      expect(await control.read(1), isEmpty);
    },
  );

  test('HTTP-only path never falls back to direct UDP', () async {
    final local = await bridge(
      base.copyWith(type: ProxyType.http),
      selected: true,
    );
    final (peer, port) = await associate(local.port);
    final client = await _udp();
    client.send([0, 0, 0, 0x11, ...source, ...source, ...payload], _loop, port);
    expect(await peer.read(1), isEmpty);
    expect(calls.single.$1, isTrue);
  });

  test('IPv6 exclusions, unknown owners and configuration are explicit', () {
    final endpoints = Uint8List(36);
    String? owner = r'D:\Apps\Browser.EXE';
    final policy = TunPolicy(
      mode: AppsMode.except,
      apps: const {'browser.exe'},
      owner: (udp, v6, endpoints) => owner,
    );
    bool testOwner() =>
        policy.throughProxy(udp: false, v6: true, endpoints: endpoints);
    expect(testOwner(), isFalse);
    owner = null;
    expect(testOwner(), isTrue);
    expect(
      () => policy.source(InternetAddress('2001:db8::1')),
      throwsA(isA<SocketException>()),
    );
    for (final split in [true, false]) {
      final config =
          jsonDecode(WindowsTun.configuration(1080, 'pa#ss', split)) as Map;
      expect(config.containsKey('mapdns'), !split);
      expect(config['socks5']['source-address'], split);
      expect(config['socks5']['password'], 'pa#ss');
    }
  });
}
