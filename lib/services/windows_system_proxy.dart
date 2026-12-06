import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Системный прокси Windows (тот, что в «Параметры → Сеть → Прокси»).
/// Пишем в HKCU\…\Internet Settings и сообщаем WinINET, что настройки поменялись.
abstract final class WindowsSystemProxy {
  static const _path =
      r'Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  /// Текущие настройки — чтобы вернуть их при отключении.
  static Map<String, Object?> read() => _withKey(
    (h) => {
      'enable': _getDword(h, 'ProxyEnable') ?? 0,
      'server': _getString(h, 'ProxyServer'),
      'override': _getString(h, 'ProxyOverride'),
    },
  );

  /// Направить систему в наш локальный мост.
  static void enable(String hostPort) {
    _withKey((h) {
      _setString(h, 'ProxyServer', hostPort);
      _setString(
        h,
        'ProxyOverride',
        '<local>;localhost;127.*;10.*;172.16.*;192.168.*',
      );
      _setDword(h, 'ProxyEnable', 1);
    });
    _notify();
  }

  /// Вернуть то, что было до нас.
  static void restore(Map<String, Object?> saved) {
    _withKey((h) {
      final server = saved['server'] as String?;
      final override = saved['override'] as String?;
      server == null
          ? _delete(h, 'ProxyServer')
          : _setString(h, 'ProxyServer', server);
      override == null
          ? _delete(h, 'ProxyOverride')
          : _setString(h, 'ProxyOverride', override);
      _setDword(h, 'ProxyEnable', (saved['enable'] as int?) ?? 0);
    });
    _notify();
  }

  // ---------- WinAPI ----------

  static final _advapi = DynamicLibrary.open('advapi32.dll');
  static final _wininet = DynamicLibrary.open('wininet.dll');

  static final _regOpenKeyEx = _advapi
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32, Pointer<IntPtr>),
        int Function(int, Pointer<Utf16>, int, int, Pointer<IntPtr>)
      >('RegOpenKeyExW');
  static final _regCloseKey = _advapi
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('RegCloseKey');
  static final _regQueryValueEx = _advapi
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Uint8>,
          Pointer<Uint32>,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Uint8>,
          Pointer<Uint32>,
        )
      >('RegQueryValueExW');
  static final _regSetValueEx = _advapi
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Uint32,
          Uint32,
          Pointer<Uint8>,
          Uint32,
        ),
        int Function(int, Pointer<Utf16>, int, int, Pointer<Uint8>, int)
      >('RegSetValueExW');
  static final _regDeleteValue = _advapi
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>),
        int Function(int, Pointer<Utf16>)
      >('RegDeleteValueW');
  static final _internetSetOption = _wininet
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Void>, Uint32),
        int Function(int, int, Pointer<Void>, int)
      >('InternetSetOptionW');

  static const _hkcu = 0x80000001;
  static const _keyRead = 0x20019, _keyWrite = 0x20006;
  static const _regSz = 1, _regDword = 4;

  static T _withKey<T>(T Function(int h) f) => using((arena) {
    final out = arena<IntPtr>();
    final rc = _regOpenKeyEx(
      _hkcu,
      _path.toNativeUtf16(allocator: arena),
      0,
      _keyRead | _keyWrite,
      out,
    );
    if (rc != 0) throw StateError('RegOpenKeyEx: $rc');
    try {
      return f(out.value);
    } finally {
      _regCloseKey(out.value);
    }
  });

  static int? _getDword(int h, String name) => using((arena) {
    final type = arena<Uint32>(), size = arena<Uint32>()..value = 4;
    final data = arena<Uint32>();
    final rc = _regQueryValueEx(
      h,
      name.toNativeUtf16(allocator: arena),
      nullptr,
      type,
      data.cast(),
      size,
    );
    return rc == 0 && type.value == _regDword ? data.value : null;
  });

  static String? _getString(int h, String name) => using((arena) {
    final n = name.toNativeUtf16(allocator: arena);
    final type = arena<Uint32>(), size = arena<Uint32>();
    if (_regQueryValueEx(h, n, nullptr, type, nullptr, size) != 0) return null;
    if (type.value != _regSz) return null;
    final buf = arena<Uint8>(size.value + 2);
    if (_regQueryValueEx(h, n, nullptr, type, buf, size) != 0) return null;
    return buf
        .cast<Utf16>()
        .toDartString(length: size.value ~/ 2)
        .replaceAll('\u0000', '');
  });

  static void _setString(int h, String name, String value) => using((arena) {
    final v = value.toNativeUtf16(allocator: arena);
    final rc = _regSetValueEx(
      h,
      name.toNativeUtf16(allocator: arena),
      0,
      _regSz,
      v.cast(),
      (value.length + 1) * 2,
    );
    if (rc != 0) throw StateError('RegSetValueEx $name: $rc');
  });

  static void _setDword(int h, String name, int value) => using((arena) {
    final v = arena<Uint32>()..value = value;
    final rc = _regSetValueEx(
      h,
      name.toNativeUtf16(allocator: arena),
      0,
      _regDword,
      v.cast(),
      4,
    );
    if (rc != 0) throw StateError('RegSetValueEx $name: $rc');
  });

  static void _delete(int h, String name) => using(
    (arena) => _regDeleteValue(h, name.toNativeUtf16(allocator: arena)),
  );

  /// INTERNET_OPTION_SETTINGS_CHANGED (39) + INTERNET_OPTION_REFRESH (37):
  /// браузеры подхватят новый прокси сразу, без перезапуска.
  static void _notify() {
    _internetSetOption(0, 39, nullptr, 0);
    _internetSetOption(0, 37, nullptr, 0);
  }
}
