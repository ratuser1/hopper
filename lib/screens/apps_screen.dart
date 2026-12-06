import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/icons.dart';

import '../services/installed_apps.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import '../widgets/common.dart';

class AppsScreen extends StatefulWidget {
  const AppsScreen({super.key});

  @override
  State<AppsScreen> createState() => _AppsScreenState();
}

class _AppsScreenState extends State<AppsScreen> {
  List<InstalledApp>? _apps;
  String? _loadError;
  bool _showSystem = false;
  final _search = TextEditingController();

  /// Только что нажатые: остаются в своей секции ~0.4 с, потом переезжают.
  final Set<String> _justToggled = {};
  final Map<String, Timer> _timers = {};

  static const _hints = {
    AppsMode.all:
        'Весь трафик телефона идёт через прокси. Ничего настраивать не нужно.',
    AppsMode.only:
        'Через прокси идут только отмеченные приложения, остальные напрямую.',
    AppsMode.except: 'Через прокси идёт всё, кроме отмеченных приложений.',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final apps = await InstalledApps.load();
      if (mounted) setState(() => _apps = apps);
    } catch (e) {
      if (mounted) setState(() => _loadError = '$e');
    }
  }

  @override
  void dispose() {
    _search.dispose();
    for (final t in _timers.values) {
      t.cancel();
    }
    super.dispose();
  }

  void _toggle(AppState s, String pkg) {
    HapticFeedback.selectionClick();
    s.toggleApp(pkg);
    setState(() {
      // Повторное нажатие до переезда — просто отменяет его.
      if (!_justToggled.remove(pkg)) _justToggled.add(pkg);
    });
    _timers[pkg]?.cancel();
    _timers[pkg] = Timer(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _justToggled.remove(pkg));
      _timers.remove(pkg);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(
          height: 64,
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Приложения',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.26,
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Segmented<AppsMode>(
            values: AppsMode.values,
            labelOf: (m) => m.label,
            selected: s.appsMode,
            onChanged: (m) => s.appsMode = m,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
          child: AnimatedSize(
            duration: Motion.medium,
            curve: Motion.curve,
            alignment: Alignment.topLeft,
            child: AnimatedSwitcher(
              duration: Motion.medium,
              layoutBuilder: (cur, prev) => Stack(
                alignment: Alignment.topLeft,
                children: [...prev, ?cur],
              ),
              child: Text(
                _hints[s.appsMode]!,
                key: ValueKey(s.appsMode),
                style: TextStyle(fontSize: 13, height: 18 / 13, color: c.muted),
              ),
            ),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.slow,
            switchInCurve: Motion.emphasized,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.04),
                  end: Offset.zero,
                ).animate(a),
                child: child,
              ),
            ),
            child: s.appsMode == AppsMode.all
                ? const SizedBox.expand(key: ValueKey('all'))
                : KeyedSubtree(
                    key: const ValueKey('list'),
                    child: _buildList(s, c),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildList(AppState s, HopperColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: c.chip,
                    borderRadius: BorderRadius.circular(HopperRadius.field),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        HopperIcons.magnifyingGlass,
                        size: 20,
                        color: c.muted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          textInputAction: TextInputAction.search,
                          style: TextStyle(
                            fontSize: 15,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            contentPadding: EdgeInsets.zero,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: 'Найти приложение',
                            hintStyle: TextStyle(fontSize: 15, color: c.muted),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Pressable(
                onTap: () => setState(() => _showSystem = !_showSystem),
                child: AnimatedContainer(
                  duration: Motion.medium,
                  curve: Motion.curve,
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _showSystem
                        ? Theme.of(context).colorScheme.primary
                        : c.chip,
                    borderRadius: BorderRadius.circular(HopperRadius.field),
                  ),
                  child: const Text(
                    'Системные',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _buildAppList(s, c)),
      ],
    );
  }

  Widget _buildAppList(AppState s, HopperColors c) {
    if (_loadError != null) {
      return _Empty('Не удалось получить список приложений:\n$_loadError');
    }
    final apps = _apps;
    if (apps == null) {
      return Center(
        child: CircularProgressIndicator(
          color: c.accentText,
          strokeCap: StrokeCap.round,
        ),
      );
    }
    if (apps.isEmpty) {
      return const _Empty('Список приложений доступен только на Android.');
    }

    final q = _search.text.trim().toLowerCase();
    final visible = apps.where(
      (a) =>
          (_showSystem || !a.isSystem || s.pickedApps.contains(a.package)) &&
          (q.isEmpty ||
              a.name.toLowerCase().contains(q) ||
              a.package.toLowerCase().contains(q)),
    );

    // Секция по состоянию «до нажатия», пока строка не переехала.
    bool inPicked(InstalledApp a) =>
        s.pickedApps.contains(a.package) ^ _justToggled.contains(a.package);
    final picked = visible.where(inPicked).toList();
    final rest = visible.where((a) => !inPicked(a)).toList();

    final items = <Object>[
      if (picked.isNotEmpty) 'Отмечены · ${s.pickedApps.length}',
      ...picked.indexed.map(
        (e) => (e.$2, e.$1 == 0, e.$1 == picked.length - 1),
      ),
      if (rest.isNotEmpty) picked.isEmpty ? 'Все приложения' : 'Остальные',
      ...rest.indexed.map((e) => (e.$2, e.$1 == 0, e.$1 == rest.length - 1)),
    ];

    if (items.isEmpty) return const _Empty('Ничего не нашлось');

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final it = items[i];
        if (it is String) {
          return Padding(
            padding: EdgeInsets.only(top: i == 0 ? 2 : 14, bottom: 8),
            child: SectionLabel(it, top: 0),
          );
        }
        final (app, first, last) = it as (InstalledApp, bool, bool);
        return _AppRow(
          key: ValueKey(app.package),
          app: app,
          first: first,
          last: last,
          checked: s.pickedApps.contains(app.package),
          onTap: () => _toggle(s, app.package),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: context.hopper.muted),
      ),
    ),
  );
}

/// Строка приложения; первая/последняя скругляют «карточку» секции.
class _AppRow extends StatelessWidget {
  const _AppRow({
    super.key,
    required this.app,
    required this.first,
    required this.last,
    required this.checked,
    required this.onTap,
  });

  final InstalledApp app;
  final bool first;
  final bool last;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    const r = Radius.circular(HopperRadius.card);
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: first ? r : Radius.zero,
        bottom: last ? r : Radius.zero,
      ),
      child: Material(
        color: c.card,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 60,
            padding: const EdgeInsets.only(left: 14, right: 6),
            decoration: BoxDecoration(
              border: first ? null : Border(top: BorderSide(color: c.divider)),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.chip,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    app.name.isEmpty
                        ? '?'
                        : app.name.characters.first.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 20 / 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        app.package,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 16 / 12,
                          color: c.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 48,
                  height: 44,
                  child: Center(child: CheckMark(checked: checked)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
