import 'dart:ffi';

import 'win_registry.dart';

/// Системный прокси Windows (тот, что в «Параметры → Сеть → Прокси»).
/// Пишем в HKCU\…\Internet Settings и сообщаем WinINET, что настройки поменялись.
final class WindowsSystemProxy {
  const WindowsSystemProxy() : _path = _internetSettings;
  WindowsSystemProxy.forTests(int uniqueId)
    : _path = 'Software\\HopperTest-$uniqueId';

  final String _path;
  static const _internetSettings =
      r'Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  /// Текущие настройки — чтобы вернуть их при отключении.
  Map<String, Object?> read() =>
      WinRegistry.open(
        WinRegistry.hkcu,
        _path,
        (h) => {
          'enable': WinRegistry.getDword(h, 'ProxyEnable'),
          'server': WinRegistry.getString(h, 'ProxyServer'),
          'override': WinRegistry.getString(h, 'ProxyOverride'),
        },
      ) ??
      const {};

  /// Направить систему в наш локальный мост.
  void enable(String hostPort) {
    WinRegistry.create(WinRegistry.hkcu, _path, (h) {
      WinRegistry.setString(h, 'ProxyServer', hostPort);
      WinRegistry.setString(
        h,
        'ProxyOverride',
        '<local>;localhost;127.*;[::1];10.*;192.168.*;'
            '${List.generate(16, (i) => '172.${16 + i}.*').join(';')}',
      );
      WinRegistry.setDword(h, 'ProxyEnable', 1);
    });
    _notify();
  }

  /// Вернуть то, что было до нас.
  void restore(Map<String, Object?> saved) {
    WinRegistry.create(WinRegistry.hkcu, _path, (h) {
      final server = saved['server'] as String?;
      final override = saved['override'] as String?;
      server == null
          ? WinRegistry.delete(h, 'ProxyServer')
          : WinRegistry.setString(h, 'ProxyServer', server);
      override == null
          ? WinRegistry.delete(h, 'ProxyOverride')
          : WinRegistry.setString(h, 'ProxyOverride', override);
      final enable = saved['enable'] as int?;
      enable == null
          ? WinRegistry.delete(h, 'ProxyEnable')
          : WinRegistry.setDword(h, 'ProxyEnable', enable);
    });
    _notify();
  }

  static final _internetSetOption = DynamicLibrary.open('wininet.dll')
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Void>, Uint32),
        int Function(int, int, Pointer<Void>, int)
      >('InternetSetOptionW');

  /// INTERNET_OPTION_SETTINGS_CHANGED (39) + INTERNET_OPTION_REFRESH (37):
  /// браузеры подхватят новый прокси сразу, без перезапуска.
  void _notify() {
    if (_path != _internetSettings) return;
    _internetSetOption(0, 39, nullptr, 0);
    _internetSetOption(0, 37, nullptr, 0);
  }
}

/// Автозапуск вместе с Windows: `HKCU\…\Run\Hopper = "<exe>" --tray`.
abstract final class WindowsAutostart {
  static const _path = r'Software\Microsoft\Windows\CurrentVersion\Run';
  static const _name = 'Hopper';

  static void set(bool on, String exePath) {
    WinRegistry.create(WinRegistry.hkcu, _path, (h) {
      on
          ? WinRegistry.setString(h, _name, '"$exePath" --tray')
          : WinRegistry.delete(h, _name);
    });
  }
}
