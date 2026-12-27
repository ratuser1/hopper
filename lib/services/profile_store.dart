import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One snapshot per update. VpnProfile.kt reads the same value when the
/// Android service starts without the Flutter activity (tile, boot, always-on).
class ProfileStore {
  ProfileStore(this._prefs);
  final SharedPreferences _prefs;
  static const key = 'hopper.state.v1';
  static const prefix = 'hopper-protected-v1:';
  static const _channel = MethodChannel('hopper/storage');

  bool get protected => _prefs.getString(key)?.startsWith(prefix) ?? false;

  Future<String?> read() async {
    final raw = _prefs.getString(key);
    if (raw == null || !raw.startsWith(prefix)) return raw;
    if (Platform.isAndroid || Platform.isLinux) {
      final result = await _channel.invokeMethod<String>('open', raw);
      if (result == null) throw StateError('Cannot open profile');
      return result;
    }
    if (!Platform.isWindows) throw UnsupportedError('Profile protection');
    final bytes = base64.decode(raw.substring(prefix.length));
    return Isolate.run(
      () => utf8.decode(_Dpapi.convert(bytes, protect: false)),
    );
  }

  Future<bool> save(String json, {required bool sensitive}) async {
    if (!sensitive) return _prefs.setString(key, json);
    if (Platform.isAndroid || Platform.isLinux) {
      final sealed = await _channel.invokeMethod<String>('seal', json);
      if (sealed == null || !sealed.startsWith(prefix)) return false;
      return _prefs.setString(key, sealed);
    }
    if (!Platform.isWindows) throw UnsupportedError('Profile protection');
    final encoded = await Isolate.run(
      () => base64.encode(_Dpapi.convert(utf8.encode(json), protect: true)),
    );
    return _prefs.setString(key, '$prefix$encoded');
  }
}

final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

// Both DPAPI calls accept a null description, entropy, reserved and prompt.
// The user scope is intentional, so the data is not shared across accounts.
typedef _CryptNative = Int32 Function(
  Pointer<_Blob>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Uint32,
  Pointer<_Blob>,
);
typedef _CryptDart = int Function(
  Pointer<_Blob>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  int,
  Pointer<_Blob>,
);

abstract final class _Dpapi {
  static final _dll = DynamicLibrary.open('crypt32.dll');
  static final _seal = _dll.lookupFunction<_CryptNative, _CryptDart>(
    'CryptProtectData',
  );
  static final _open = _dll.lookupFunction<_CryptNative, _CryptDart>(
    'CryptUnprotectData',
  );
  static final _free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');

  static Uint8List convert(Uint8List bytes, {required bool protect}) =>
      using((arena) {
        final input = arena<_Blob>(), output = arena<_Blob>();
        final buffer = arena<Uint8>(bytes.length);
        final data = buffer.asTypedList(bytes.length)..setAll(0, bytes);
        input.ref
          ..length = bytes.length
          ..data = buffer;
        const noUi = 1; // CRYPTPROTECT_UI_FORBIDDEN
        try {
          if ((protect ? _seal : _open)(
                input,
                nullptr,
                nullptr,
                nullptr,
                nullptr,
                noUi,
                output,
              ) ==
              0) {
            throw StateError('Windows DPAPI failed');
          }
          final result = output.ref.data.asTypedList(output.ref.length);
          try {
            return Uint8List.fromList(result);
          } finally {
            result.fillRange(0, result.length, 0);
            _free(output.ref.data.cast());
          }
        } finally {
          data.fillRange(0, data.length, 0);
        }
      });
}
