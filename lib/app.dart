import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/desktop/desktop_shell.dart';
import 'screens/shell.dart';
import 'state/app_state.dart';
import 'theme/hopper_theme.dart';

class HopperApp extends StatefulWidget {
  const HopperApp({super.key, required this.state});

  final AppState state;

  @override
  State<HopperApp> createState() => _HopperAppState();
}

class _HopperAppState extends State<HopperApp> {
  AppState get state => widget.state;

  // Restore desktop proxy settings before the native window goes away.
  late final _lifecycle = AppLifecycleListener(
    onExitRequested: () async {
      if (Platform.isWindows || Platform.isLinux) {
        await state.disconnect();
        await state.flush();
      }
      return AppExitResponse.exit;
    },
  );

  @override
  void initState() {
    super.initState();
    _lifecycle; // создать слушатель
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => MaterialApp(
          title: 'Hopper',
          debugShowCheckedModeBanner: false,
          theme: HopperTheme.light,
          darkTheme: HopperTheme.dark,
          themeMode: state.themeMode,
          // Плавная смена светлой/тёмной темы.
          themeAnimationDuration: const Duration(milliseconds: 350),
          themeAnimationCurve: Curves.easeOutCubic,
          builder: (context, child) {
            final dark = Theme.of(context).brightness == Brightness.dark;
            // Прозрачные системные панели, иконки под цвет темы.
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarContrastEnforced: false,
                statusBarIconBrightness: dark
                    ? Brightness.light
                    : Brightness.dark,
                statusBarBrightness: dark ? Brightness.dark : Brightness.light,
                systemNavigationBarIconBrightness: dark
                    ? Brightness.light
                    : Brightness.dark,
              ),
              child: child!,
            );
          },
          home: Platform.isWindows || Platform.isLinux
              ? const DesktopShell()
              : const Shell(),
        ),
      ),
    );
  }
}
