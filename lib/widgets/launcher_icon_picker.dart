import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import 'common.dart';

class LauncherIconPicker extends StatelessWidget {
  const LauncherIconPicker({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    Widget option(bool dark) {
      final selected = s.darkIcon == dark;
      final label = dark ? 'Тёмный' : 'Светлый';
      final radius = BorderRadius.circular(HopperRadius.field);
      return Expanded(
        child: Semantics(
          selected: selected,
          button: true,
          inMutuallyExclusiveGroup: true,
          child: Material(
            color: selected ? scheme.primary : c.card,
            borderRadius: radius,
            animationDuration: Motion.duration(context, Motion.fast),
            child: InkWell(
              borderRadius: radius,
              onTap: () async {
                try {
                  await s.setDarkIcon(dark);
                } on PlatformException {
                  if (context.mounted) {
                    showHopperToast(
                      context,
                      'Не удалось изменить значок Hopper',
                    );
                  }
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Image.asset(
                      dark
                          ? 'assets/icons/launcher_dark.png'
                          : 'assets/icons/launcher.png',
                      width: 34,
                      height: 34,
                      excludeFromSemantics: true,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: selected ? scheme.onPrimary : scheme.onSurface,
                          fontWeight: selected
                              ? FontWeight.w800
                              : FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [option(false), const SizedBox(width: 8), option(true)],
    );
  }
}
