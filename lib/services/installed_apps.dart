import 'dart:io';

import 'package:flutter/services.dart';

class InstalledApp {
  const InstalledApp({
    required this.name,
    required this.package,
    required this.isSystem,
  });

  final String name;
  final String package;
  final bool isSystem;
}

/// Список установленных приложений — из Kotlin (MainActivity.kt).
abstract final class InstalledApps {
  static const _channel = MethodChannel('hopper/apps');

  static Future<List<InstalledApp>> load() async {
    if (!Platform.isAndroid) return const [];
    final raw = await _channel.invokeListMethod<Map>('list') ?? const [];
    final apps =
        raw
            .map(
              (m) => InstalledApp(
                name: (m['name'] as String?)?.trim().isNotEmpty == true
                    ? m['name'] as String
                    : m['package'] as String,
                package: m['package'] as String,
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
