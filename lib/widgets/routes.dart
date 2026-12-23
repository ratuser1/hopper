import 'package:material_ui/material_ui.dart';

import 'common.dart';

/// Settings slide in horizontally. The proxy editor rises from the bottom.
Route<T> slideRoute<T>(BuildContext context, Widget page) =>
    _route<T>(context, page, sheet: false);

Route<T> sheetRoute<T>(BuildContext context, Widget page) =>
    _route<T>(context, page, sheet: true);

Route<T> _route<T>(BuildContext context, Widget page, {required bool sheet}) =>
    PageRouteBuilder<T>(
      transitionDuration: Motion.duration(context, Motion.tabs),
      reverseTransitionDuration: Motion.duration(context, Motion.medium),
      fullscreenDialog: sheet,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (context, animation, _, child) {
        if (MediaQuery.disableAnimationsOf(context)) return child;
        final eased = animation.drive(CurveTween(curve: Motion.emphasized));
        return SlideTransition(
          position: Tween(
            begin: sheet ? const Offset(0, .07) : const Offset(.13, 0),
            end: Offset.zero,
          ).animate(eased),
          textDirection: Directionality.of(context),
          child: FadeTransition(opacity: eased, child: child),
        );
      },
    );
