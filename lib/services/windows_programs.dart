import 'dart:io';

import 'win_registry.dart';
import 'windows_processes.dart';

class WinProgram {
  const WinProgram({
    required this.name,
    required this.exePath,
    this.processes = 0,
  });

  factory WinProgram.fromPath(String path) {
    final file = path.split(RegExp(r'[\\/]')).last;
    final title = file.replaceFirst(
      RegExp(r'\.exe$', caseSensitive: false),
      '',
    );
    return WinProgram(name: title.isEmpty ? file : title, exePath: path);
  }

  final String name;
  final String exePath;
  final int processes;
  bool get running => processes > 0;
  String get key => exe.toLowerCase();
  String get subtitle {
    if (!running) return exe;
    final word = switch (processes % 100) {
      >= 11 && <= 14 => 'процессов',
      _ when processes % 10 == 1 => 'процесс',
      _ when processes % 10 >= 2 && processes % 10 <= 4 => 'процесса',
      _ => 'процессов',
    };
    return '$exe · $processes $word';
  }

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

  static List<WinProgram> installed() {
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
    return byExe.values.toList();
  }

  static List<String> running() =>
      Platform.isWindows ? WindowsProcesses.running() : [];

  /// Same key as the tunnel. A portable selection remains editable after exit.
  static List<WinProgram> merge({
    required Iterable<WinProgram> installed,
    required Iterable<String> running,
    Iterable<String> extraExes = const [],
    Iterable<String> selected = const [],
  }) {
    final byExe = {for (final p in installed) p.key: p};
    for (final path in extraExes) {
      final p = WinProgram.fromPath(path);
      byExe[p.key] = p;
    }
    for (final path in running) {
      final p = WinProgram.fromPath(path);
      final old = byExe[p.key];
      byExe[p.key] = WinProgram(
        name: old?.name ?? p.name,
        exePath: old?.running == true ? old!.exePath : path,
        processes: (old?.processes ?? 0) + 1,
      );
    }
    for (final name in selected) {
      final p = WinProgram.fromPath(name);
      if (p.key.endsWith('.exe')) byExe.putIfAbsent(p.key, () => p);
    }
    return byExe.values.toList()..sort((a, b) {
      if (a.running != b.running) return a.running ? -1 : 1;
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName == 0 ? a.key.compareTo(b.key) : byName;
    });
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
