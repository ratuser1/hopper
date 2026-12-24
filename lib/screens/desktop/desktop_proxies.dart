import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/proxy.dart';
import '../../services/desktop_window.dart';
import '../../state/app_state.dart';
import '../../theme/hopper_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/icons.dart';
import '../add_proxy_screen.dart';
import '../check_results.dart';
import '../settings_screen.dart';
import 'desktop_widgets.dart';

class DesktopProxies extends StatefulWidget {
  const DesktopProxies({
    super.key,
    required this.active,
    required this.createRequest,
  });
  final bool active;
  final int createRequest;

  @override
  State<DesktopProxies> createState() => _DesktopProxiesState();
}

class _DesktopProxiesState extends State<DesktopProxies>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  bool _adding = false;
  Proxy? _clipboard;
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) _readClipboard();
  }

  @override
  void didUpdateWidget(DesktopProxies old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _readClipboard();
    if (widget.createRequest != old.createRequest) _adding = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.active && state == AppLifecycleState.resumed) _readClipboard();
  }

  Future<void> _readClipboard() async {
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (mounted && widget.active) {
        setState(() => _clipboard = Proxy.tryParse(text));
      }
    } on PlatformException {
      if (mounted) setState(() => _clipboard = null);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _spin.dispose();
    super.dispose();
  }

  void _select(AppState s, Proxy p, {bool connect = false}) {
    FocusScope.of(context).unfocus();
    setState(() => _adding = false);
    final wasOff = s.status == ConnectionStatus.off;
    s.select(p.id);
    if (connect && wasOff) s.connect();
  }

  Future<void> _menu(Offset pos, AppState s, Proxy p) async {
    final bounds = Offset.zero & MediaQuery.sizeOf(context);
    final choice = await showMenu<String>(
      context: context,
      color: context.hopper.card,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(pos.dx, pos.dy, 1, 1),
        bounds,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      items: const [
        PopupMenuItem(value: 'connect', child: Text('Подключиться')),
        PopupMenuItem(value: 'edit', child: Text('Выбрать и изменить')),
        PopupMenuItem(value: 'check', child: Text('Проверить')),
        PopupMenuItem(value: 'sites', child: Text('Проверить доступность')),
        PopupMenuItem(value: 'copy', child: Text('Копировать ссылку')),
      ],
    );
    if (!mounted || s.byId(p.id) == null) return;
    switch (choice) {
      case 'connect':
        _select(s, p, connect: true);
      case 'edit':
        _select(s, p);
      case 'check':
        await s.checkOne(p);
      case 'sites':
        await showProxyCheck(context, p, desktop: true);
      case 'copy':
        await SettingsScreen.copyProfiles(context, [p]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final clip = _clipboard;
    final showClip =
        clip != null &&
        !s.proxies.any(
          (e) =>
              e.type == clip.type &&
              e.address == clip.address &&
              e.username == clip.username,
        );
    final editing = _adding ? null : s.selected;
    final servers = s.proxies;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 49,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DeskTitle(
                'Прокси',
                actions: [
                  const SizedBox.square(
                    dimension: 40,
                    child: CheckAllButton(desktop: true),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Измерить пинг всех прокси',
                    child: SizedBox.square(
                      dimension: 40,
                      child: CircleButton(
                        tooltip: 'Измерить пинг всех прокси',
                        icon: HopperIcons.arrowsClockwise,
                        onTap: s.checkingAll || servers.isEmpty
                            ? null
                            : () async {
                                if (!MediaQuery.disableAnimationsOf(context)) {
                                  _spin.repeat();
                                }
                                await s.checkAll();
                                if (mounted) {
                                  _spin
                                    ..stop()
                                    ..reset();
                                }
                              },
                        child: RotationTransition(
                          turns: _spin,
                          child: const Icon(
                            HopperIcons.arrowsClockwise,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DeskButton(
                    'Добавить',
                    () => setState(() => _adding = true),
                    icon: HopperIcons.plus,
                    primary: true,
                    height: 40,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (showClip) ...[
                DeskNote(
                  text: 'В буфере: ${clip.type.scheme}://${clip.address}',
                  action: 'Добавить',
                  onTap: () {
                    final added = s.upsert(clip);
                    _select(s, added);
                    setState(() => _clipboard = null);
                  },
                  icon: HopperIcons.clipboardText,
                ),
                const SizedBox(height: 12),
              ],
              if (servers.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 32),
                  child: Text(
                    'Добавьте первый прокси в форме справа или вставьте ссылку из буфера.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.muted, fontSize: 14, height: 1.6),
                  ),
                )
              else ...[
                Flexible(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: 1,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: ColoredBox(
                        color: c.card,
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: servers.length,
                          separatorBuilder: (_, _) =>
                              Container(height: 1, color: c.divider),
                          itemBuilder: (context, i) {
                            final p = servers[i];
                            final selected = s.selected?.id == p.id;
                            final ping = s.pingOf(p.id);
                            return MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => _select(s, p),
                                onSecondaryTapUp: (d) =>
                                    _menu(d.globalPosition, s, p),
                                child: AnimatedContainer(
                                  duration: Motion.duration(
                                    context,
                                    Motion.fast,
                                  ),
                                  height: 62,
                                  color: selected ? c.chip : c.card,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onDoubleTap: () =>
                                              _select(s, p, connect: true),
                                          child: Row(
                                            children: [
                                              CheckMark(
                                                checked: selected,
                                                size: 20,
                                              ),
                                              const SizedBox(width: 14),
                                              Expanded(
                                                child: Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      p.title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 15,
                                                        fontWeight: selected
                                                            ? FontWeight.w800
                                                            : FontWeight.w700,
                                                      ),
                                                    ),
                                                    Text(
                                                      '${p.type.label} · ${p.address}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: c.muted,
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      ProxyMetrics(
                                        proxy: p,
                                        desktop: true,
                                        ping: Text(
                                          DesktopWindow.pingLabel(ping),
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: ping is PingFailed
                                                ? c.warnText
                                                : c.muted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Двойной щелчок — подключиться. Правый — меню.',
                  style: TextStyle(fontSize: 13, color: c.muted),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 20),
        Expanded(
          flex: 51,
          child: TweenAnimationBuilder<double>(
            key: ValueKey(editing?.id),
            tween: Tween(begin: 0, end: 1),
            curve: Motion.curve,
            duration: Motion.duration(context, Motion.medium),
            builder: (_, t, child) => Transform.translate(
              offset: Offset(12 * (1 - t), 0),
              child: Opacity(opacity: 0.4 + 0.6 * t, child: child),
            ),
            child: AddProxyScreen(
              editing: editing,
              onSaved: (p) => _select(s, p),
              onDeleted: () => setState(() => _adding = false),
            ),
          ),
        ),
      ],
    );
  }
}
