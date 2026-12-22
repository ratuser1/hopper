import 'dart:io';

import 'win_registry.dart';

class WinProgram {
  const WinProgram({required this.name, required this.exePath});

  final String name;
  final String exePath;

  /// Имя файла — по нему и выбираем (Telegram.exe, chrome.exe…).
  String get exe => exePath.split(RegExp(r'[\\/]')).last;
}

/// Установленные программы — из списка «Установка и удаление программ»
/// (ключи Uninstall). Берём только те, у которых иконка — это .exe.
abstract final class WindowsPrograms {
  static const _paths = [
    r'Software\Microsoft\Windows\CurrentVersion\Uninstall',
    r'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
  ];

  static List<WinProgram> list({List<String> extraExes = const []}) {
    final byExe = <String, WinProgram>{};
    for (final root in [WinRegistry.hkcu, WinRegistry.hklm]) {
      for (final path in _paths) {
        WinRegistry.open(root, path, (h) {
          for (final sub in WinRegistry.subkeys(h)) {
            WinRegistry.open(root, '$path\\$sub', (k) {
              if (WinRegistry.getDword(k, 'SystemComponent') == 1) return;
              final name = WinRegistry.getString(k, 'DisplayName')?.trim();
              final exe = _exeFromIcon(WinRegistry.getString(k, 'DisplayIcon'));
              if (name == null || name.isEmpty || exe == null) return;
              final p = WinProgram(name: name, exePath: exe);
              byExe.putIfAbsent(p.exe.toLowerCase(), () => p);
            });
          }
        });
      }
    }
    for (final path in extraExes) {
      final p = WinProgram(
        name: path
            .split(RegExp(r'[\\/]'))
            .last
            .replaceAll(RegExp(r'\.exe$', caseSensitive: false), ''),
        exePath: path,
      );
      byExe[p.exe.toLowerCase()] = p;
    }
    return byExe.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// "C:\…\app.exe",0  →  C:\…\app.exe (только существующие .exe, не деинсталляторы).
  static String? _exeFromIcon(String? icon) {
    if (icon == null || icon.isEmpty) return null;
    var s = icon.trim();
    final comma = s.lastIndexOf(',');
    if (comma > 0 && int.tryParse(s.substring(comma + 1).trim()) != null) {
      s = s.substring(0, comma);
    }
    s = s.replaceAll('"', '').trim();
    final lower = s.toLowerCase();
    if (!lower.endsWith('.exe')) return null;
    final file = lower.split(RegExp(r'[\\/]')).last;
    if (file.startsWith('unins') || file.contains('uninstall')) return null;
    return File(s).existsSync() ? s : null;
  }
}
