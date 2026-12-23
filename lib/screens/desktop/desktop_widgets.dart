import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/hopper_theme.dart';
import '../../widgets/common.dart';

Future<void> copyLocalAddress(BuildContext context, String address) async {
  try {
    await Clipboard.setData(ClipboardData(text: address));
    if (context.mounted) {
      showHopperToast(context, 'Адрес скопирован · $address');
    }
  } on PlatformException {
    if (context.mounted) {
      showHopperToast(context, 'Не удалось скопировать адрес');
    }
  }
}

class DeskTitle extends StatelessWidget {
  const DeskTitle(this.text, {super.key, this.actions = const []});
  final String text;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: -.2,
            ),
          ),
        ),
        ...actions,
      ],
    ),
  );
}

class DeskButton extends StatelessWidget {
  const DeskButton(
    this.text,
    this.onTap, {
    super.key,
    this.icon,
    this.primary = false,
    this.height = 44,
  });
  final String text;
  final VoidCallback onTap;
  final IconData? icon;
  final bool primary;
  final double height;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = primary ? scheme.onPrimary : scheme.onSurface;
    return Pressable(
      onTap: onTap,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: primary ? scheme.primary : context.hopper.chip,
          borderRadius: BorderRadius.circular(primary ? 22 : 16),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
            ],
            Text(
              text,
              style: TextStyle(
                color: color,
                fontWeight: primary ? FontWeight.w800 : FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DeskNote extends StatelessWidget {
  const DeskNote({
    super.key,
    required this.text,
    required this.action,
    required this.onTap,
    required this.icon,
  });
  final String text, action;
  final VoidCallback onTap;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    return Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: c.chip,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: c.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          const SizedBox(width: 10),
          Pressable(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                action,
                style: TextStyle(
                  color: c.accentText,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
