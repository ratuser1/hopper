import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/availability.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/services/local_bridge.dart';
import 'package:hopper/state/availability_checks.dart';

void main() {
  test(
    'HTTP proxy sees the full destination, redirects and 403 are distinct',
    () async {
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      var requests = 0;
      proxy.listen((req) {
        requests++;
        expect(req.uri.host, 'only-via-proxy.invalid');
        expect(req.headers.value('Proxy-Authorization'), 'Basic dGVzdDpwYXNz');
        if (req.uri.path == '/redirect') {
          req.response.headers.add('Location', 'https://destination.invalid');
          req.response.statusCode = 302;
        } else {
          req.response.statusCode = int.parse(req.uri.path.substring(1));
        }
        req.response.close();
      });
      final p = Proxy(
        id: 'first',
        type: ProxyType.http,
        host: '127.0.0.1',
        port: proxy.port,
        username: 'test',
        password: 'pass',
      );
      for (final entry in {
        '200': CheckStatus.ok,
        'redirect': CheckStatus.limited,
        '403': CheckStatus.limited,
        '407': CheckStatus.failed,
        '500': CheckStatus.failed,
      }.entries) {
        final result = await checkThroughProxy(
          [p],
          CheckTarget.parse('http://only-via-proxy.invalid/${entry.key}')!,
          const Duration(seconds: 2),
        );
        expect(result.status, entry.value, reason: result.message);
        if (entry.key == '403') expect(result.message, contains('403'));
      }
      expect(requests, 5);
    },
  );

  test(
    'Telegram and YouTube are the only defaults, disabled stays disabled',
    () {
      final defaults = CheckSettings.fromJson(null);
      expect(defaults.selected.map((e) => e.address), [
        'https://web.telegram.org',
        'https://www.youtube.com',
      ]);
      final custom = CheckTarget.parse('cache.test:9000', name: 'Cache')!;
      final settings = CheckSettings(
        enabled: [],
        custom: [custom],
        seconds: 10,
      );
      final copy = CheckSettings.fromJson(jsonDecode(jsonEncode(settings)));
      expect(copy.selected, isEmpty);
      expect(copy.custom.single.name, 'Cache');
      expect(copy.custom.single.uri.port, 9000);
      expect(copy.seconds, 10);
    },
  );
  test('normalize target addresses, reject credentials, parameters and invalid ports', () {
    expect(CheckTarget.parse('Example.org/')!.address, 'https://example.org');
    expect(
      CheckTarget.parse('http://127.0.0.1:8080/health')!.uri.path,
      '/health',
    );
    expect(CheckTarget.parse('[::1]:443')!.tcp, true);
    for (final value in [
      'https://me:password@example.org',
      'example.org/test?token=x',
      'abc\nX:x',
      'https://',
      'example.org:0',
      'bad:77777',
      'tcp://test',
      'ftp://test',
      'https://name:xyz',
      'tcp://test:80/path',
    ]) {
      expect(CheckTarget.parse(value), isNull, reason: value);
    }
  });

  test('empty chain never falls back to direct traffic', () async {
    final result = await checkThroughProxy(
      [],
      CheckTarget.presets.first,
      const Duration(seconds: 1),
    );
    expect(result.status, CheckStatus.failed);
  });

  test('timeout closes even a stuck TLS handshake through CONNECT', () async {
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(srv.close);
    final disconnected = Completer<void>();
    final handshake = Completer<void>();
    srv.listen((c) {
      var sent = false;
      addTearDown(c.destroy);
      c.listen(
        (d) {
          if (!sent) {
            expect(ascii.decode(d), contains('CONNECT web.telegram.org:443 '));
            c.write('HTTP/1.1 200 OK\r\n\r\n');
            sent = true;
          } else if (!handshake.isCompleted) {
            handshake.complete();
          }
        },
        onDone: () {
          if (!disconnected.isCompleted) disconnected.complete();
        },
        onError: (_) {
          if (!disconnected.isCompleted) disconnected.complete();
        },
      );
    });
    final result = await checkThroughProxy(
      [Proxy(id: 'a', host: '127.0.0.1', port: srv.port, type: ProxyType.http)],
      CheckTarget.presets.first,
      const Duration(milliseconds: 700),
    );
    expect(handshake.isCompleted, true);
    expect(result.message, 'Таймаут');
    await disconnected.future.timeout(const Duration(seconds: 1));
  });

  test('checks bound concurrency and ignore stale results after changing the parent', () async {
    final gate = Completer<void>();
    var running = 0, peak = 0;
    final checks = AvailabilityChecks((chain, target, timeout) async {
      running++;
      if (running > peak) peak = running;
      await gate.future;
      running--;
      return const CheckResult(CheckStatus.ok, 'OK', 7);
    });
    addTearDown(checks.dispose);
    const first = Proxy(
      id: 'a',
      host: '127.0.0.1',
      port: 1234,
      type: ProxyType.socks5,
    );
    checks.start({
      for (int i = 0; i < 12; i++) 'p$i': [first, first.copyWith(id: 'p$i')],
    });
    expect(peak, 4);
    checks.invalidate('a');
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(checks.running, isFalse);
    expect(checks['p1'], isNull);
    checks.start({
      'a': [first],
    });
    await Future<void>.delayed(Duration.zero);
    expect(checks['a']!.summary, '2 из 2');
    expect(checks['a']!.finishedAt, isNotNull);
  });
}
