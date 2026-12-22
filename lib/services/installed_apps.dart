import 'package:flutter/services.dart';

class InstalledApp {
  const InstalledApp({
    required this.name,
    required this.package,
    required this.isSystem,
    this.iconVersion = 0,
  });

  final String name;
  final String package;
  final bool isSystem;
  final int iconVersion;
}

/// Список установленных приложений — из Kotlin (MainActivity.kt).
abstract final class InstalledApps {
  static const _channel = MethodChannel('hopper/apps');
  static final _icons = <(String, int), Future<Uint8List?>>{};

  static Future<Uint8List?> icon(InstalledApp app) {
    final key = (app.package, app.iconVersion);
    final cached = _icons.remove(key);
    if (_icons.length >= 128) _icons.remove(_icons.keys.first);
    return _icons[key] = cached ?? _fetchIcon(app.package);
  }

  static Future<Uint8List?> _fetchIcon(String package) async {
    try {
      return await _channel.invokeMethod<Uint8List>('icon', package);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<List<InstalledApp>> load() async {
    final List<Map> raw;
    try {
      raw = await _channel.invokeListMethod<Map>('list') ?? const [];
    } on MissingPluginException {
      return const [];
    }
    final apps =
        raw
            .map(
              (m) => InstalledApp(
                name: (m['name'] as String?)?.trim().isNotEmpty == true
                    ? m['name'] as String
                    : m['package'] as String,
                package: m['package'] as String,
                iconVersion: m['iconVersion'] as int? ?? 0,
                isSystem: m['system'] as bool? ?? false,
              ),
            )
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
    return apps;
  }
}
