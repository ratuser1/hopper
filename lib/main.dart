import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'models/proxy.dart';
import 'screens/desktop/tray.dart';
import 'services/desktop_window.dart';
import 'services/local_bridge.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final state = await AppState.load();
  if (Platform.isWindows) await DesktopWindow.attach(state);
  runApp(HopperApp(state: state));
}

@pragma('vm:entry-point')
void trayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HopperTray());
}

/// Entry point for the Android foreground service. It has no Activity or UI.
@pragma('vm:entry-point')
Future<void> vpnMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('hopper/bridge');
  try {
    final data = await channel.invokeMethod<String>('chain');
    final chain = (jsonDecode(data!) as List)
        .map((e) => Proxy.fromJson((e as Map).cast<String, Object?>()))
        .toList();
    final random = Random.secure();
    final secret = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final port = await LocalBridge(secret: secret).start(chain);
    await channel.invokeMethod(
      'ready',
      jsonEncode({
        'address': '127.0.0.1',
        'port': port,
        'username': 'hopper',
        'password': secret,
        'udp': 'udp',
      }),
    );
  } catch (_) {
    await channel.invokeMethod('failed');
  }
}
