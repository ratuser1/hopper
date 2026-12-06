import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/proxy.dart';

/// Локальный HTTP-прокси на 127.0.0.1, который пересылает всё
/// через выбранный сервер (SOCKS5 или HTTP, с логином и паролем).
///
/// Зачем: системный прокси Windows не умеет SOCKS5 (Chrome считает его SOCKS4)
/// и не передаёт логин/пароль. Программы ходят в мост, мост — в сервер.
class LocalBridge {
  ServerSocket? _server;
  Proxy? _upstream;
  final Set<Socket> _open = {};

  int get port => _server?.port ?? 0;
  bool get running => _server != null;

  /// Счётчики трафика (байты) — для скорости в интерфейсе.
  int bytesUp = 0;
  int bytesDown = 0;

  /// Запускает мост (или просто меняет сервер, если уже запущен).
  Future<int> start(Proxy upstream) async {
    _upstream = upstream;
    if (_server != null) return port;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handle, onError: (_) {});
    return server.port;
  }

  /// Новый сервер для новых соединений; старые закрываем,
  /// чтобы программы переподключились уже через новый.
  void switchTo(Proxy upstream) {
    _upstream = upstream;
    _closeAll();
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _closeAll();
    await s?.close();
  }

  void _closeAll() {
    for (final s in _open.toList()) {
      s.destroy();
    }
    _open.clear();
  }

  Future<void> _handle(Socket client) async {
    final up = _upstream;
    if (up == null) return client.destroy();
    _open.add(client);
    Socket? remote;
    late _Reader remoteReader;
    final reader = _Reader(client);
    try {
      final head = await reader.readHead();
      final req = _Request.parse(head);

      if (req.method == 'CONNECT') {
        final (host, port) = _splitHostPort(req.target, 443);
        (remote, remoteReader) = await _dialThrough(up, host, port);
        _open.add(remote);
        client.add(ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
      } else {
        // Обычный http://… — запрос в абсолютной форме.
        final uri = Uri.parse(req.target);
        if (!uri.hasAuthority) {
          throw const FormatException('not a proxy request');
        }
        final port = uri.hasPort ? uri.port : 80;
        late List<int> outHead;
        if (up.type == ProxyType.http) {
          remote = await _connect(up.host, up.port);
          remoteReader = _Reader(remote);
          outHead = req.rebuild(
            target: req.target,
            extra: up.hasAuth ? {'Proxy-Authorization': _basic(up)} : const {},
          );
        } else {
          (remote, remoteReader) = await _dialThrough(up, uri.host, port);
          outHead = req.rebuild(
            target: uri.hasQuery
                ? '${uri.path}?${uri.query}'
                : (uri.path.isEmpty ? '/' : uri.path),
          );
        }
        _open.add(remote);
        remote.add(outHead);
      }

      for (final s in [client, remote]) {
        s.done
            .then((_) {}, onError: (_) {})
            .whenComplete(() => _open.remove(s));
      }
      // Дальше просто перекачиваем байты в обе стороны.
      reader.pipeTo(remote, onBytes: (n) => bytesUp += n);
      remoteReader.pipeTo(client, onBytes: (n) => bytesDown += n);
    } catch (_) {
      if (remote == null) {
        try {
          client.add(
            ascii.encode(
              'HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\nContent-Length: 0\r\n\r\n',
            ),
          );
          await client.flush();
        } catch (_) {}
      }
      client.destroy();
      remote?.destroy();
      _open
        ..remove(client)
        ..remove(remote);
    }
  }

  /// Соединение до host:port через сервер [up].
  static Future<(Socket, _Reader)> _dialThrough(
    Proxy up,
    String host,
    int port,
  ) async {
    final s = await _connect(up.host, up.port);
    final r = _Reader(s);
    try {
      if (up.type == ProxyType.socks5) {
        await _socks5Handshake(s, r, up);
        // CONNECT, адрес как доменное имя — DNS резолвит сервер.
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
        s.add([5, 1, 0, ...addr, port >> 8, port & 0xff]);
        final rep = await r.read(4);
        if (rep[1] != 0) throw SocketException('SOCKS5 CONNECT: код ${rep[1]}');
        final skip = switch (rep[3]) {
          1 => 4,
          4 => 16,
          3 => (await r.read(1))[0],
          _ => throw const SocketException('SOCKS5: неизвестный тип адреса'),
        };
        await r.read(skip + 2);
      } else {
        final auth = up.hasAuth ? 'Proxy-Authorization: ${_basic(up)}\r\n' : '';
        final target = host.contains(':') ? '[$host]:$port' : '$host:$port';
        s.add(
          ascii.encode(
            'CONNECT $target HTTP/1.1\r\nHost: $target\r\n$auth\r\n',
          ),
        );
        final head = ascii.decode(await r.readHead(), allowInvalid: true);
        final code = int.tryParse(head.split(' ').elementAtOrNull(1) ?? '');
        if (code != 200) throw SocketException('HTTP CONNECT: $code');
      }
      return (s, r); // остаток данных (если есть) уйдёт при pipeTo
    } catch (_) {
      s.destroy();
      rethrow;
    }
  }

  static Future<void> _socks5Handshake(Socket s, _Reader r, Proxy up) async {
    s.add(up.hasAuth ? [5, 2, 0, 2] : [5, 1, 0]);
    final m = await r.read(2);
    if (m[0] != 5) throw const SocketException('Это не SOCKS5-сервер');
    if (m[1] == 2) {
      final u = utf8.encode(up.username), p = utf8.encode(up.password);
      s.add([1, u.length, ...u, p.length, ...p]);
      final a = await r.read(2);
      if (a[1] != 0) throw const SocketException('Неверный логин или пароль');
    } else if (m[1] != 0) {
      throw const SocketException('Сервер требует логин и пароль');
    }
  }

  /// Быстрая проверка, что сервер — правильного типа и пускает с этим логином.
  /// Возвращает текст ошибки или null.
  static Future<String?> probe(Proxy up) async {
    Socket? s;
    try {
      s = await _connect(up.host, up.port);
      final r = _Reader(s);
      if (up.type == ProxyType.socks5) {
        await _socks5Handshake(s, r, up);
      }
      return null;
    } on SocketException catch (e) {
      return e.message;
    } on TimeoutException {
      return 'Сервер не отвечает';
    } catch (e) {
      return '$e';
    } finally {
      s?.destroy();
    }
  }

  static Future<Socket> _connect(String host, int port) async {
    final s = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 8),
    );
    s.setOption(SocketOption.tcpNoDelay, true);
    return s;
  }

  static String _basic(Proxy p) =>
      'Basic ${base64.encode(utf8.encode('${p.username}:${p.password}'))}';

  static (String, int) _splitHostPort(String s, int def) {
    if (s.startsWith('[')) {
      final end = s.indexOf(']');
      final host = s.substring(1, end);
      final port = int.tryParse(s.substring(end + 2)) ?? def;
      return (host, port);
    }
    final i = s.lastIndexOf(':');
    if (i < 0) return (s, def);
    return (s.substring(0, i), int.tryParse(s.substring(i + 1)) ?? def);
  }
}

/// Читает из сокета порциями по требованию, потом отдаёт остаток в трубу.
class _Reader {
  _Reader(this._socket) {
    _sub = _socket.listen(_onData, onError: _onError, onDone: _onDone);
  }

  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final _buf = BytesBuilder(copy: false);
  Uint8List _bytes = Uint8List(0);
  Completer<void>? _wake;
  bool _done = false;
  Object? _error;

  void _onData(Uint8List d) {
    _buf.add(d);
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

  Uint8List _peek() {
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

  Future<Uint8List> read(int n) async {
    while (_peek().length < n) {
      await _waitMore();
    }
    final out = Uint8List.sublistView(_bytes, 0, n);
    _bytes = Uint8List.sublistView(_bytes, n);
    return Uint8List.fromList(out);
  }

  /// До пустой строки после заголовков (включительно).
  Future<Uint8List> readHead() async {
    while (true) {
      final b = _peek();
      for (var i = 3; i < b.length; i++) {
        if (b[i - 3] == 13 && b[i - 2] == 10 && b[i - 1] == 13 && b[i] == 10) {
          return read(i + 1);
        }
      }
      if (b.length > 64 * 1024) throw const FormatException('header too big');
      await _waitMore();
    }
  }

  /// Всё уже прочитанное и всё будущее — в [dst].
  void pipeTo(Socket dst, {void Function(int)? onBytes}) {
    final rest = _peek();
    if (rest.isNotEmpty) {
      dst.add(rest);
      onBytes?.call(rest.length);
      _bytes = Uint8List(0);
    }
    _sub
      ..onData((d) {
        onBytes?.call(d.length);
        dst.add(d);
      })
      ..onError((_) {
        dst.destroy();
        _socket.destroy();
      })
      ..onDone(() {
        dst.close().ignore();
      });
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
