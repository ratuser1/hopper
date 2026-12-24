import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/availability.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/local_bridge.dart';

/// Целевой HTTP-сервер: отвечает «hello <путь>».
Future<HttpServer> _target() async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((r) {
    r.response
      ..write('hello ${r.uri.path}')
      ..close();
  });
  return s;
}

/// Простейший SOCKS5-сервер с логином user/pass.
Future<ServerSocket> _socks5({
  String user = 'user',
  String pass = 'pass',
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((c) async {
    final buf = <int>[];
    final more = StreamController<void>.broadcast();
    late StreamSubscription<Uint8List> sub;
    sub = c.listen((d) {
      buf.addAll(d);
      more.add(null);
    });
    Future<List<int>> take(int n) async {
      while (buf.length < n) {
        await more.stream.first;
      }
      final out = buf.sublist(0, n);
      buf.removeRange(0, n);
      return out;
    }

    final g = await take(2);
    await take(g[1]);
    c.add([5, 2]);
    await take(1);
    final ul = (await take(1))[0];
    final u = utf8.decode(await take(ul));
    final pl = (await take(1))[0];
    final p = utf8.decode(await take(pl));
    if (u != user || p != pass) {
      c.add([1, 1]);
      await c.close();
      return;
    }
    c.add([1, 0]);
    final req = await take(4);
    String host;
    if (req[3] == 3) {
      final l = (await take(1))[0];
      host = utf8.decode(await take(l));
    } else {
      host = InternetAddress.fromRawAddress(
        Uint8List.fromList(await take(req[3] == 1 ? 4 : 16)),
      ).address;
    }
    final pb = await take(2);
    final remote = await Socket.connect(host, pb[0] << 8 | pb[1]);
    c.add([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    if (buf.isNotEmpty) remote.add(buf.toList());
    sub.onData(remote.add);
    sub.onDone(() => remote.close());
    remote.listen(c.add, onDone: () => c.close());
  });
  return server;
}

Future<String> _viaBridge(int bridgePort, String url) async {
  final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$bridgePort';
  try {
    final req = await client.getUrl(Uri.parse(url));
    final res = await req.close();
    return '${res.statusCode} ${await res.transform(utf8.decoder).join()}';
  } finally {
    client.close(force: true);
  }
}

/// CONNECT-туннель вручную (как делает браузер для https).
Future<String> _connectTunnel(int bridgePort, int targetPort) async {
  final s = await Socket.connect('127.0.0.1', bridgePort);
  final out = StringBuffer();
  final done = Completer<void>();
  var stage = 0;
  s.listen((d) {
    out.write(latin1.decode(d));
    if (stage == 0 && out.toString().contains('\r\n\r\n')) {
      stage = 1;
      out.clear();
      s.write(
        'GET /tunnel HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n',
      );
    }
  }, onDone: done.complete);
  s.write(
    'CONNECT localhost:$targetPort HTTP/1.1\r\nHost: localhost:$targetPort\r\n\r\n',
  );
  await done.future.timeout(const Duration(seconds: 5));
  s.destroy();
  return out.toString();
}

void main() {
  late HttpServer target;
  late ServerSocket socks;
  setUp(() async {
    target = await _target();
    socks = await _socks5();
  });
  tearDown(() async {
    await target.close(force: true);
    await socks.close();
  });

  Proxy socksProxy({String pass = 'pass'}) => Proxy(
    id: 's',
    type: ProxyType.socks5,
    host: '127.0.0.1',
    port: socks.port,
    username: 'user',
    password: pass,
  );

  test(
    'site checks use authentication and every configured proxy hop',
    () async {
      final other = await _socks5();
      addTearDown(other.close);
      final next = socksProxy().copyWith(
        id: 'last',
        port: other.port,
        viaId: () => 's',
      );
      final site = CheckTarget.parse('http://127.0.0.1:${target.port}/health')!;
      const timeout = Duration(seconds: 3);
      final ok = await checkThroughProxy([socksProxy(), next], site, timeout);
      expect(ok.ok, true, reason: ok.message);
      expect(ok.message, 'HTTP 200');
      final tcp = await checkThroughProxy(
        [socksProxy()],
        CheckTarget.parse('127.0.0.1:${target.port}')!,
        timeout,
      );
      expect(tcp.ok, true, reason: tcp.message);
      expect(tcp.message, 'TCP');
      for (final chain in [
        [socksProxy(pass: 'wrong'), next],
        [socksProxy(), next.copyWith(password: 'wrong')],
      ]) {
        final failure = await checkThroughProxy(chain, site, timeout);
        expect(failure.ok, false);
        expect(failure.message, contains('авторизации'));
      }
    },
  );

  test('SOCKS5 с логином: обычный http-запрос', () async {
    final b = LocalBridge();
    final port = await b.start([socksProxy()]);
    expect(
      await _viaBridge(port, 'http://localhost:${target.port}/a'),
      '200 hello /a',
    );
    expect(b.bytesDown, greaterThan(0));
    await b.stop();
  });

  test('SOCKS5 с логином: CONNECT-туннель', () async {
    final b = LocalBridge();
    final port = await b.start([socksProxy()]);
    expect(await _connectTunnel(port, target.port), contains('hello /tunnel'));
    await b.stop();
  });

  test('probe ловит неверный пароль', () async {
    expect(
      await LocalBridge.probe([socksProxy(pass: 'nope')]),
      'Неверный логин или пароль',
    );
    expect(await LocalBridge.probe([socksProxy()]), isNull);
  });

  test('HTTP probe sends credentials to the proxy and reports a 407', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final requests = <String>[];
    server.listen((connection) async {
      final header = StringBuffer();
      await for (final chunk in connection) {
        header.write(latin1.decode(chunk));
        if (!header.toString().contains('\r\n\r\n')) continue;
        final input = header.toString();
        requests.add(input);
        final code =
            input.contains('Proxy-Authorization: Basic dXNlcjpwYXNz\r\n')
            ? '200 OK'
            : '407 Proxy Authentication Required';
        connection.write('HTTP/1.1 $code\r\nContent-Length: 0\r\n\r\n');
        await connection.close();
        return;
      }
    });
    final proxy = socksProxy().copyWith(
      type: ProxyType.http,
      port: server.port,
    );
    expect(
      await LocalBridge.probe([proxy.copyWith(password: 'wrong')]),
      contains('логин и пароль'),
    );
    expect(await LocalBridge.probe([proxy]), isNull);
    expect(requests, hasLength(2));
    for (final header in requests) {
      expect(header, startsWith('OPTIONS * HTTP/1.1\r\nHost: 127.0.0.1:'));
      expect(header, contains('Max-Forwards: 0\r\n'));
    }
  });

  test('HTTP-прокси сверху: цепочка мост → мост → сервер', () async {
    // Первый мост работает как «внешний» HTTP-прокси (без логина).
    final outer = LocalBridge();
    final outerPort = await outer.start([socksProxy()]);
    final b = LocalBridge();
    final port = await b.start([
      Proxy(id: 'h', type: ProxyType.http, host: '127.0.0.1', port: outerPort),
    ]);
    expect(
      await _viaBridge(port, 'http://localhost:${target.port}/b'),
      '200 hello /b',
    );
    expect(await _connectTunnel(port, target.port), contains('hello /tunnel'));
    await b.stop();
    await outer.stop();
  });

  test('цепочка: SOCKS5 через SOCKS5', () async {
    final second = await _socks5(user: 'u2', pass: 'p2');
    final hop2 = Proxy(
      id: 's2',
      type: ProxyType.socks5,
      host: '127.0.0.1',
      port: second.port,
      username: 'u2',
      password: 'p2',
    );
    final b = LocalBridge();
    final port = await b.start([socksProxy(), hop2]);
    expect(
      await _viaBridge(port, 'http://localhost:${target.port}/chain'),
      '200 hello /chain',
    );
    expect(await LocalBridge.probe([socksProxy(), hop2]), isNull);
    await b.stop();
    await second.close();
  });

  test('SOCKS5 на входе моста', () async {
    final b = LocalBridge();
    final port = await b.start([socksProxy()]);
    final s = await Socket.connect('127.0.0.1', port);
    final got = <int>[];
    final done = Completer<void>();
    s.listen(got.addAll, onDone: done.complete);
    final host = utf8.encode('localhost');
    s.add([5, 1, 0]);
    s.add([
      5,
      1,
      0,
      3,
      host.length,
      ...host,
      target.port >> 8,
      target.port & 0xff,
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    s.write('GET /s HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n');
    await done.future.timeout(const Duration(seconds: 5));
    expect(got.sublist(0, 2), [5, 0]);
    expect(latin1.decode(got.sublist(12)), contains('hello /s'));
    s.destroy();
    await b.stop();
  });
}
