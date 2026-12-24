import 'proxy.dart';

/// No credentials, fragments or query strings are stored in check addresses.
class CheckTarget {
  const CheckTarget._(this.name, this.address);
  final String name;
  final String address;
  Uri get uri => Uri.parse(address);
  bool get tcp => uri.scheme == 'tcp';
  String get label => address.replaceFirst(RegExp(r'^(https|tcp)://'), '');

  static const presets = [
    CheckTarget._('Telegram', 'https://web.telegram.org'),
    CheckTarget._('YouTube', 'https://www.youtube.com'),
    CheckTarget._('Discord', 'https://discord.com'),
    CheckTarget._('ChatGPT', 'https://chatgpt.com'),
    CheckTarget._('Instagram', 'https://www.instagram.com'),
    CheckTarget._('Google', 'https://www.google.com'),
    CheckTarget._('GitHub', 'https://github.com'),
    CheckTarget._('Spotify', 'https://open.spotify.com'),
  ];

  static CheckTarget? parse(String raw, {String name = ''}) {
    final text = raw.trim();
    name = name.trim();
    if (text.isEmpty ||
        text.length > 512 ||
        name.length > 48 ||
        RegExp(r'[\s\\@?#\x00-\x1f\x7f]').hasMatch(text) ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
      return null;
    }
    final tcp = RegExp(r'^(\[[^\]]+\]|[^/:]+):\d+$').hasMatch(text);
    final input = text.contains('://')
        ? text
        : '${tcp ? "tcp" : "https"}://$text';
    try {
      final uri = Uri.tryParse(input);
      if (uri == null ||
          !const ['tcp', 'https', 'http'].contains(uri.scheme) ||
          !Proxy.validHost(uri.host) ||
          uri.host.contains('%') ||
          uri.userInfo.isNotEmpty ||
          uri.port < 1 ||
          uri.port > 65535 ||
          uri.authority.endsWith(':') ||
          input.endsWith(':') ||
          (uri.scheme == 'tcp' && (uri.path.isNotEmpty || !uri.hasPort))) {
        return null;
      }
      final canonical = uri.path == '/' ? uri.replace(path: '') : uri;
      return CheckTarget._(
        name.isEmpty ? canonical.host : name,
        canonical.toString(),
      );
    } on FormatException {
      return null;
    }
  }
}

class CheckSettings {
  CheckSettings({
    Iterable<CheckTarget> custom = const [],
    Iterable<String>? enabled,
    int seconds = 5,
  }) : custom = List.unmodifiable(custom),
       enabled = Set.unmodifiable(
         enabled ?? CheckTarget.presets.take(2).map((t) => t.address),
       ),
       seconds = timeouts.contains(seconds) ? seconds : 5;

  static const timeouts = [3, 5, 10, 15];
  final List<CheckTarget> custom;
  final Set<String> enabled;
  final int seconds;
  String get subtitle {
    final names = selected.map((t) => t.name).toList();
    if (names.isEmpty) return 'Выбрать адреса';
    if (names.length > 2) return 'Выбрано ${names.length} · $seconds с';
    return '${names.join(' и ')} · $seconds с';
  }

  List<CheckTarget> get selected => [
    for (final item in [...CheckTarget.presets, ...custom])
      if (enabled.contains(item.address)) item,
  ];

  Map<String, Object> toJson() => {
    'custom': {for (final item in custom) item.address: item.name},
    'enabled': enabled.toList(),
    'seconds': seconds,
  };

  static CheckSettings fromJson(Object? data) {
    if (data is! Map) return CheckSettings();
    final known = CheckTarget.presets.map((e) => e.address).toSet();
    final custom = <CheckTarget>[];
    if (data['custom'] case final Map items) {
      for (final entry in items.entries) {
        if (entry.key is! String || entry.value is! String) continue;
        final target = CheckTarget.parse(entry.key, name: entry.value);
        if (target != null && known.add(target.address)) custom.add(target);
      }
    }
    final enabled = data['enabled'];
    final seconds = data['seconds'];
    return CheckSettings(
      custom: custom,
      enabled: enabled is List
          ? enabled.whereType<String>().where(known.contains)
          : null,
      seconds: seconds is int ? seconds : 5,
    );
  }
}

enum CheckStatus { ok, limited, failed }

class CheckResult {
  const CheckResult(this.status, this.message, [this.ms]);
  final CheckStatus status;
  final String message;
  final int? ms;
  bool get ok => status == CheckStatus.ok;
}
