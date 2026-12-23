import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/icons.dart';

import '../models/proxy.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import '../util/plural.dart';
import '../widgets/common.dart';
import '../widgets/routes.dart';
import 'add_proxy_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onOpenTab});

  /// Переход на вкладку «Прокси» (1) или «Приложения» (2).
  final ValueChanged<int> onOpenTab;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final p = s.selected;
    final ping = p == null ? null : s.pingOf(p.id);

    final (String title, String sub, bool isError) = switch (s.status) {
      ConnectionStatus.on => (
        'Подключено',
        ping is PingOk ? '${p!.title} · ${ping.ms} мс' : p?.title ?? '',
        false,
      ),
      ConnectionStatus.connecting => ('Подключаемся…', p?.title ?? '', false),
      ConnectionStatus.off => (
        'Отключено',
        s.lastError ??
            (p == null
                ? 'Нажмите, чтобы добавить первый прокси'
                : 'Нажмите, чтобы подключиться'),
        s.lastError != null,
      ),
    };

    return Column(
      children: [
        // Шапка: кнопка настроек справа.
        SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Align(
              alignment: Alignment.centerRight,
              child: CircleButton(
                icon: HopperIcons.slidersHorizontal,
                tooltip: 'Настройки',
                onTap: () =>
                    Navigator.of(context)
                        .push(slideRoute(context, const SettingsScreen())),
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      PowerButton(
                        status: s.status,
                        hasProxy: p != null,
                        onTap: () {
                          HapticFeedback.mediumImpact();
                          if (s.selected == null) {
                            Navigator.of(
                              context,
                            ).push(sheetRoute(context, const AddProxyScreen()));
                          } else {
                            s.toggleConnection();
                          }
                        },
                      ),
                      const SizedBox(height: 22),
                      _FadeSwap(
                        child: Text(
                          title,
                          key: ValueKey(title),
                          style: const TextStyle(
                            fontSize: 24,
                            height: 30 / 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      _FadeSwap(
                        child: Text(
                          sub,
                          key: ValueKey(sub),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            height: 20 / 14,
                            color: isError ? c.warnText : c.muted,
                            fontWeight: isError
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      const SizedBox(height: 40),
                      GroupCard(
                        children: [
                          _HomeRow(
                            icon: HopperIcons.hardDrives,
                            title: p?.title ?? 'Добавить прокси',
                            subtitle: p?.address ?? 'Пока нет ни одного',
                            onTap: p == null
                                ? () => Navigator.of(context).push(
                                    sheetRoute(context, const AddProxyScreen()),
                                  )
                                : () => onOpenTab(1),
                          ),
                          if (s.perAppRouting)
                            _HomeRow(
                              icon: HopperIcons.squaresFour,
                              title: switch (s.appsMode) {
                                AppsMode.all => 'Все приложения',
                                AppsMode.only => 'Только выбранные',
                                AppsMode.except => 'Кроме выбранных',
                              },
                              subtitle: switch (s.appsMode) {
                                AppsMode.all => 'Все приложения через VPN',
                                AppsMode.only =>
                                  '${appsCount(s.pickedApps.length)} через прокси',
                                AppsMode.except =>
                                  '${appsCount(s.pickedApps.length)} напрямую',
                              },
                              onTap: () => onOpenTab(2),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Плавная смена текста: старый уходит вверх, новый приходит снизу.
class _FadeSwap extends StatelessWidget {
  const _FadeSwap({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.duration(context, Motion.medium),
    switchInCurve: Motion.curve,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, a) {
      final incoming = child.key == this.child.key;
      return FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(
            begin: Offset(0, incoming ? 0.35 : -0.35),
            end: Offset.zero,
          ).animate(a),
          child: child,
        ),
      );
    },
    layoutBuilder: (current, previous) =>
        Stack(alignment: Alignment.center, children: [...previous, ?current]),
    child: child,
  );
}

class _HomeRow extends StatelessWidget {
  const _HomeRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.chip,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: HopperSize.icon),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 22 / 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        color: c.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  HopperIcons.caretRight,
                  size: HopperSize.icon,
                  color: c.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Главная кнопка 148 с двумя кольцами (172 и 200).
/// Подключение — расходящиеся волны; подключено — кольца мягко «дышат».
class PowerButton extends StatefulWidget {
  const PowerButton({
    super.key,
    required this.status,
    required this.hasProxy,
    required this.onTap,
  });

  final ConnectionStatus status;
  final bool hasProxy;
  final VoidCallback onTap;

  @override
  State<PowerButton> createState() => _PowerButtonState();
}

class _PowerButtonState extends State<PowerButton>
    with TickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  bool? _reducedMotion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion == reduced) return;
    _reducedMotion = reduced;
    _sync();
  }

  @override
  void didUpdateWidget(PowerButton old) {
    super.didUpdateWidget(old);
    if (old.status != widget.status) _sync();
  }

  void _sync() {
    if (_reducedMotion == false &&
        widget.status == ConnectionStatus.connecting) {
      _pulse.repeat();
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
    if (_reducedMotion == false && widget.status == ConnectionStatus.on) {
      _breath.repeat(reverse: true);
    } else {
      _breath.reset();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    final on = widget.status == ConnectionStatus.on;
    final connecting = widget.status == ConnectionStatus.connecting;
    final acc = scheme.primary;

    return Semantics(
      button: true,
      label: !widget.hasProxy
          ? 'Добавить прокси'
          : on || connecting
          ? 'Отключить'
          : 'Подключить',
      child: SizedBox(
        width: 240,
        height: 240,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Волны во время подключения.
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, _) => CustomPaint(
                size: const Size.square(240),
                painter: _WavesPainter(
                  t: _pulse.value,
                  color: acc,
                  visible: connecting && _reducedMotion == false,
                ),
              ),
            ),
            // Кольца: дальнее 200 (20%), ближнее 172 (40%).
            AnimatedBuilder(
              animation: _breath,
              builder: (_, child) {
                final b = Curves.easeInOut.transform(_breath.value);
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    _Ring(
                      size: HopperSize.powerRing2,
                      scale: on ? 1 : 0.8,
                      breath: 1 + 0.035 * b,
                      color: acc.withValues(alpha: on ? 0.2 : 0),
                    ),
                    _Ring(
                      size: HopperSize.powerRing1,
                      scale: on ? 1 : 0.86,
                      breath: 1 + 0.015 * b,
                      color: acc.withValues(alpha: on ? 0.4 : 0),
                    ),
                  ],
                );
              },
            ),
            Pressable(
              onTap: widget.onTap,
              scale: 0.93,
              haptic: false,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: on ? 1 : (connecting ? 0.5 : 0)),
                duration: Motion.duration(context, Motion.slow),
                curve: Motion.curve,
                builder: (_, v, _) => Container(
                  width: HopperSize.powerButton,
                  height: HopperSize.powerButton,
                  decoration: BoxDecoration(
                    color: Color.lerp(c.chip, acc, v),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    HopperIcons.power,
                    size: 52,
                    color: Color.lerp(c.muted, scheme.onPrimary, v),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({
    required this.size,
    required this.scale,
    required this.breath,
    required this.color,
  });

  final double size;
  final double scale;
  final double breath;
  final Color color;

  @override
  Widget build(BuildContext context) => Transform.scale(
    scale: breath,
    child: AnimatedScale(
      scale: scale,
      duration: Motion.duration(context, Motion.slow),
      curve: Motion.spring,
      child: AnimatedContainer(
        duration: Motion.duration(context, Motion.slow),
        curve: Motion.curve,
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    ),
  );
}

class _WavesPainter extends CustomPainter {
  _WavesPainter({required this.t, required this.color, required this.visible});

  final double t;
  final Color color;
  final bool visible;

  @override
  void paint(Canvas canvas, Size size) {
    if (!visible) return;
    final center = size.center(Offset.zero);
    const from = HopperSize.powerButton / 2;
    final to = size.width / 2;
    for (var i = 0; i < 2; i++) {
      final k = (t + i / 2) % 1.0;
      final e = Curves.easeOut.transform(k);
      final r = from + (to - from) * e;
      final alpha = math.max(0.0, 0.45 * (1 - k));
      canvas.drawCircle(
        center,
        r,
        Paint()..color = color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_WavesPainter old) =>
      old.t != t || old.visible != visible || old.color != color;
}
