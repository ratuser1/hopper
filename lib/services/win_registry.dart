import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Минимальная обёртка над реестром Windows (advapi32) — без внешних программ.
abstract final class WinRegistry {
  // Windows defines predefined HKEYs as sign-extended 32-bit LONGs.
  static const hkcu = -2147483647;
  static const hklm = -2147483646;

  static const _keyRead = 0x20019, _keyWrite = 0x20006;
  static const _wow64_64 = 0x0100;
  static const _regSz = 1, _regExpandSz = 2, _regDword = 4;

  /// Открыть ключ и что-то с ним сделать. null — ключа нет / нет доступа.
  static T? open<T>(
    int root,
    String path,
    T Function(int key) f, {
    bool write = false,
  }) => using((arena) {
    final out = arena<IntPtr>();
    final rc = _regOpenKeyEx(
      root,
      path.toNativeUtf16(allocator: arena),
      0,
      (write ? _keyRead | _keyWrite : _keyRead) | _wow64_64,
      out,
    );
    if (rc != 0) return null;
    try {
      return f(out.value);
    } finally {
      _regCloseKey(out.value);
    }
  });

  /// Создать (или открыть) ключ на запись.
  static T create<T>(int root, String path, T Function(int key) f) =>
      using((arena) {
        final out = arena<IntPtr>();
        final rc = _regCreateKeyEx(
          root,
          path.toNativeUtf16(allocator: arena),
          0,
          nullptr,
          0,
          _keyRead | _keyWrite,
          nullptr,
          out,
          nullptr,
        );
        if (rc != 0) throw StateError('RegCreateKeyEx $path: $rc');
        try {
          return f(out.value);
        } finally {
          _regCloseKey(out.value);
        }
      });

  static int? getDword(int key, String name) => using((arena) {
    final type = arena<Uint32>(), size = arena<Uint32>()..value = 4;
    final data = arena<Uint32>();
    final rc = _regQueryValueEx(
      key,
      name.toNativeUtf16(allocator: arena),
      nullptr,
      type,
      data.cast(),
      size,
    );
    return rc == 0 && type.value == _regDword ? data.value : null;
  });

  static String? getString(int key, String name) => using((arena) {
    final n = name.toNativeUtf16(allocator: arena);
    final type = arena<Uint32>(), size = arena<Uint32>();
    if (_regQueryValueEx(key, n, nullptr, type, nullptr, size) != 0) {
      return null;
    }
    if (type.value != _regSz && type.value != _regExpandSz) return null;
    final buf = arena<Uint8>(size.value + 2);
    if (_regQueryValueEx(key, n, nullptr, type, buf, size) != 0) return null;
    return buf
        .cast<Utf16>()
        .toDartString(length: size.value ~/ 2)
        .replaceAll('\u0000', '');
  });

  static void setString(int key, String name, String value) => using((arena) {
    final v = value.toNativeUtf16(allocator: arena);
    final rc = _regSetValueEx(
      key,
      name.toNativeUtf16(allocator: arena),
      0,
      _regSz,
      v.cast(),
      (value.length + 1) * 2,
    );
    if (rc != 0) throw StateError('RegSetValueEx $name: $rc');
  });

  static void setDword(int key, String name, int value) => using((arena) {
    final v = arena<Uint32>()..value = value;
    final rc = _regSetValueEx(
      key,
      name.toNativeUtf16(allocator: arena),
      0,
      _regDword,
      v.cast(),
      4,
    );
    if (rc != 0) throw StateError('RegSetValueEx $name: $rc');
  });

  static void delete(int key, String name) => using((arena) {
    final rc = _regDeleteValue(key, name.toNativeUtf16(allocator: arena));
    if (rc != 0 && rc != 2) throw StateError('RegDeleteValue $name: $rc');
  });

  /// Имена подключей.
  static List<String> subkeys(int key) => using((arena) {
    final out = <String>[];
    final buf = arena<Uint16>(256);
    final len = arena<Uint32>();
    for (var i = 0; ; i++) {
      len.value = 256;
      final rc = _regEnumKeyEx(
        key,
        i,
        buf.cast(),
        len,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
      );
      if (rc != 0) break; // 259 = ERROR_NO_MORE_ITEMS
      out.add(buf.cast<Utf16>().toDartString(length: len.value));
    }
    return out;
  });

  // ---------- advapi32 ----------

  static final _advapi = DynamicLibrary.open('advapi32.dll');

  static final _regOpenKeyEx = _advapi
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32, Pointer<IntPtr>),
        int Function(int, Pointer<Utf16>, int, int, Pointer<IntPtr>)
      >('RegOpenKeyExW');
  static final _regCreateKeyEx = _advapi
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Uint32,
          Pointer<Utf16>,
          Uint32,
          Uint32,
          Pointer<Void>,
          Pointer<IntPtr>,
          Pointer<Uint32>,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          int,
          Pointer<Utf16>,
          int,
          int,
          Pointer<Void>,
          Pointer<IntPtr>,
          Pointer<Uint32>,
        )
      >('RegCreateKeyExW');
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
  static final _regEnumKeyEx = _advapi
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Uint32,
          Pointer<Utf16>,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Utf16>,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(
          int,
          int,
          Pointer<Utf16>,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Utf16>,
          Pointer<Uint32>,
          Pointer<Void>,
        )
      >('RegEnumKeyExW');
}
