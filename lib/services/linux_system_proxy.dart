import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Only GNOME sessions use these settings. Other desktops can always use
/// the mixed listener, without writing unrelated desktop preferences.
class LinuxSystemProxy {
  LinuxSystemProxy(this._prefs, {String? desktop, this.environment = const {}})
    : available = (desktop ?? Platform.environment['XDG_CURRENT_DESKTOP'] ?? '')
          .toLowerCase()
          .split(':')
          .contains('gnome');

  final SharedPreferences _prefs;
  final bool available;
  final Map<String, String> environment;
  static const _backupKey = 'hopper.linux.proxyBackup';
  static const _schema = 'org.gnome.system.proxy';

  // These are GVariant literals as returned by gsettings. Never read or
  // replace credentials stored in GNOME. Disable authentication for localhost.
  static Map<String, String> _values(int port) => {
    'http.use-authentication': 'false',
    for (final type in ['http', 'https', 'socks']) ...{
      '$type.host': "'127.0.0.1'",
      '$type.port': '$port',
    },
    'mode': "'manual'",
  };

  Future<String> _run(String operation, String key, [String? value]) async {
    final parts = key.split('.');
    final schema = parts.length == 1 ? _schema : '$_schema.${parts.first}';
    final result = await Process.run(
      'gsettings',
      [operation, schema, parts.last, ?value],
      environment: {...environment, 'LC_ALL': 'C'},
    );
    if (result.exitCode != 0) throw StateError('Ошибка настроек GNOME');
    return (result.stdout as String).trim();
  }

  Future<String?> enable(int port) async {
    if (!available) return 'Для этого рабочего стола доступен режим «Прокси»';
    if (_prefs.containsKey(_backupKey)) return null;
    final values = _values(port);
    final saved = <String, String>{};
    try {
      for (final key in values.keys) {
        saved[key] = await _run('get', key);
      }
      if (!await _prefs.setString(
        _backupKey,
        jsonEncode({'port': port, 'saved': saved}),
      )) {
        return 'Не удалось сохранить настройки GNOME';
      }
      // Activate manual mode last. A failed write is rolled back by stop().
      for (final entry in values.entries) {
        if (saved[entry.key] == entry.value) continue;
        await _run('set', entry.key, entry.value);
        if (await _run('get', entry.key) != entry.value) {
          throw StateError('GNOME не применил настройки');
        }
      }
      return null;
    } catch (_) {
      return 'Не удалось включить системный прокси GNOME. Используйте режим «Прокси».';
    }
  }

  Future<void> restore() async {
    final raw = _prefs.getString(_backupKey);
    if (raw == null) return;
    final data = jsonDecode(raw) as Map;
    final installed = _values(data['port'] as int);
    final saved = data['saved'] as Map;
    // Do not undo edits made by the user or another application while active.
    final changed = <String>{};
    for (final entry in installed.entries) {
      final current = await _run('get', entry.key);
      if (current != entry.value && current != saved[entry.key]) {
        changed.add(entry.key);
      }
    }
    for (final key in installed.keys.toList().reversed) {
      if (changed.contains(key) || saved[key] == installed[key]) continue;
      if (key == 'mode' &&
          changed.any((k) => k.endsWith('.host') || k.endsWith('.port'))) {
        continue;
      }
      final group = key.split('.').first;
      if (changed.contains('$group.host') || changed.contains('$group.port')) {
        continue;
      }
      await _run('set', key, saved[key] as String);
      if (await _run('get', key) != saved[key]) {
        throw StateError('Проверьте системный прокси GNOME');
      }
    }
    await _prefs.remove(_backupKey);
  }
}
