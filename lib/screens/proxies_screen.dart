import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/icons.dart';

import '../models/proxy.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import '../widgets/common.dart';
import '../widgets/routes.dart';
import 'add_proxy_screen.dart';
import 'check_results.dart';

class ProxiesScreen extends StatefulWidget {
  const ProxiesScreen({super.key, required this.active});

  /// Вкладка сейчас на экране — тогда смотрим в буфер обмена.
  final bool active;

  @override
  State<ProxiesScreen> createState() => _ProxiesScreenState();
}

class _ProxiesScreenState extends State<ProxiesScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  Proxy? _clip;
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) _readClipboard();
  }

  @override
  void didUpdateWidget(ProxiesScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _readClipboard();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !widget.active) return;
    // The editor above this tab has its own explicit paste button.
    if (ModalRoute.isCurrentOf(context) == false) {
      if (_clip != null) setState(() => _clip = null);
      return;
    }
    _readClipboard();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _spin.dispose();
    super.dispose();
  }

  Future<void> _readClipboard() async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on PlatformException {
      // Clipboard access can be denied by the system.
    }
    if (!mounted ||
        !widget.active ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    setState(() => _clip = text == null ? null : Proxy.tryParse(text));
  }

  Proxy? _suggestion(AppState state) {
    final p = _clip;
    if (p == null ||
        state.proxies.any(
          (e) =>
              e.type == p.type &&
              e.address == p.address &&
              e.username == p.username,
        )) {
      return null;
    }
    return p;
  }

  void _addFromClip() {
    final p = _suggestion(AppScope.read(context));
    if (p == null) return;
    AppScope.read(context).upsert(p);
    setState(() => _clip = null);
    showHopperToast(context, 'Прокси добавлен');
  }

  void _checkAll(AppState s) {
    if (s.checkingAll) return;
    if (!MediaQuery.disableAnimationsOf(context)) _spin.repeat();
    s.checkAll().then((_) {
      if (!mounted || !_spin.isAnimating) return;
      // Докручиваем до целого оборота, чтобы не «дёргалось».
      _spin.animateTo(1, duration: Motion.medium * (1 - _spin.value) * 2);
      _spin.addStatusListener(_resetSpin);
    });
  }

  void _resetSpin(AnimationStatus st) {
    if (st == AnimationStatus.completed) {
      _spin.removeStatusListener(_resetSpin);
      _spin.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final selected = s.selected;
    final suggestion = _suggestion(s);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Прокси',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.26,
                    ),
                  ),
                ),
                const CheckAllButton(),
                const SizedBox(width: 8),
                CircleButton(
                  icon: HopperIcons.arrowsClockwise,
                  tooltip: 'Измерить пинг всех прокси',
                  onTap: s.proxies.isEmpty ? null : () => _checkAll(s),
                  child: RotationTransition(
                    turns: _spin,
                    child: Icon(
                      HopperIcons.arrowsClockwise,
                      size: HopperSize.icon,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [
              // Баннер «В буфере: …» — выезжает, когда в буфере есть ссылка.
              Motion.resize(
                duration: Motion.duration(context, Motion.slow),
                curve: Motion.emphasized,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: Motion.duration(context, Motion.medium),
                  child: suggestion == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          key: ObjectKey(suggestion),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _ClipBanner(
                            proxy: suggestion,
                            onAdd: _addFromClip,
                          ),
                        ),
                ),
              ),
              Motion.resize(
                duration: Motion.duration(context, Motion.slow),
                curve: Motion.emphasized,
                alignment: Alignment.topCenter,
                child: GroupCard(
                  children: [
                    for (final p in s.proxies)
                      _ProxyRow(
                        key: ValueKey(p.id),
                        proxy: p,
                        selected: identical(p, selected),
                        ping: s.pingOf(p.id),
                        onTap: () => s.select(p.id),
                        onLongPress: () => Navigator.of(
                          context,
                        ).push(sheetRoute(context, AddProxyScreen(editing: p))),
                      ),
                    _AddRow(
                      onTap: () => Navigator.of(context)
                          .push(sheetRoute(context, const AddProxyScreen())),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  s.proxies.isEmpty
                      ? 'Скопируйте ссылку вида socks5://адрес:порт — Hopper предложит её добавить.'
                      : 'Нажмите на прокси, чтобы выбрать. Удерживайте, чтобы изменить. Глобус проверяет доступность сайтов.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 18 / 13,
                    color: c.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ClipBanner extends StatelessWidget {
  const _ClipBanner({required this.proxy, required this.onAdd});

  final Proxy proxy;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    return Pressable(
      onTap: onAdd,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: c.chip,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Icon(
              HopperIcons.clipboardText,
              size: HopperSize.icon,
              color: c.muted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'В буфере: ${proxy.type.scheme}://${proxy.address}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, height: 20 / 14),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Добавить',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: c.accentText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProxyRow extends StatelessWidget {
  const _ProxyRow({
    super.key,
    required this.proxy,
    required this.selected,
    required this.ping,
    required this.onTap,
    required this.onLongPress,
  });

  final Proxy proxy;
  final bool selected;
  final PingResult? ping;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    final pingWidget = switch (ping) {
      PingOk(:final ms) => Text(
        '$ms мс',
        key: ValueKey('ok$ms'),
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: c.muted,
        ),
      ),
      PingFailed() => Text(
        'нет ответа',
        key: const ValueKey('fail'),
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: c.warnText,
        ),
      ),
      PingPending() => SizedBox(
        key: const ValueKey('pending'),
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: c.muted,
          strokeCap: StrokeCap.round,
        ),
      ),
      null => const SizedBox.shrink(key: ValueKey('none')),
    };

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          onLongPress();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              CheckMark(checked: selected),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: Motion.duration(context, Motion.medium),
                      style: TextStyle(
                        fontFamily: DefaultTextStyle.of(context)
                            .style
                            .fontFamily,
                        fontSize: 16,
                        height: 22 / 16,
                        fontWeight: selected
                            ? FontWeight.w800
                            : FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                      child: Text(
                        proxy.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${proxy.type.label} · ${proxy.address}',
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
              const SizedBox(width: 8),
              ProxyMetrics(
                proxy: proxy,
                ping: AnimatedSwitcher(
                  duration: Motion.duration(context, Motion.medium),
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: ScaleTransition(
                      scale: Tween(begin: 0.8, end: 1.0).animate(a),
                      child: child,
                    ),
                  ),
                  child: pingWidget,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddRow extends StatelessWidget {
  const _AddRow({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              SizedBox(
                width: 22,
                child: Icon(HopperIcons.plus, size: 20, color: c.accentText),
              ),
              const SizedBox(width: 14),
              Text(
                'Добавить прокси',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: c.accentText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
