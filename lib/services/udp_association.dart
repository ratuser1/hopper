part of 'local_bridge.dart';

/// A SOCKS5 UDP association lives for exactly as long as its TCP control
/// connection. The local listener is loopback-only and accepts one hev peer.
class _UdpAssociation {
  _UdpAssociation(this.bridge, this.client, this.chain);
  final LocalBridge bridge;
  final Socket client;
  final List<Proxy> chain;
  final _closed = Completer<void>();
  RawDatagramSocket? _local;
  RawDatagramSocket? _out;
  Socket? _control;
  int? _peer;
  InternetAddress? _relay;
  int? _relayPort;
  Future<void>? _opening;
  bool? _proxied;
  final _directPeers = <String>{};

  Future<void> run(_Reader reader) async {
    final local = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    if (_closed.isCompleted) {
      local.close();
      return;
    }
    _local = local;
    local.writeEventsEnabled = false;
    local.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = local.receive();
      if (packet == null || !packet.address.isLoopback) return;
      _peer ??= packet.port;
      if (_peer != packet.port) return;
      _forward(packet.data).catchError((Object _) => close());
    }, onError: (Object _) => close());
    client.add([5, 0, 0, 1, 127, 0, 0, 1, local.port >> 8, local.port & 255]);
    await Future.any([reader.waitForClose(), _closed.future]);
  }

  Future<void> _forward(Uint8List data) async {
    if (data.length < 7 || data[0] != 0 || data[1] != 0 || data[2] != 0) return;
    final type = data[3];
    final v6 = type == 0x44;
    final policy = bridge.policy!;
    Uint8List packet = data;
    if (policy.split) {
      if (type != 0x11 && !v6) return;
      final length = v6 ? 18 : 6;
      if (data.length < 4 + length * 2) return;
      _proxied ??= policy.throughProxy(
        udp: true,
        v6: v6,
        endpoints: Uint8List.sublistView(data, 4, 4 + length * 2),
      );
      packet = Uint8List.sublistView(data, length);
      packet.setRange(0, 4, [0, 0, 0, v6 ? 4 : 1]);
    } else {
      _proxied = true;
    }
    if (_proxied!) {
      // Standard UDP ASSOCIATE cannot traverse an HTTP CONNECT or TCP chain.
      // Do not send such traffic outside the tunnel.
      if (chain.length != 1 || chain.first.type != ProxyType.socks5) {
        close();
        return;
      }
      await (_opening ??= _openRelay());
      if (!_closed.isCompleted) _out!.send(packet, _relay!, _relayPort!);
    } else {
      final pos = v6 ? 20 : 8;
      final target = InternetAddress.fromRawAddress(
        Uint8List.sublistView(packet, 4, pos),
      );
      final port = packet[pos] << 8 | packet[pos + 1];
      final key = '${target.address}:$port';
      if (_directPeers.length >= 256 && !_directPeers.contains(key)) return;
      _directPeers.add(key);
      await (_opening ??= _bind(target));
      if (!_closed.isCompleted) {
        _out!.send(Uint8List.sublistView(packet, pos + 2), target, port);
      }
    }
  }

  Future<void> _openRelay() async {
    final proxy = chain.first;
    final control = await bridge._connect(proxy.host, proxy.port);
    if (_closed.isCompleted) {
      control.destroy();
      return;
    }
    _control = control;
    final reader = _Reader(control);
    await LocalBridge._socks5Auth(control.add, reader, proxy);
    control.add([5, 3, 0, 1, 0, 0, 0, 0, 0, 0]);
    final reply = await reader.read(4);
    if (reply[0] != 5 || reply[1] != 0) {
      throw const SocketException('UDP недоступен');
    }
    final (host, port) = await LocalBridge._readAddress(reader, reply[3]);
    final ip = InternetAddress.tryParse(host);
    _relay = ip == null || ip.address == '0.0.0.0' || ip.address == '::'
        ? control.remoteAddress
        : ip;
    _relayPort = port;
    reader.waitForClose().whenComplete(close).ignore();
    await _bind(_relay!);
  }

  Future<void> _bind(InternetAddress destination) async {
    final socket = await RawDatagramSocket.bind(
      bridge.policy!.source(destination),
      0,
    );
    if (_closed.isCompleted) {
      socket.close();
      return;
    }
    _out = socket;
    socket.writeEventsEnabled = false;
    socket.listen((event) {
      if (event != RawSocketEvent.read || _closed.isCompleted) return;
      final packet = socket.receive();
      if (packet == null) return;
      List<int> data;
      if (_proxied!) {
        if (packet.address != _relay || packet.port != _relayPort) return;
        data = packet.data;
      } else {
        if (!_directPeers.contains(
          '${packet.address.address}:${packet.port}',
        )) {
          return;
        }
        final ip = packet.address.rawAddress;
        data = [
          0,
          0,
          0,
          ip.length == 4 ? 1 : 4,
          ...ip,
          packet.port >> 8,
          packet.port & 255,
          ...packet.data,
        ];
      }
      _local!.send(data, InternetAddress.loopbackIPv4, _peer!);
    }, onError: (Object _) => close());
  }

  void close() {
    if (_closed.isCompleted) return;
    _closed.complete();
    _control?.destroy();
    _out?.close();
    _local?.close();
    client.destroy();
  }
}
