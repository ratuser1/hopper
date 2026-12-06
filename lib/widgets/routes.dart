import 'package:material_ui/material_ui.dart';

import 'common.dart';

/// Экран «вглубь» (настройки): въезжает справа с проявлением.
Route<T> slideRoute<T>(Widget page) => PageRouteBuilder<T>(
  transitionDuration: Motion.slow,
  reverseTransitionDuration: Motion.medium,
  pageBuilder: (_, _, _) => page,
  transitionsBuilder: (_, a, _, child) {
    final curved = CurvedAnimation(
      parent: a,
      curve: Motion.emphasized,
      reverseCurve: Curves.easeIn,
    );
    return SlideTransition(
      position: Tween(
        begin: const Offset(0.18, 0),
        end: Offset.zero,
      ).animate(curved),
      child: FadeTransition(opacity: curved, child: child),
    );
  },
);

/// Модальный экран (новый прокси): поднимается снизу.
Route<T> sheetRoute<T>(Widget page) => PageRouteBuilder<T>(
  transitionDuration: Motion.slow,
  reverseTransitionDuration: Motion.medium,
  fullscreenDialog: true,
  pageBuilder: (_, _, _) => page,
  transitionsBuilder: (_, a, _, child) {
    final curved = CurvedAnimation(
      parent: a,
      curve: Motion.emphasized,
      reverseCurve: Curves.easeIn,
    );
    return SlideTransition(
      position: Tween(
        begin: const Offset(0, 0.12),
        end: Offset.zero,
      ).animate(curved),
      child: FadeTransition(opacity: curved, child: child),
    );
  },
);
