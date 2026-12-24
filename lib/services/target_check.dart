part of 'local_bridge.dart';

/// One isolated connection per destination. No listener, system proxy,
/// automatic redirects, cookies or direct fallback to the destination.
Future<CheckResult> checkThroughProxy(
  List<Proxy> chain,
  CheckTarget target,
  Duration timeout, {
  TunPolicy? policy,
}) async {
  if (chain.isEmpty || chain.any((p) => p.error != null)) {
    return const CheckResult(CheckStatus.failed, 'Проверьте прокси');
  }
  final elapsed = Stopwatch()..start();
  final uri = target.uri;
  final wire = _CheckSocket();
  int time() => elapsed.elapsedMilliseconds.clamp(1, 999999);
  var connected = false;

  Future<CheckResult> run() async {
    final first = chain.first;
    final ip = InternetAddress.tryParse(first.host);
    if (policy != null && ip == null) {
      throw const SocketException('Для выхода из TUN нужен IP-адрес');
    }
    final raw = await RawSocket.connect(
      first.host,
      first.port,
      sourceAddress: ip == null ? null : policy?.source(ip),
      timeout: timeout,
    );
    wire.attach(raw);
    final last = chain.last;
    final forward = uri.scheme == 'http' && last.type == ProxyType.http;
    await LocalBridge._route(
      wire.send,
      wire.reader,
      forward ? chain.sublist(0, chain.length - 1) : chain,
      forward ? last.host : uri.host,
      forward ? last.port : uri.port,
    );
    connected = true;
    if (target.tcp) return CheckResult(CheckStatus.ok, 'TCP', time());
    if (uri.scheme == 'https') {
      await wire.upgrade(uri.host);
    }
    final path = uri.path.isEmpty ? '/' : uri.path;
    final location = forward ? 'http://${uri.authority}$path' : path;
    final auth = forward && last.hasAuth
        ? 'Proxy-Authorization: ${LocalBridge._basic(last)}\r\n'
        : '';
    wire.send(
      ascii.encode(
        'GET $location HTTP/1.1\r\nHost: ${uri.authority}\r\n$auth'
        'User-Agent: Hopper/1.0\r\nAccept: */*\r\nConnection: close\r\n\r\n',
      ),
    );
    for (var i = 0; i < 5; i++) {
      final head = latin1.decode(await wire.reader.readHead());
      final match = RegExp(r'^HTTP/1\.[01] ([1-5]\d\d)(?: |\r)')
          .firstMatch(head);
      if (match == null) break;
      final code = int.parse(match[1]!);
      if (forward && code == 407) {
        return const CheckResult(
          CheckStatus.failed,
          'Ошибка авторизации прокси',
        );
      }
      if (code < 200) continue;
      if (code < 300) return CheckResult(CheckStatus.ok, 'HTTP $code', time());
      final message = switch (code) {
        < 400 => 'Перенаправление',
        401 => 'Нужен вход',
        403 || 451 => 'Доступ ограничен',
        404 => 'Страница не найдена',
        429 => 'Слишком много запросов',
        >= 500 => 'Ошибка сервера',
        _ => 'Ошибка запроса',
      };
      return CheckResult(
        code < 500 ? CheckStatus.limited : CheckStatus.failed,
        '$message · HTTP $code',
        time(),
      );
    }
    return const CheckResult(CheckStatus.failed, 'Неверный ответ HTTP');
  }

  try {
    return await run().timeout(timeout);
  } on TimeoutException {
    return const CheckResult(CheckStatus.failed, 'Таймаут');
  } on TlsException {
    return const CheckResult(CheckStatus.failed, 'Ошибка TLS');
  } on SocketException catch (e) {
    final reason = e.message;
    final message = switch (reason) {
      _ when reason.contains('логин') => 'Ошибка авторизации прокси',
      _ when reason.contains('SOCKS5 отказал') => 'Отказ SOCKS5',
      _ when reason.contains('HTTP-прокси ответил') => 'Отказ HTTP-прокси',
      _ when connected => 'Нет ответа от сайта',
      _ => 'Нет соединения через прокси',
    };
    return CheckResult(CheckStatus.failed, message);
  } on FormatException {
    return const CheckResult(CheckStatus.failed, 'Неверный ответ');
  } finally {
    wire.close();
  }
}

/// Keep ownership of the underlying socket during TLS negotiation. With
/// SecureSocket.secure the original Socket is detached before its Future
/// resolves, so a stalled handshake could outlive the check indefinitely.
class _CheckSocket {
  RawSocket? _socket;
  late StreamSubscription<RawSocketEvent> _events;
  final _input = StreamController<Uint8List>(sync: true);
  late final reader = _Reader.from(_input.stream, close);
  List<int> _pending = const [];
  bool _closed = false;

  void attach(RawSocket socket) {
    if (_closed) {
      socket.close().ignore();
      throw TimeoutException('Connection');
    }
    _socket = socket;
    socket.writeEventsEnabled = false;
    _input.onPause = () {
      socket.readEventsEnabled = false;
    };
    _events = socket.listen(
      (event) {
        if (_closed) return;
        try {
          if (event == RawSocketEvent.read) {
            final bytes = socket.read(16384);
            if (bytes != null) _input.add(bytes);
          } else if (event == RawSocketEvent.write) {
            _drain();
          } else if (event == RawSocketEvent.readClosed ||
              event == RawSocketEvent.closed) {
            close();
          }
        } catch (e) {
          _error(e);
        }
      },
      onDone: close,
      onError: _error,
    );
    socket.readEventsEnabled = true;
  }

  void _error(Object error) {
    if (_closed) return;
    _input.addError(error);
    close();
  }

  void send(List<int> data) {
    if (_closed) throw const SocketException('Соединение закрыто');
    _pending = _pending.isEmpty ? data : [..._pending, ...data];
    _drain();
  }

  void _drain() {
    if (_pending.isEmpty) return;
    final socket = _socket!;
    final n = socket.write(_pending);
    _pending = _pending.sublist(n);
    socket.writeEventsEnabled = _pending.isNotEmpty;
  }

  Future<void> upgrade(String host) async {
    if (_closed) throw const SocketException('Соединение закрыто');
    final secure = await RawSecureSocket.secure(
      _socket!,
      subscription: _events,
      host: host,
      supportedProtocols: ['http/1.1'],
    );
    attach(secure);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _socket?.close().ignore();
    _input.close().ignore();
  }
}
