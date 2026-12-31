import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/services/tun_policy.dart';
import 'package:hopper/services/windows_processes.dart';
import 'package:hopper/services/windows_programs.dart';
import 'package:hopper/state/app_state.dart';

void main() {
  test('running, installed, manually added and offline rules share one row per exe', () {
    final rows = WindowsPrograms.merge(
      installed: const [
        WinProgram(name: 'Notebook', exePath: r'C:\Tools\Note.exe'),
      ],
      running: [
        ...List.filled(6, r'C:\Tools\Note.exe'),
        r'C:\Tools\NOTE.EXE',
        r'C:\Portable\Chat.exe',
      ],
      extraExes: const [r'C:\Portable\Chat.exe'],
      selected: const ['note.exe', 'offline.exe'],
    );
    expect(rows.map((p) => p.name), ['Chat', 'Notebook', 'offline']);
    expect(rows.first.subtitle, 'Chat.exe · 1 процесс');
    expect(rows[1].subtitle, 'Note.exe · 7 процессов');
    expect(rows.last.running, isFalse);
  });

  test('helper follows only its own live parent, including grandchildren', () {
    final processes = {
      1: const WinProcess(1, r'C:\Apps\Office.exe', 1),
      2: const WinProcess(2, r'C:\Apps\Agent.exe', 2),
      3: const WinProcess(3, r'C:\Windows\helper.exe', 3),
      4: const WinProcess(4, r'C:\Windows\helper.exe', 4),
      5: const WinProcess(5, r'C:\Apps\Different.exe', 2),
    };
    const selected = {'office.exe'};
    final family = ProcessFamily(
      selected,
      inspect: (id) => processes[id],
      parents: () => {2: 1, 3: 2, 4: 5, 5: 4},
    );
    for (final mode in [AppsMode.only, AppsMode.except]) {
      bool proxied(int id) => TunPolicy(
        mode: mode,
        apps: selected,
        owner: (_, _, _) => family.owner(id),
      ).throughProxy(udp: false, v6: false, endpoints: Uint8List(12));
      expect(proxied(1), mode == AppsMode.only);
      expect(proxied(3), mode == AppsMode.only);
      expect(proxied(4), mode == AppsMode.except);
      expect(proxied(42), mode == AppsMode.except);
    }
    processes[1] = const WinProcess(1, r'C:\Apps\Office.exe', 1, session: 2);
    expect(family.owner(3), processes[3]!.path, reason: 'different session');
    processes[1] = const WinProcess(1, r'C:\Apps\Office.exe', 9);
    expect(family.owner(3), processes[3]!.path, reason: 'PID reused');
    processes.remove(2);
    expect(family.owner(3), processes[3]!.path);
  });

  test(
    'Windows snapshot discovers a real child without a registry entry',
    () async {
      final child = await Process.start('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Start-Sleep -Seconds 20',
      ]);
      addTearDown(() async {
        child.kill();
        await child.exitCode;
      });
      final info = WindowsProcesses.inspect(child.pid)!;
      expect(info.key, 'powershell.exe');
      expect(WindowsProcesses.parents()[child.pid], pid);
      expect(WindowsProcesses.running(), contains(info.path));
      final parent = WindowsProcesses.inspect(pid)!;
      expect(ProcessFamily({parent.key}).owner(child.pid), parent.path);
    },
    skip: !Platform.isWindows,
  );
}
