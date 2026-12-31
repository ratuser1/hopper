import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/proxy.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import 'windows_tun.dart';

/// The native tray receives presentation data only. The main isolate owns
/// the network session, including when the main window is hidden.
abstract final class DesktopWindow {
  static const channel = MethodChannel('hopper/window');
  static bool _quitting = false;
  static bool _canElevate = false;
  static bool get canElevate => _canElevate;

  static Future<bool> restartElevated(AppState state) async {
    if (!_canElevate || _quitting || !await state.flush()) return false;
    try {
      return await channel.invokeMethod<bool>('restartElevated') == true;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> command(String method) =>
      channel.invokeMethod<void>(method);

  static Future<void> attach(AppState state) async {
    _canElevate = Platform.isWindows && !WindowsTun.isAdmin;
    state.windowsUpdates?.schedule();
    final tray = _TrayUpdates(state);
    Future<void> quit() async {
      if (_quitting) return;
      _quitting = true;
      state.removeListener(tray.update);
      WidgetsBinding.instance.removeObserver(tray);
      await state.disconnect();
      await state.flush();
      await command('quit');
    }

    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'close':
          if (state.closeToTray &&
              await channel.invokeMethod<bool>('hide') == true) {
            return;
          }
          await quit();
        case 'quit':
          await quit();
        case 'toggle':
          if (state.selected == null) {
            await command('show');
          } else {
            state.toggleConnection();
          }
        case 'select':
          state.select(call.arguments as String);
      }
    });
    WidgetsBinding.instance.addObserver(tray);
    state.addListener(tray.update);
    tray.update();
    if (state.autostart && state.selected != null && state.lastError == null) {
      unawaited(state.connect());
    }
  }

  static Map<String, Object> traySnapshot(AppState state, Brightness system) {
    final dark = switch (state.themeMode) {
      ThemeMode.light => false,
      ThemeMode.dark => true,
      ThemeMode.system => system == Brightness.dark,
    };
    final colors = dark ? HopperPalette.dark : HopperPalette.light;
    final selected = state.selected;
    final detail = selected == null
        ? 'Добавьте прокси'
        : state.connectMode == ConnectMode.local
        ? 'Прокси · ${state.localEndpoint}'
        : '${selected.title} · ${state.connectMode.label}';
    return {
      'darkIcon': state.darkIcon,
      'title': statusLabel(state.status),
      'detail': state.lastError ?? detail,
      'error': state.lastError != null,
      'active': state.status != ConnectionStatus.off,
      'card': colors.card.toARGB32(),
      'bg': colors.bg.toARGB32(),
      'chip': colors.chip.toARGB32(),
      'line': colors.line.toARGB32(),
      'off': colors.off.toARGB32(),
      'text': colors.text.toARGB32(),
      'muted': colors.muted.toARGB32(),
      'accent': colors.accent.toARGB32(),
      'onAccent': colors.onAccent.toARGB32(),
      'warn': colors.warnText.toARGB32(),
      'proxies': [
        for (final proxy in state.proxies)
          {
            'id': proxy.id,
            'title': proxy.title,
            'selected': identical(proxy, selected),
            'ping': pingLabel(state.pingOf(proxy.id)),
            'failed': state.pingOf(proxy.id) is PingFailed,
          },
      ],
    };
  }

  static String statusLabel(ConnectionStatus status) => switch (status) {
    ConnectionStatus.off => 'Отключено',
    ConnectionStatus.on => 'Подключено',
    ConnectionStatus.connecting => 'Подключаемся…',
  };

  static String pingLabel(PingResult? ping) => switch (ping) {
    PingOk(:final ms) => '$ms мс',
    PingPending() => '…',
    PingFailed() => 'нет ответа',
    _ => '',
  };

  static String get executable => Platform.resolvedExecutable;
}

class _TrayUpdates with WidgetsBindingObserver {
  _TrayUpdates(this.state);
  final AppState state;

  void update() {
    final brightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    DesktopWindow.channel
        .invokeMethod<void>(
          'snapshot',
          DesktopWindow.traySnapshot(state, brightness),
        )
        .ignore();
  }

  @override
  void didChangePlatformBrightness() {
    if (state.themeMode == ThemeMode.system) update();
  }
}
