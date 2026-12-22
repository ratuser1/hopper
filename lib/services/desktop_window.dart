import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/proxy.dart';
import '../state/app_state.dart';

/// The tray is hosted by a second Flutter view. Only presentation data is sent
/// to it. All mutations and the network session stay in the main isolate.
abstract final class DesktopWindow {
  static const channel = MethodChannel('hopper/window');
  static bool _quitting = false;

  static Future<void> command(String method) =>
      channel.invokeMethod<void>(method);

  static Future<void> attach(AppState state) async {
    Future<void> quit() async {
      if (_quitting) return;
      _quitting = true;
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
    void update() {
      if (_quitting) return;
      channel.invokeMethod<void>('snapshot', {
        'status': state.status.name,
        'server': state.selected?.title,
        'mode': state.connectMode.label,
        'theme': state.themeMode.name,
        'error': state.lastError,
        'id': state.selected?.id,
        'proxies': [
          for (final proxy in state.proxies)
            {
              'id': proxy.id,
              'title': proxy.title,
              'ping': pingLabel(state.pingOf(proxy.id)),
            },
        ],
      }).ignore();
    }

    state.addListener(update);
    update();
    if (state.autostart && state.selected != null && state.lastError == null) {
      unawaited(state.connect());
    }
  }

  static String pingLabel(PingResult? ping) => switch (ping) {
    PingOk(:final ms) => '$ms мс',
    PingPending() => '…',
    PingFailed() => 'нет ответа',
    _ => '',
  };

  static String get executable => Platform.resolvedExecutable;
}
