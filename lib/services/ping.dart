import 'dart:io';

import '../models/proxy.dart';

/// Проверка прокси: время TCP-соединения с сервером.
/// Не проверяет авторизацию — только что сервер отвечает.
Future<PingResult> pingProxy(
  Proxy p, {
  Duration timeout = const Duration(seconds: 4),
}) async {
  final sw = Stopwatch()..start();
  try {
    final socket = await Socket.connect(p.host, p.port, timeout: timeout);
    sw.stop();
    socket.destroy();
    return PingOk(sw.elapsedMilliseconds.clamp(1, 99999));
  } catch (_) {
    return const PingFailed();
  }
}
