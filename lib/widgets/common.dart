import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';

import '../theme/hopper_theme.dart';

/// Единые скорости и кривые анимаций.
abstract final class Motion {
  static const fast = Duration(milliseconds: 160);
  static const medium = Duration(milliseconds: 260);
  static const tabs = Duration(milliseconds: 300);
  static const slow = Duration(milliseconds: 420);
  static const curve = Curves.easeOutCubic;
  static const spring = Curves.easeOutBack;
  static const emphasized = Cubic(0.2, 0.0, 0, 1.0); // M3 emphasized

  static Duration duration(BuildContext context, Duration normal) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

  // AnimatedSize cannot finish synchronously during its own layout pass.
  static Widget resize({
    required Duration duration,
    required Curve curve,
    Alignment alignment = Alignment.center,
    required Widget child,
  }) => duration == Duration.zero
      ? child
      : AnimatedSize(
          duration: duration,
          curve: curve,
          alignment: alignment,
          child: child,
        );
}

/// Обёртка «нажимается»: лёгкое уменьшение при касании + тактильный отклик.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.97,
    this.haptic = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool haptic;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        onTap: widget.onTap == null
            ? null
            : () {
                if (widget.haptic) HapticFeedback.selectionClick();
                widget.onTap!();
              },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _set(false);
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              },
        child: AnimatedScale(
          scale: _down && !MediaQuery.disableAnimationsOf(context)
              ? widget.scale
              : 1,
          duration: _down ? Motion.fast : Motion.medium,
          curve: _down ? Curves.easeOut : Motion.spring,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Круглая бежевая кнопка 44×44 в шапке (настройки, крестик, назад).
class CircleButton extends StatelessWidget {
  const CircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.child,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String tooltip;

  /// Можно подменить иконку (например, крутящуюся).
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    return Semantics(
      button: true,
      label: tooltip,
      child: Pressable(
        onTap: onTap,
        scale: 0.9,
        child: Container(
          width: HopperSize.iconButton,
          height: HopperSize.iconButton,
          decoration: BoxDecoration(color: c.chip, shape: BoxShape.circle),
          alignment: Alignment.center,
          child:
              child ??
              Icon(
                icon,
                size: HopperSize.icon,
                color: Theme.of(context).colorScheme.onSurface,
              ),
        ),
      ),
    );
  }
}

/// Кремовая карточка-группа со скруглением 24 и разделителями между строками.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(Container(height: 1, color: c.divider));
      rows.add(children[i]);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(HopperRadius.card),
      child: ColoredBox(
        color: c.card,
        child: Column(mainAxisSize: MainAxisSize.min, children: rows),
      ),
    );
  }
}

/// Подпись секции: «Подключение», «Отмечены · 3».
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.top = 6});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(4, top, 4, 0),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        height: 18 / 13,
        fontWeight: FontWeight.w700,
        color: context.hopper.muted,
      ),
    ),
  );
}

/// Сегменты на бежевой подложке со скользящей шалфейной «таблеткой».
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
    this.dense = false,
  });

  final List<T> values;
  final String Function(T) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Десктоп: высота 36, скругления 16/12.
  final bool dense;

  static const _pad = 4.0;
  static const _gap = 4.0;
  double get _h => dense ? 36 : 40;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    final index = values.indexOf(selected);
    return Container(
      padding: const EdgeInsets.all(_pad),
      decoration: BoxDecoration(
        color: c.chip,
        borderRadius: BorderRadius.circular(dense ? 16 : HopperRadius.segment),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final n = values.length;
          if (box.maxWidth <= _gap * (n - 1)) return SizedBox(height: _h);
          final w = (box.maxWidth - _gap * (n - 1)) / n;
          return SizedBox(
            height: _h,
            child: Stack(
              children: [
                // Animate the selection, never the pixel geometry. On window
                // restore the indicator and the labels resize in the same frame.
                Positioned.fill(
                  child: AnimatedAlign(
                    duration: Motion.duration(context, Motion.slow),
                    curve: Motion.emphasized,
                    alignment: AlignmentDirectional(
                      n == 1 ? 0 : 2 * index / (n - 1) - 1,
                      0,
                    ),
                    child: SizedBox(
                      width: w,
                      height: _h,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(
                            dense ? 12 : HopperRadius.segmentItem,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < n; i++) ...[
                      if (i > 0) const SizedBox(width: _gap),
                      SizedBox(
                        width: w,
                        height: _h,
                        child: Semantics(
                          button: true,
                          selected: i == index,
                          child: Pressable(
                            scale: 0.95,
                            onTap: i == index
                                ? null
                                : () => onChanged(values[i]),
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: Motion.duration(
                                  context,
                                  Motion.medium,
                                ),
                                curve: Motion.curve,
                                style: TextStyle(
                                  fontFamily: DefaultTextStyle.of(context)
                                      .style
                                      .fontFamily,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: i == index
                                      ? scheme.onPrimary
                                      : c.muted,
                                ),
                                child: Text(
                                  labelOf(values[i]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Переключатель как в макете: дорожка 52×32, кружок 26.
class HopperSwitch extends StatelessWidget {
  const HopperSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.compact = false,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;

  /// Десктоп: дорожка 48×28, кружок 22.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      toggled: value,
      label: label,
      child: Pressable(
        scale: 0.94,
        onTap: () => onChanged(!value),
        child: SizedBox(
          width: 60,
          height: 44,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.duration(context, Motion.medium),
              curve: Motion.curve,
              width: compact ? 48 : 52,
              height: compact ? 28 : 32,
              decoration: BoxDecoration(
                color: value ? scheme.primary : c.off,
                borderRadius: BorderRadius.circular(compact ? 14 : 16),
              ),
              child: Stack(
                children: [
                  AnimatedPositioned(
                    duration: Motion.duration(context, Motion.slow),
                    curve: Motion.spring,
                    top: 3,
                    left: value ? 23 : 3,
                    child: AnimatedContainer(
                      duration: Motion.duration(context, Motion.medium),
                      width: compact ? 22 : 26,
                      height: compact ? 22 : 26,
                      decoration: BoxDecoration(
                        color: value ? scheme.onPrimary : c.muted,
                        shape: BoxShape.circle,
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
}

/// Отметка-кружок: пустой или с галочкой (с «пружинкой»).
class CheckMark extends StatelessWidget {
  const CheckMark({super.key, required this.checked, this.size = 22});

  final bool checked;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    // Remove the previous mark immediately. An outgoing AnimatedSwitcher
    // child would keep a second check visible while selection moves.
    if (!checked) return Icon(HopperIcons.circle, size: size, color: c.off);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .65, end: 1),
      duration: Motion.duration(context, Motion.medium),
      curve: Motion.spring,
      builder: (_, scale, child) => Transform.scale(scale: scale, child: child),
      child: Icon(HopperIcons.checkCircleFill, size: size, color: c.accentText),
    );
  }
}

/// Подсвечиваем активное поле, оставляя цвет ошибки приоритетным.
class HopperField extends StatelessWidget {
  const HopperField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.keyboardType,
    this.obscure = false,
    this.textInputAction = TextInputAction.next,
    this.focusNode,
    this.onSubmitted,
    this.onChanged,
    this.error = false,
    this.inputFormatters,
    this.fontSize = 16,
  });

  final double fontSize;
  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final bool obscure;
  final TextInputAction textInputAction;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final bool error;
  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      canRequestFocus: false,
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return AnimatedContainer(
            duration: Motion.duration(context, Motion.fast),
            curve: Motion.curve,
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: c.chip,
              borderRadius: BorderRadius.circular(HopperRadius.field),
              border: Border.all(
                color: error
                    ? c.warnText
                    : focused
                    ? c.accentText
                    : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    height: 16 / 12,
                    fontWeight: FontWeight.w700,
                    color: error
                        ? c.warnText
                        : focused
                        ? c.accentText
                        : c.muted,
                  ),
                ),
                TextField(
                  controller: controller,
                  focusNode: focusNode,
                  onSubmitted: onSubmitted,
                  keyboardType: keyboardType,
                  obscureText: obscure,
                  textInputAction: textInputAction,
                  onChanged: onChanged,
                  inputFormatters: inputFormatters,
                  autocorrect: false,
                  enableSuggestions: !obscure,
                  cursorColor: c.accentText,
                  style: TextStyle(
                    fontSize: fontSize,
                    height: 22 / fontSize,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintText: hint,
                    hintStyle: TextStyle(
                      fontSize: fontSize,
                      fontWeight: FontWeight.w600,
                      color: c.muted,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Поиск программ с одинаковой очисткой на обеих платформах.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.hint,
    this.focusNode,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String hint;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    void clear() {
      controller.clear();
      onChanged('');
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (controller.text.isEmpty) {
            FocusScope.of(context).unfocus();
          } else {
            clear();
          }
        },
      },
      child: Container(
        height: 44,
        padding: const EdgeInsets.only(left: 14),
        decoration: BoxDecoration(
          color: c.chip,
          borderRadius: BorderRadius.circular(HopperRadius.field),
        ),
        child: Row(
          children: [
            Icon(HopperIcons.magnifyingGlass, size: 19, color: c.muted),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 15),
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: hint,
                  hintStyle: TextStyle(color: c.muted, fontSize: 15),
                ),
              ),
            ),
            Motion.resize(
              duration: Motion.duration(context, Motion.fast),
              curve: Motion.curve,
              child: controller.text.isEmpty
                  ? const SizedBox(width: 12, height: 44)
                  : IconButton(
                      tooltip: 'Очистить поиск',
                      icon: Icon(HopperIcons.x, size: 16, color: c.muted),
                      onPressed: clear,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Всплывающее сообщение внизу в стиле приложения.
void showHopperToast(BuildContext context, String text) {
  final scheme = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          text,
          style: TextStyle(
            color: scheme.surface,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.onSurface,
        elevation: 0,
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        duration: const Duration(milliseconds: 2200),
      ),
    );
}
