/// Тип прокси-сервера.
enum ProxyType {
  socks5('SOCKS5', 'socks5'),
  http('HTTP', 'http');

  const ProxyType(this.label, this.scheme);

  final String label;
  final String scheme;

  static ProxyType fromScheme(String s) =>
      ProxyType.values.firstWhere((t) => t.scheme == s, orElse: () => socks5);
}

/// Один сохранённый прокси.
class Proxy {
  const Proxy({
    required this.id,
    required this.type,
    required this.host,
    required this.port,
    this.name = '',
    this.username = '',
    this.password = '',
  });

  final String id;
  final ProxyType type;
  final String host;
  final int port;
  final String name;
  final String username;
  final String password;

  /// Название для показа: своё или адрес.
  String get title => name.trim().isEmpty ? host : name.trim();

  String get address => '$host:$port';

  bool get hasAuth => username.isNotEmpty || password.isNotEmpty;

  /// socks5://user:pass@host:port#name
  String toUri() {
    final auth = hasAuth
        ? '${Uri.encodeComponent(username)}:${Uri.encodeComponent(password)}@'
        : '';
    final frag = name.trim().isEmpty ? '' : '#${Uri.encodeComponent(name)}';
    return '${type.scheme}://$auth$address$frag';
  }

  Proxy copyWith({
    ProxyType? type,
    String? host,
    int? port,
    String? name,
    String? username,
    String? password,
  }) => Proxy(
    id: id,
    type: type ?? this.type,
    host: host ?? this.host,
    port: port ?? this.port,
    name: name ?? this.name,
    username: username ?? this.username,
    password: password ?? this.password,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.scheme,
    'host': host,
    'port': port,
    'name': name,
    'username': username,
    'password': password,
  };

  factory Proxy.fromJson(Map<String, Object?> j) => Proxy(
    id: j['id'] as String,
    type: ProxyType.fromScheme(j['type'] as String? ?? 'socks5'),
    host: j['host'] as String,
    port: j['port'] as int,
    name: j['name'] as String? ?? '',
    username: j['username'] as String? ?? '',
    password: j['password'] as String? ?? '',
  );

  static final _uriRe = RegExp(
    r'(socks5h?|socks|https?)://(?:([^:@\s/]*)(?::([^@\s/]*))?@)?([\w.\-]+|\[[0-9a-fA-F:]+\]):(\d{1,5})(?:#(\S*))?',
    caseSensitive: false,
  );

  /// Ищет в тексте первую ссылку вида socks5://… или http://… с портом.
  /// Возвращает прокси без id (id назначит хранилище) или null.
  static Proxy? tryParse(String text) {
    final m = _uriRe.firstMatch(text.trim());
    if (m == null) return null;
    final scheme = m.group(1)!.toLowerCase();
    final port = int.tryParse(m.group(5)!);
    if (port == null || port < 1 || port > 65535) return null;
    String dec(String? s) {
      if (s == null) return '';
      try {
        return Uri.decodeComponent(s);
      } catch (_) {
        return s;
      }
    }

    var host = m.group(4)!;
    if (host.startsWith('[')) host = host.substring(1, host.length - 1);
    return Proxy(
      id: '',
      type: scheme.startsWith('http') ? ProxyType.http : ProxyType.socks5,
      host: host,
      port: port,
      username: dec(m.group(2)),
      password: dec(m.group(3)),
      name: dec(m.group(6)),
    );
  }

  /// Все ссылки из текста (для импорта списком).
  static List<Proxy> parseAll(String text) =>
      text.split(RegExp(r'[\s,;]+')).map(tryParse).whereType<Proxy>().toList();
}

/// Результат проверки прокси.
sealed class PingResult {
  const PingResult();
}

class PingPending extends PingResult {
  const PingPending();
}

class PingOk extends PingResult {
  const PingOk(this.ms);
  final int ms;
}

class PingFailed extends PingResult {
  const PingFailed();
}
