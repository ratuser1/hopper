import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/util/plural.dart';

void main() {
  group('Proxy.tryParse', () {
    test('socks5 с логином, паролем и названием', () {
      final p = Proxy.tryParse(
        'socks5://user:p%40ss@de1.example.net:1080#Мой',
      )!;
      expect(p.type, ProxyType.socks5);
      expect(p.host, 'de1.example.net');
      expect(p.port, 1080);
      expect(p.username, 'user');
      expect(p.password, 'p@ss');
      expect(p.name, 'Мой');
    });

    test('http без авторизации внутри текста', () {
      final p = Proxy.tryParse(
        'вот прокси: http://203.0.113.7:8080 пользуйся',
      )!;
      expect(p.type, ProxyType.http);
      expect(p.address, '203.0.113.7:8080');
      expect(p.hasAuth, isFalse);
    });

    test('мусор и неверный порт', () {
      expect(Proxy.tryParse('привет'), isNull);
      expect(Proxy.tryParse('socks5://1.2.3.4:70000'), isNull);
      expect(Proxy.tryParse('https://example.com'), isNull);
    });

    test('туда и обратно через toUri', () {
      const p = Proxy(
        id: 'x',
        type: ProxyType.socks5,
        host: 'h.net',
        port: 1,
        name: 'А Б',
        username: 'u',
        password: 'p:q',
      );
      final back = Proxy.tryParse(p.toUri())!;
      expect(back.name, 'А Б');
      expect(back.password, 'p:q');
    });

    test('parseAll', () {
      expect(Proxy.parseAll('socks5://a.b:1\nhttp://c.d:2, мусор').length, 2);
    });
  });

  test('plural', () {
    expect(appsCount(1), '1 приложение');
    expect(appsCount(3), '3 приложения');
    expect(appsCount(11), '11 приложений');
    expect(appsCount(22), '22 приложения');
  });
}
