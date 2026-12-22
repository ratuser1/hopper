// Run with tool/qa/Test-WindowsTun.ps1. HEV reads from a memory queue.
// Real sockets used by these tests are strictly loopback.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/local_bridge.dart';
import 'package:hopper/services/tun_policy.dart';
import 'package:hopper/services/windows_tun.dart';
import 'package:hopper/state/app_state.dart';

const _timeout = Duration(seconds: 5);
final _loop = InternetAddress.loopbackIPv4;
final _dll = DynamicLibrary.open(
  File('build/qa/windows-tun/hopper_tun_qa.dll').absolute.path,
);
typedef _PacketFn = Int32 Function(Pointer<Uint8>, Int32);
typedef _Packet = int Function(Pointer<Uint8>, int);
final _inject = _dll.lookupFunction<_PacketFn, _Packet>('HopperQaInject');
final _read = _dll.lookupFunction<_PacketFn, _Packet>('HopperQaRead');
final _quit = _dll.lookupFunction<Void Function(), void Function()>(
  'hev_socks5_tunnel_quit',
);

Future<int> _run(String config) => Isolate.run(() {
  final start = _dll
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Uint32, Int32),
        int Function(Pointer<Utf8>, int, int)
      >('hev_socks5_tunnel_main_from_str');
  return using((arena) {
    final data = config.toNativeUtf8(allocator: arena);
    return start(data, data.length, -1);
  });
});

Future<void> _start(TunPolicy policy, int upstreamPort) async {
  const secret = 'test-only-bridge';
  final bridge = LocalBridge(secret: secret, policy: policy);
  addTearDown(bridge.stop);
  final port = await bridge.start([
    Proxy(
      id: 'qa',
      type: ProxyType.socks5,
      host: '127.0.0.1',
      port: upstreamPort,
    ),
  ]);
  final tunnel = _run(WindowsTun.configuration(port, secret, policy.split));
  addTearDown(() async {
    _quit();
    expect(await tunnel.timeout(_timeout), 0);
  });
}

Future<void> _send(List<int> packet) async {
  final bytes = calloc<Uint8>(packet.length);
  try {
    bytes.asTypedList(packet.length).setAll(0, packet);
    final timer = Stopwatch()..start();
    while (_inject(bytes, packet.length) == 0) {
      if (timer.elapsed > _timeout) fail('HEV did not accept the packet');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  } finally {
    calloc.free(bytes);
  }
}

Future<Uint8List> _receive() async {
  final bytes = calloc<Uint8>(2048);
  try {
    final timer = Stopwatch()..start();
    while (timer.elapsed < _timeout) {
      final size = _read(bytes, 2048);
      if (size > 0) {
        final packet = bytes.asTypedList(size);
        // lwIP may also produce IPv6 router solicitations at startup.
        if ((packet.first >> 4) == 6 && packet[6] == 58) continue;
        return Uint8List.fromList(packet);
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('No IP packet returned by HEV');
  } finally {
    calloc.free(bytes);
  }
}

List<int> _u16(int n) => [(n >> 8) & 255, n & 255];

List<int> _checksum(List<int> bytes) {
  var sum = 0;
  for (var i = 0; i < bytes.length; i += 2) {
    sum += (bytes[i] << 8) + (i + 1 < bytes.length ? bytes[i + 1] : 0);
  }
  while (sum > 0xffff) {
    sum = (sum & 0xffff) + (sum >> 16);
  }
  return _u16(~sum);
}

List<int> _source(bool v6) =>
    InternetAddress(v6 ? 'fd89:686f:7070::1' : '198.18.0.1').rawAddress;

List<int> _datagram(List<int> dest, int port, List<int> payload) {
  final length = _u16(8 + payload.length);
  final udp = [..._u16(41001), ..._u16(port), ...length, 0, 0, ...payload];
  return _ip(dest, udp, 17, 6);
}

List<int> _ip(List<int> dest, List<int> data, int protocol, int checkOffset) {
  final v6 = dest.length == 16;
  final src = _source(v6);
  final length = _u16(data.length);
  final sum = _checksum([...src, ...dest, 0, protocol, ...length, ...data]);
  data.setRange(
    checkOffset,
    checkOffset + 2,
    sum.every((n) => n == 0) ? [255, 255] : sum,
  );
  if (v6) {
    return [0x60, 0, 0, 0, ...length, protocol, 64, ...src, ...dest, ...data];
  }
  final ip = [
    0x45,
    0,
    ..._u16(20 + data.length),
    0,
    1,
    0,
    0,
    64,
    protocol,
    0,
    0,
    ...src,
    ...dest,
  ];
  ip.setRange(10, 12, _checksum(ip));
  return [...ip, ...data];
}

Future<RawDatagramSocket> _socket(InternetAddress address) async {
  final socket = await RawDatagramSocket.bind(address, 0);
  addTearDown(socket.close);
  socket.writeEventsEnabled = false;
  return socket;
}

Future<Datagram> _nextPacket(RawDatagramSocket socket) {
  final received = Completer<Datagram>();
  socket.listen((event) {
    if (event != RawSocketEvent.read || received.isCompleted) return;
    final packet = socket.receive();
    if (packet != null) received.complete(packet);
  });
  return received.future;
}

Future<Future<void> Function(List<int>)> _acceptSocks(Socket control) async {
  addTearDown(control.destroy);
  final bytes = StreamIterator(control.expand((data) => data));
  Future<void> read(List<int> expected) async {
    for (final value in expected) {
      expect(await bytes.moveNext().timeout(_timeout), isTrue);
      expect(bytes.current, value);
    }
  }

  await read([5, 1, 0]);
  control.add([5, 0]);
  return read;
}

Future<void> _expectRelay(Socket control, int port) async {
  final read = await _acceptSocks(control);
  await read([5, 3, 0, 1, 0, 0, 0, 0, 0, 0]);
  control.add([5, 0, 0, 1, 127, 0, 0, 1, ..._u16(port)]);
}

Future<void> _exerciseUdp(bool v6, AppsMode mode, bool selected) async {
  final proxied = (mode == AppsMode.only) == selected;
  final server = await ServerSocket.bind(_loop, 0);
  addTearDown(server.close);
  // HEV reserves 127.0.0.1 and ::1 for its internal lwIP gateway.
  final sink = await _socket(proxied ? _loop : InternetAddress('127.0.0.2'));
  final received = _nextPacket(sink);
  final matches = <List<int>>[];
  final policy = TunPolicy(
    mode: mode,
    apps: selected ? const {'test.exe'} : const {'other.exe'},
    ipv4: _loop,
    owner: (udp, isV6, endpoints) {
      expect(udp, isTrue);
      expect(isV6, v6);
      matches.add(endpoints.toList());
      return r'C:\Tests\Test.exe';
    },
  );
  await _start(policy, server.port);
  final dest = proxied
      ? InternetAddress(v6 ? '2001:db8::27' : '198.51.100.27').rawAddress
      : sink.address.rawAddress;
  final port = proxied ? 7777 : sink.port;
  final payload = ascii.encode('Hopper QA UDP');
  final control = proxied ? server.first : null;
  await _send(_datagram(dest, port, payload));
  if (control != null) {
    await _expectRelay(await control.timeout(_timeout), sink.port);
  }
  final incoming = await received.timeout(
    _timeout,
    onTimeout: () =>
        fail('No UDP datagram after ${matches.length} owner lookups'),
  );
  expect(matches.single, [
    ..._source(v6),
    ..._u16(41001),
    ...dest,
    ..._u16(port),
  ]);
  expect(incoming.data, [
    if (proxied) ...[0, 0, 0, v6 ? 4 : 1, ...dest, ..._u16(port)],
    ...payload,
  ]);
  final response = incoming.data..last = 33;
  expect(sink.send(response, incoming.address, incoming.port), response.length);
  final answer = await _receive();
  final offset = v6 ? 40 : 20;
  expect(answer.sublist(v6 ? 8 : 12, offset), [...dest, ..._source(v6)]);
  expect(answer.sublist(offset, offset + 4), [..._u16(port), ..._u16(41001)]);
  expect(answer.sublist(offset + 8), [...payload.take(payload.length - 1), 33]);
}

// Exercise the real IP Helper tables that the Windows runner uses to identify
// an app. Keep the child sockets open until all four lookups have finished.
Future<void> _exerciseLookup(bool v6) async {
  final address = v6 ? InternetAddress.loopbackIPv6 : _loop;
  final server = await ServerSocket.bind(address, 0);
  final sink = await _socket(address);
  addTearDown(server.close);
  final accepted = server.first;
  final datagram = _nextPacket(sink);
  const script = r'''
    $ErrorActionPreference = 'Stop'
    $ip = [System.Net.IPAddress]::Parse('HOST')
    $tcp = [System.Net.Sockets.TcpClient]::new($ip.AddressFamily)
    $udp = [System.Net.Sockets.UdpClient]::new($ip.AddressFamily)
    $tcp.Connect($ip, TCP_PORT)
    $udp.Connect($ip, UDP_PORT)
    $null = $udp.Send([byte[]](42), 1)
    $tcp.ReceiveTimeout = 8000
    $null = $tcp.GetStream().ReadByte()
    $udp.Close()
    $tcp.Close()
  ''';
  final child = await Process.start('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    script
        .replaceAll('HOST', address.address)
        .replaceAll('TCP_PORT', server.port.toString())
        .replaceAll('UDP_PORT', sink.port.toString()),
  ]);
  addTearDown(() async {
    child.kill();
    await child.exitCode.timeout(_timeout);
  });
  final tcp = await accepted.timeout(_timeout);
  addTearDown(tcp.destroy);
  final udp = await datagram.timeout(_timeout);
  final owner = _dll
      .lookupFunction<
        Int32 Function(Int32, Int32, Pointer<Uint8>, Pointer<Utf16>, Uint32),
        int Function(int, int, Pointer<Uint8>, Pointer<Utf16>, int)
      >('HopperProcess');
  String lookup(bool isUdp, int src, int dest) => using((arena) {
    final data = [
      ...address.rawAddress,
      ..._u16(src),
      ...address.rawAddress,
      ..._u16(dest),
    ];
    final bytes = arena<Uint8>(data.length);
    bytes.asTypedList(data.length).setAll(0, data);
    final path = arena<Uint16>(32768).cast<Utf16>();
    final size = owner(isUdp ? 1 : 0, v6 ? 1 : 0, bytes, path, 32768);
    if (size == -1) return 'self';
    return path.toDartString(length: size).split(r'\').last.toLowerCase();
  });
  expect(lookup(false, tcp.remotePort, tcp.port), 'powershell.exe');
  expect(lookup(true, udp.port, sink.port), 'powershell.exe');
  expect(lookup(false, tcp.port, tcp.remotePort), 'self');
  expect(lookup(true, sink.port, udp.port), 'self');
  tcp.add([1]);
  await tcp.flush();
  expect(await child.exitCode.timeout(_timeout), 0);
}

// The IP side of this exchange is synthetic. Only the SOCKS endpoint uses
// real TCP, with a local server that validates the CONNECT request.
Future<void> _exerciseTcp(bool v6, {bool mapped = false}) async {
  final server = await ServerSocket.bind(_loop, 0);
  addTearDown(server.close);
  final accepted = server.first;
  final owners = <List<int>>[];
  await _start(
    TunPolicy(
      mode: mapped ? AppsMode.all : AppsMode.only,
      apps: const {'test.exe'},
      owner: (udp, isV6, endpoints) {
        expect(udp, isFalse);
        expect(isV6, v6);
        owners.add(endpoints.toList());
        return 'Test.exe';
      },
    ),
    server.port,
  );
  final dest = mapped
      ? await _resolve()
      : InternetAddress(v6 ? '2001:db8::27' : '198.51.100.27').rawAddress;
  final offset = v6 ? 40 : 20;
  final ports = [..._u16(42002), ..._u16(443)];
  List<int> u32(int n) => [..._u16(n >> 16), ..._u16(n)];
  Future<void> send(int seq, int ack, int flags, [List<int> data = const []]) =>
      _send(
        _ip(
          dest,
          [
            ...ports,
            ...u32(seq),
            ...u32(ack),
            0x50,
            flags,
            0xff,
            0xff,
            0,
            0,
            0,
            0,
            ...data,
          ],
          6,
          16,
        ),
      );
  await send(2000, 0, 2);
  final synAck = await _receive();
  expect(synAck[offset + 13] & 0x12, 0x12);
  final next = ByteData.sublistView(synAck).getUint32(offset + 4) + 1;
  final payload = ascii.encode('Hopper QA TCP');
  await send(2001, next, 16);
  await send(2001, next, 24, payload);
  final peer = await accepted.timeout(_timeout);
  final read = await _acceptSocks(peer);
  if (mapped) {
    expect(owners, isEmpty);
    await read([5, 1, 0, 3, 11, ...ascii.encode('hopper.test'), ..._u16(443)]);
  } else {
    expect(owners.single, [
      ..._source(v6),
      ..._u16(42002),
      ...dest,
      ..._u16(443),
    ]);
    await read([5, 1, 0, v6 ? 4 : 1, ...dest, ..._u16(443)]);
  }
  peer.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]);
  await read(payload);
  final reply = ascii.encode('OK');
  peer.add(reply);
  for (var i = 0; i < 5; i++) {
    final packet = await _receive();
    expect(packet.sublist(v6 ? 8 : 12, offset), [...dest, ..._source(v6)]);
    final headerSize = (packet[offset + 12] >> 4) * 4;
    if (packet.length == offset + headerSize) continue;
    expect(packet.sublist(offset + headerSize), reply);
    await send(2001 + payload.length, next + reply.length, 16);
    return;
  }
  fail('No TCP reply');
}

void main() {
  for (final v6 in [false, true]) {
    test('Windows HEV TCP IPv${v6 ? 6 : 4} selected', () => _exerciseTcp(v6));
    test(
      'Windows TCP and UDP program lookup IPv${v6 ? 6 : 4}',
      () => _exerciseLookup(v6),
    );
    for (final mode in [AppsMode.only, AppsMode.except]) {
      for (final selected in [true, false]) {
        // ::1 is already used by lwIP. Test direct IPv6 in tun_test.dart.
        if (v6 && (mode == AppsMode.only) != selected) continue;
        test(
          'Windows HEV UDP IPv${v6 ? 6 : 4} ${mode.name} selected=$selected',
          () => _exerciseUdp(v6, mode, selected),
        );
      }
    }
  }
  test(
    'Windows HEV maps DNS back to the original TCP hostname',
    () => _exerciseTcp(false, mapped: true),
  );
}

Future<List<int>> _resolve() async {
  final request = [
    0x42,
    0x17,
    1,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    0,
    6,
    ...ascii.encode('hopper'),
    4,
    ...ascii.encode('test'),
    0,
    0,
    1,
    0,
    1,
  ];
  await _send(_datagram([198, 18, 0, 2], 53, request));
  final answer = await _receive();
  expect(answer.sublist(12, 20), [198, 18, 0, 2, ..._source(false)]);
  expect(answer.sublist(20, 24), [0, 53, ..._u16(41001)]);
  expect(answer.sublist(28, 30), request.take(2));
  expect(answer[30] & 0x80, 0x80);
  expect(answer.sublist(34, 36), [0, 1]);
  expect(answer.sublist(answer.length - 4, answer.length - 2), [198, 19]);
  return answer.sublist(answer.length - 4);
}
