import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

// PROCESSENTRY32W, including the pointer-sized field before th32ModuleID.
final class _ProcessEntry extends Struct {
  @Uint32()
  external int size;
  @Uint32()
  external int usage;
  @Uint32()
  external int id;
  @UintPtr()
  external int heap;
  @Uint32()
  external int module;
  @Uint32()
  external int threads;
  @Uint32()
  external int parent;
  @Int32()
  external int priority;
  @Uint32()
  external int flags;
  @Array(260)
  external Array<Uint16> name;
}

class WinProcess {
  const WinProcess(this.id, this.path, this.started, {this.session = 0});
  final int id;
  final int session;
  final String path;
  final int started;
  String get key => path.split(r'\').last.toLowerCase();
}

/// Read process identities only. No command lines, environment or window titles.
abstract final class WindowsProcesses {
  static final _user = DynamicLibrary.open('user32.dll');
  static final _shell = _user.lookupFunction<IntPtr Function(), int Function()>(
    'GetShellWindow',
  );
  static final _windowProcess = _user
      .lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId');
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _snapshot = _kernel
      .lookupFunction<IntPtr Function(Uint32, Uint32), int Function(int, int)>(
        'CreateToolhelp32Snapshot',
      );
  static final _first = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<_ProcessEntry>),
        int Function(int, Pointer<_ProcessEntry>)
      >('Process32FirstW');
  static final _next = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<_ProcessEntry>),
        int Function(int, Pointer<_ProcessEntry>)
      >('Process32NextW');
  static final _open = _kernel
      .lookupFunction<
        IntPtr Function(Uint32, Int32, Uint32),
        int Function(int, int, int)
      >('OpenProcess');
  static final _close = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  static final _query = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
        int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)
      >('QueryFullProcessImageNameW');
  static final _session = _kernel
      .lookupFunction<
        Int32 Function(Uint32, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('ProcessIdToSessionId');
  static final _times = _kernel
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        ),
        int Function(
          int,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        )
      >('GetProcessTimes');

  static Map<int, int> parents() => using((arena) {
    final snapshot = _snapshot(2, 0); // TH32CS_SNAPPROCESS
    if (snapshot == -1) {
      throw const ProcessException('CreateToolhelp32Snapshot', []);
    }
    try {
      final result = <int, int>{};
      // Selecting the desktop shell must not select everything it launches.
      final shell = arena<Uint32>();
      final window = _shell();
      if (window != 0) _windowProcess(window, shell);
      final entry = arena<_ProcessEntry>();
      entry.ref.size = sizeOf<_ProcessEntry>();
      if (_first(snapshot, entry) == 0) {
        throw const ProcessException('Process32FirstW', []);
      }
      do {
        result[entry.ref.id] = entry.ref.parent == shell.value
            ? 0
            : entry.ref.parent;
      } while (_next(snapshot, entry) != 0);
      return result;
    } finally {
      _close(snapshot);
    }
  });

  static WinProcess? inspect(int id) => using((arena) {
    final handle = _open(0x1000, 0, id); // PROCESS_QUERY_LIMITED_INFORMATION
    if (handle == 0) return null;
    try {
      final session = arena<Uint32>();
      if (_session(id, session) == 0) return null;
      final length = arena<Uint32>()..value = 512;
      var path = arena<Uint16>(length.value).cast<Utf16>();
      if (_query(handle, 0, path, length) == 0) {
        length.value = 32768;
        path = arena<Uint16>(length.value).cast<Utf16>();
        if (_query(handle, 0, path, length) == 0) return null;
      }
      final times = arena<Uint64>(4);
      if (_times(handle, times, times + 1, times + 2, times + 3) == 0) {
        return null;
      }
      return WinProcess(
        id,
        path.toDartString(length: length.value),
        times.value,
        session: session.value,
      );
    } finally {
      _close(handle);
    }
  });

  static List<String> running() => using((arena) {
    final current = arena<Uint32>();
    final other = arena<Uint32>();
    if (_session(pid, current) == 0) {
      throw const ProcessException('ProcessIdToSessionId', []);
    }
    final paths = <String>[];
    for (final id in parents().keys) {
      if (id == 0 ||
          id == pid ||
          _session(id, other) == 0 ||
          other.value != current.value) {
        continue;
      }
      final image = inspect(id);
      if (image != null && image.key.endsWith('.exe')) paths.add(image.path);
    }
    return paths;
  });
}

/// Match a live ancestor without adding the helper's name to global rules.
/// A later process reusing a parent's PID is not part of this family.
class ProcessFamily {
  ProcessFamily(
    this.apps, {
    this.inspect = WindowsProcesses.inspect,
    this.parents = WindowsProcesses.parents,
  });
  final Set<String> apps;
  final WinProcess? Function(int) inspect;
  final Map<int, int> Function() parents;
  final _age = Stopwatch();
  Map<int, int> _parents = {};
  int _captured = 0;

  String? owner(int id) {
    final process = inspect(id);
    if (process == null || apps.isEmpty || apps.contains(process.key)) {
      return process?.path;
    }
    // FILETIME is in 100 ns ticks since 1601. A newly started helper must
    // never inherit an edge cached for an older process with the same PID.
    if (!_age.isRunning ||
        _age.elapsedMilliseconds >= 1000 ||
        process.started >= _captured) {
      _captured =
          (DateTime.now().microsecondsSinceEpoch + 11644473600000000) * 10;
      try {
        _parents = parents();
      } on ProcessException {
        _parents = {};
      }
      _age
        ..reset()
        ..start();
    }
    var child = process;
    final seen = {id};
    while (seen.length < 32) {
      final parentId = _parents[child.id];
      if (parentId == null || parentId == 0 || !seen.add(parentId)) break;
      final parent = inspect(parentId);
      if (parent == null ||
          parent.started > child.started ||
          parent.session != child.session) {
        break;
      }
      if (apps.contains(parent.key)) return parent.path;
      child = parent;
    }
    return process.path;
  }
}
