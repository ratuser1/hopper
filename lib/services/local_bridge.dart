import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/availability.dart';
import '../models/proxy.dart';
import 'tun_policy.dart';

part 'udp_association.dart';
part 'target_check.dart';

/// Локальный прокси (HTTP и SOCKS5 на одном порту), который пересылает всё
/// через выбранный сервер — SOCKS5 или HTTP, с логином, можно цепочкой.
///
/// Зачем: системный прокси Windows не умеет SOCKS5 (Chrome считает его SOCKS4)
/// и не передаёт логин/пароль. Программы ходят в мост, мост — в сервер.
class LocalBridge {
  LocalBridge({this.secret, this.policy});

  final TunPolicy? policy;
  final Set<_UdpAssociation> _associations = {};

  /// Service-owned listeners on Android accept only the local hev instance.
  final String? secret;
  int _generation = 0;
  ServerSocket? _server;

  /// Цепочка до сервера: [первый прыжок, …, сам сервер].
  List<Proxy> _chain = const [];
  final Set<Socket> _open = {};

  int get port => _server?.port ?? 0;
  bool get running => _server != null;

  /// Счётчики трафика (байты) — для скорости в интерфейсе.
  int bytesUp = 0;
  int bytesDown = 0;

  /// Запускает мост (или просто меняет сервер, если уже запущен).
  /// [port] 0 — любой свободный; [lan] — пускать устройства из локальной сети.
  Future<int> start(List<Proxy> chain, {int port = 0, bool lan = false}) async {
    _chain = chain;
    if (_server != null) return this.port;
    final server = await ServerSocket.bind(
      lan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4,
      port,
    );
    _server = server;
    server.listen(_handle, onError: (_) {});
    return server.port;
  }

  /// Новый сервер для новых соединений; старые закрываем,
  /// чтобы программы переподключились уже через новый.
  void switchTo(List<Proxy> chain) {
    _chain = chain;
    _closeAll();
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _closeAll();
    await s?.close();
  }

  void _closeAll() {
    _generation++;
    for (final session in _associations.toList()) {
      session.close();
    }
    _associations.clear();
    for (final s in _open.toList()) {
      s.destroy();
    }
    _open.clear();
  }

  void _track(Socket s) {
    _open.add(s);
    s.done.then((_) {}, onError: (_) {}).whenComplete(() => _open.remove(s));
  }

  Future<void> _handle(Socket client) async {
    final generation = _generation;
    final chain = _chain;
    if (chain.isEmpty) return client.destroy();
    _track(client);
    Socket? remote;
    _Reader? remoteReader;
    final reader = _Reader(client);
    var socks = false;
    try {
      final first = (await reader.peek(1))[0];
      if (first == 5) {
        // SOCKS5 на входе. Мост службы Android закрыт одноразовым паролем.
        socks = true;
        final g = await reader.read(2);
        final methods = await reader.read(g[1]);
        final method = secret == null ? 0 : 2;
        if (!methods.contains(method)) {
          client.add([5, 255]);
          await client.close();
          return;
        }
        client.add([5, method]);
        if (secret != null) {
          final auth = await reader.read(2);
          final user = utf8.decode(await reader.read(auth[1]));
          final password = utf8.decode(
            await reader.read((await reader.read(1))[0]),
          );
          if (auth[0] != 1 || user != 'hopper' || password != secret) {
            client.add([1, 1]);
            await client.close();
            return;
          }
          client.add([1, 0]);
        }
        final req = await reader.read(4);
        final allowTunnel = secret != null && policy != null;
        if (req[0] != 5 ||
            req[2] != 0 ||
            (req[1] != 1 && !(allowTunnel && req[1] == 3))) {
          client.add([5, 7, 0, 1, 0, 0, 0, 0, 0, 0]);
          await client.close();
          return;
        }
        final extended = req[3] == 0x11 || req[3] == 0x44;
        if (extended && !allowTunnel) {
          throw const FormatException('Invalid SOCKS address');
        }
        final v6 = req[3] == 0x44;
        final source = extended ? await reader.read(v6 ? 18 : 6) : null;
        final (host, port) = await _readAddress(
          reader,
          extended ? (v6 ? 4 : 1) : req[3],
        );
        if (req[1] == 3) {
          final session = _UdpAssociation(this, client, chain);
          _associations.add(session);
          try {
            await session.run(reader);
          } finally {
            session.close();
            _associations.remove(session);
          }
          return;
        }
        var route = chain;
        if (allowTunnel && policy!.split) {
          if (source == null) throw const FormatException('Missing source');
          final endpoints = Uint8List.fromList([
            ...source,
            ...InternetAddress(host).rawAddress,
            port >> 8,
            port & 255,
          ]);
          if (!policy!.throughProxy(udp: false, v6: v6, endpoints: endpoints)) {
            route = const [];
          }
        }
        (remote, remoteReader) = await _dialTo(route, host, port);
        client.add([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
      } else {
        if (secret != null) throw const SocketException('Только SOCKS5');
        // ---- HTTP на входе.
        final req = _Request.parse(await reader.readHead());
        if (req.method == 'CONNECT') {
          final (host, port) = _splitHostPort(req.target, 443);
          (remote, remoteReader) = await _dialTo(chain, host, port);
          client.add(
            ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'),
          );
        } else {
          // Обычный http://… — запрос в абсолютной форме.
          final uri = Uri.parse(req.target);
          if (!uri.hasAuthority) {
            throw const FormatException('not a proxy request');
          }
          final port = uri.hasPort ? uri.port : 80;
          final last = chain.last;
          List<int> outHead;
          if (last.type == ProxyType.http) {
            // HTTP-сервер сам разберёт абсолютный адрес — доходим до него.
            (remote, remoteReader) = await _dialTo(
              chain.sublist(0, chain.length - 1),
              last.host,
              last.port,
            );
            outHead = req.rebuild(
              target: req.target,
              extra: last.hasAuth
                  ? {'Proxy-Authorization': _basic(last)}
                  : const {},
            );
          } else {
            (remote, remoteReader) = await _dialTo(chain, uri.host, port);
            final path = uri.path.isEmpty ? '/' : uri.path;
            outHead = req.rebuild(
              target: uri.hasQuery ? '$path?${uri.query}' : path,
            );
          }
          remote.add(outHead);
        }
      }
      if (_generation != generation) {
        client.destroy();
        remote.destroy();
        return;
      }

      // Дальше просто перекачиваем байты в обе стороны.
      reader.pipeTo(remote, onBytes: (n) => bytesUp += n);
      remoteReader.pipeTo(client, onBytes: (n) => bytesDown += n);
    } catch (_) {
      if (remote == null) {
        try {
          client.add(
            socks
                ? [5, 1, 0, 1, 0, 0, 0, 0, 0, 0]
                : ascii.encode(
                    'HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n'
                    'Content-Length: 0\r\n\r\n',
                  ),
          );
          await client.flush();
        } catch (_) {}
      }
      client.destroy();
      remote?.destroy();
    }
  }

  /// Через [chain] (может быть пустой — тогда напрямую) до host:port.
  Future<(Socket, _Reader)> _dialTo(
    List<Proxy> chain,
    String host,
    int port,
  ) async {
    if (!Proxy.validHost(host) || port < 1 || port > 65535) {
      throw const SocketException('Неверный адрес');
    }
    if (chain.isEmpty) {
      final s = await _connect(host, port);
      return (s, _Reader(s));
    }
    final s = await _connect(chain.first.host, chain.first.port);
    final r = _Reader(s);
    try {
      await _route(s.add, r, chain, host, port);
      return (s, r);
    } catch (_) {
      s.destroy();
      rethrow;
    }
  }

  static Future<void> _route(
    void Function(List<int>) send,
    _Reader reader,
    List<Proxy> chain,
    String host,
    int port,
  ) async {
    for (var i = 0; i < chain.length; i++) {
      final next = i + 1 < chain.length ? chain[i + 1] : null;
      await _hop(
        send,
        reader,
        chain[i],
        next?.host ?? host,
        next?.port ?? port,
      );
    }
  }

  /// Один прыжок: через прокси [p] (уже подключены к нему) — до host:port.
  static Future<void> _hop(
    void Function(List<int>) send,
    _Reader r,
    Proxy p,
    String host,
    int port,
  ) async {
    if (p.type == ProxyType.socks5) {
      await _socks5Auth(send, r, p);
      // Адрес отдаём доменным именем — DNS резолвит сервер.
      final ip = InternetAddress.tryParse(host);
      final addr = <int>[];
      if (ip != null && ip.type == InternetAddressType.IPv4) {
        addr
          ..add(1)
          ..addAll(ip.rawAddress);
      } else if (ip != null) {
        addr
          ..add(4)
          ..addAll(ip.rawAddress);
      } else {
        final h = utf8.encode(host);
        addr
          ..add(3)
          ..add(h.length)
          ..addAll(h);
      }
      send([5, 1, 0, ...addr, port >> 8, port & 0xff]);
      final rep = await r.read(4);
      if (rep[0] != 5 || rep[2] != 0) {
        throw const SocketException('Неверный ответ SOCKS5');
      }
      if (rep[1] != 0) {
        throw SocketException('${p.title}: SOCKS5 отказал (код ${rep[1]})');
      }
      final skip = switch (rep[3]) {
        1 => 4,
        4 => 16,
        3 => (await r.read(1))[0],
        _ => throw const SocketException('SOCKS5: неизвестный тип адреса'),
      };
      await r.read(skip + 2);
    } else {
      final auth = p.hasAuth ? 'Proxy-Authorization: ${_basic(p)}\r\n' : '';
      final target = host.contains(':') ? '[$host]:$port' : '$host:$port';
      send(
        ascii.encode('CONNECT $target HTTP/1.1\r\nHost: $target\r\n$auth\r\n'),
      );
      final head = ascii.decode(await r.readHead(), allowInvalid: true);
      final code = int.tryParse(head.split(' ').elementAtOrNull(1) ?? '');
      if (code == 407) {
        throw SocketException('${p.title}: неверный логин или пароль');
      }
      if (code != 200) {
        throw SocketException('${p.title}: HTTP-прокси ответил $code');
      }
    }
  }

  static Future<void> _socks5Auth(
    void Function(List<int>) send,
    _Reader r,
    Proxy up,
  ) async {
    send(up.hasAuth ? [5, 2, 0, 2] : [5, 1, 0]);
    final m = await r.read(2);
    if (m[0] != 5) throw SocketException('${up.title}: это не SOCKS5-сервер');
    if (m[1] == 2 && up.hasAuth) {
      final u = utf8.encode(up.username), p = utf8.encode(up.password);
      send([1, u.length, ...u, p.length, ...p]);
      final a = await r.read(2);
      if (a[0] != 1 || a[1] != 0) {
        throw const SocketException('Неверный логин или пароль');
      }
    } else if (m[1] != 0) {
      throw const SocketException('Сервер требует логин и пароль');
    }
  }

  static Future<(String, int)> _readAddress(_Reader reader, int type) async {
    final host = switch (type) {
      1 => InternetAddress.fromRawAddress(await reader.read(4)).address,
      4 => InternetAddress.fromRawAddress(await reader.read(16)).address,
      3 => utf8.decode(await reader.read((await reader.read(1))[0])),
      _ => throw const FormatException('Invalid address type'),
    };
    final bytes = await reader.read(2);
    return (host, bytes[0] << 8 | bytes[1]);
  }

  /// Verify the endpoint without contacting an unrelated website. OPTIONS
  /// addresses the proxy itself (some servers only challenge real CONNECTs).
  static Future<String?> probe(List<Proxy> chain, {TunPolicy? policy}) async {
    Socket? s;
    try {
      final last = chain.last;
      final (sock, r) = await LocalBridge(policy: policy)
          ._dialTo(chain.sublist(0, chain.length - 1), last.host, last.port);
      s = sock;
      if (last.type == ProxyType.socks5) {
        await _socks5Auth(sock.add, r, last);
      } else {
        final auth = last.hasAuth
            ? 'Proxy-Authorization: ${_basic(last)}\r\n'
            : '';
        sock.add(
          ascii.encode(
            'OPTIONS * HTTP/1.1\r\nHost: ${last.address}\r\n'
            'Max-Forwards: 0\r\n${auth}Connection: close\r\n\r\n',
          ),
        );
        final response = latin1.decode(await r.readHead());
        final result = RegExp(r'^HTTP/1\.[01] (\d{3})\b').firstMatch(response);
        if (result == null) return 'Сервер не отвечает по HTTP';
        if (result[1] == '407') {
          return 'HTTP-прокси требует верный логин и пароль';
        }
      }
      return null;
    } on SocketException catch (e) {
      return e.osError != null ? 'Сервер не отвечает' : e.message;
    } on TimeoutException {
      return 'Сервер не отвечает';
    } catch (e) {
      return '$e';
    } finally {
      s?.destroy();
    }
  }

  Future<Socket> _connect(String host, int port) async {
    final generation = _generation;
    final ip = InternetAddress.tryParse(host);
    if (policy != null && ip == null) {
      throw const SocketException('Для выхода из TUN нужен IP-адрес');
    }
    final s = await Socket.connect(
      host,
      port,
      sourceAddress: ip == null ? null : policy?.source(ip),
      timeout: const Duration(seconds: 8),
    );
    if (generation != _generation) {
      s.destroy();
      throw const SocketException('Подключение отменено');
    }
    _track(s);
    s.setOption(SocketOption.tcpNoDelay, true);
    return s;
  }

  static String _basic(Proxy p) =>
      'Basic ${base64.encode(utf8.encode('${p.username}:${p.password}'))}';

  static (String, int) _splitHostPort(String s, int def) {
    if (s.startsWith('[')) {
      final end = s.indexOf(']');
      final host = s.substring(1, end);
      final port = end + 1 == s.length ? def : int.parse(s.substring(end + 2));
      return (host, port);
    }
    final i = s.lastIndexOf(':');
    if (i < 0) return (s, def);
    return (s.substring(0, i), int.tryParse(s.substring(i + 1)) ?? def);
  }
}

/// Читает из сокета порциями по требованию, потом отдаёт остаток в трубу.
class _Reader {
  _Reader(Socket socket) : this.from(socket, socket.destroy);

  _Reader.from(Stream<Uint8List> bytes, this._destroy) {
    _sub = bytes.listen(_onData, onError: _onError, onDone: _onDone);
  }

  final void Function() _destroy;
  late final StreamSubscription<Uint8List> _sub;
  final _buf = BytesBuilder(copy: false);
  Uint8List _bytes = Uint8List(0);
  Completer<void>? _wake;
  bool _done = false;
  Object? _error;

  void _onData(Uint8List d) {
    _buf.add(d);
    // Bound early data while waiting for a slow upstream handshake.
    if (_buf.length + _bytes.length >= 128 * 1024) _sub.pause();
    _wake?.complete();
    _wake = null;
  }

  void _onError(Object e) {
    _error = e;
    _wake?.complete();
    _wake = null;
  }

  void _onDone() {
    _done = true;
    _wake?.complete();
    _wake = null;
  }

  Uint8List _all() {
    if (_buf.isNotEmpty) {
      _bytes = Uint8List.fromList([..._bytes, ..._buf.takeBytes()]);
    }
    return _bytes;
  }

  Future<void> _waitMore() async {
    if (_error != null) throw _error!;
    if (_done) throw const SocketException('Соединение закрыто');
    _wake = Completer<void>();
    await _wake!.future.timeout(const Duration(seconds: 15));
  }

  /// Посмотреть n байт, не забирая их.
  Future<Uint8List> peek(int n) async {
    while (_all().length < n) {
      await _waitMore();
    }
    return Uint8List.sublistView(_bytes, 0, n);
  }

  Future<Uint8List> read(int n) async {
    await peek(n);
    final out = Uint8List.fromList(Uint8List.sublistView(_bytes, 0, n));
    _bytes = Uint8List.sublistView(_bytes, n);
    return out;
  }

  /// До пустой строки после заголовков (включительно).
  Future<Uint8List> readHead() async {
    while (true) {
      final b = _all();
      for (var i = 3; i < b.length; i++) {
        if (b[i - 3] == 13 && b[i - 2] == 10 && b[i - 1] == 13 && b[i] == 10) {
          return read(i + 1);
        }
      }
      if (b.length > 64 * 1024) throw const FormatException('header too big');
      await _waitMore();
    }
  }

  Future<void> waitForClose() async {
    if (_done || _error != null || _buf.isNotEmpty || _bytes.isNotEmpty) return;
    _sub.onData((_) {
      _destroy();
    });
    await _sub.asFuture<void>();
  }

  /// Всё уже прочитанное и всё будущее — в [dst].
  void pipeTo(Socket dst, {void Function(int)? onBytes}) {
    void abort(Object _) {
      dst.destroy();
      _destroy();
    }

    if (_error != null) return abort(_error!);
    var pending = 0;
    void send(Uint8List data) {
      try {
        dst.add(data);
        onBytes?.call(data.length);
        pending += data.length;
        // Back-pressure: do not queue an entire download in a slow client.
        if (pending >= 64 * 1024) {
          pending = 0;
          _sub.pause(dst.flush().catchError(abort));
        }
      } catch (error) {
        abort(error);
      }
    }

    final wasPaused = _sub.isPaused;
    _sub
      ..onData(send)
      ..onError(abort)
      ..onDone(() => dst.close().ignore());
    final rest = _all();
    _bytes = Uint8List(0);
    if (rest.isNotEmpty) send(rest);
    if (wasPaused) _sub.resume();
    if (_done) dst.close().ignore();
  }
}

class _Request {
  _Request(this.method, this.target, this.version, this.headers);

  final String method;
  final String target;
  final String version;
  final List<(String, String)> headers;

  static _Request parse(Uint8List head) {
    final lines = latin1.decode(head).split('\r\n');
    final first = lines.first.split(' ');
    if (first.length < 3) throw const FormatException('bad request line');
    final headers = <(String, String)>[];
    for (final l in lines.skip(1)) {
      if (l.isEmpty) break;
      final i = l.indexOf(':');
      if (i > 0) {
        headers.add((l.substring(0, i).trim(), l.substring(i + 1).trim()));
      }
    }
    return _Request(first[0].toUpperCase(), first[1], first[2], headers);
  }

  /// Пересобирает заголовки: убирает прокси-специфичные, ставит Connection: close
  /// (каждый запрос — своё соединение, так проще и надёжнее).
  List<int> rebuild({
    required String target,
    Map<String, String> extra = const {},
  }) {
    final b = StringBuffer('$method $target $version\r\n');
    for (final (k, v) in headers) {
      final lk = k.toLowerCase();
      if (lk == 'proxy-connection' ||
          lk == 'connection' ||
          lk == 'proxy-authorization' ||
          lk == 'keep-alive') {
        continue;
      }
      b.write('$k: $v\r\n');
    }
    extra.forEach((k, v) => b.write('$k: $v\r\n'));
    b.write('Connection: close\r\n\r\n');
    return latin1.encode(b.toString());
  }
}
