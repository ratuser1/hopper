import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';

import '../models/availability.dart';
import '../models/proxy.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import 'check_settings.dart';

/// The editor can test a draft without saving it or selecting a server.
Future<void> showProxyCheck(
  BuildContext context,
  Proxy proxy, {
  required bool desktop,
  bool start = true,
}) async {
  final state = AppScope.read(context);
  final checks = state.availability;
  if (checks.settings.selected.isEmpty) {
    await showCheckSettings(context, desktop: desktop);
    return;
  }
  final saved = state.byId(proxy.id);
  final draft = saved == null || !mapEquals(saved.toJson(), proxy.toJson());
  if (start) state.checkSites(proxy: proxy, draft: draft);
  try {
    await showCheckPanel(
      context,
      _ReportPanel(proxy: proxy, draft: draft, desktop: desktop),
      desktop: desktop,
    );
  } finally {
    if (draft) checks.forgetDraft();
  }
}

class CheckAllButton extends StatelessWidget {
  const CheckAllButton({super.key, this.desktop = false});
  final bool desktop;
  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final checks = s.availability;
    return ListenableBuilder(
      listenable: checks,
      builder: (context, _) {
        final busy = checks.running;
        final targets = checks.settings.selected;
        final label = busy
            ? 'Идёт проверка доступности'
            : targets.isEmpty
            ? 'Выбрать адреса для проверки'
            : 'Проверить доступность через все прокси';
        final tip = targets.isEmpty || busy
            ? label
            : '$label\n${targets.map((t) => t.name).join(' · ')}';
        final size = desktop ? 18.0 : HopperSize.icon;
        return Tooltip(
          message: tip,
          child: CircleButton(
            tooltip: label,
            icon: HopperIcons.globe,
            onTap: busy || s.proxies.isEmpty
                ? null
                : () {
                    if (targets.isEmpty) {
                      showCheckSettings(context, desktop: desktop);
                    } else {
                      s.checkSites();
                    }
                  },
            child: AnimatedSwitcher(
              duration: Motion.duration(context, Motion.fast),
              child: busy
                  ? SizedBox.square(
                      dimension: size,
                      child: const CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(HopperIcons.globe, size: size),
            ),
          ),
        );
      },
    );
  }
}

Color _statusColor(BuildContext context, CheckStatus status) =>
    switch (status) {
      CheckStatus.ok => context.hopper.accentText,
      CheckStatus.limited =>
        Theme.of(context).brightness == Brightness.dark
            ? const Color(0xffefbf70)
            : const Color(0xff855009),
      CheckStatus.failed => context.hopper.warnText,
    };

/// Leave untouched list rows at their original height until a user starts a check.
class ProxyMetrics extends StatelessWidget {
  const ProxyMetrics({
    super.key,
    required this.proxy,
    required this.ping,
    this.desktop = false,
  });
  final Proxy proxy;
  final Widget ping;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final checks = AppScope.of(context).availability;
    return ListenableBuilder(
      listenable: checks,
      child: ping,
      builder: (context, child) {
        final report = checks[proxy.id];
        if (report == null) return child!;
        final busy = report.running;
        final status = report.available == report.targets.length
            ? CheckStatus.ok
            : report.available > 0 ||
                  report.results.values.any(
                    (r) => r.status == CheckStatus.limited,
                  )
            ? CheckStatus.limited
            : CheckStatus.failed;
        final color = busy
            ? context.hopper.muted
            : _statusColor(context, status);
        final text = busy
            ? '${report.results.length}/${report.targets.length}'
            : report.summary;
        return Tooltip(
          message: 'Результаты проверки · ${proxy.title}',
          child: InkWell(
            onTap: () =>
                showProxyCheck(context, proxy, desktop: desktop, start: false),
            borderRadius: BorderRadius.circular(14),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 56),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  child!,
                  AnimatedSwitcher(
                    duration: Motion.duration(context, Motion.medium),
                    child: Container(
                      key: ValueKey((text, busy)),
                      margin: const EdgeInsets.only(top: 2),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: .11),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(HopperIcons.globe, size: 13, color: color),
                          const SizedBox(width: 4),
                          Text(
                            text,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: color,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ReportPanel extends StatelessWidget {
  const _ReportPanel({
    required this.proxy,
    required this.desktop,
    required this.draft,
  });
  final Proxy proxy;
  final bool desktop, draft;

  String _timestamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    final clock = '${two(time.hour)}:${two(time.minute)}';
    if (DateUtils.isSameDay(time, DateTime.now())) return clock;
    return '${two(time.day)}.${two(time.month)}.${time.year} · $clock';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final checks = s.availability;
    final muted = TextStyle(color: context.hopper.muted, fontSize: 13);
    return ListenableBuilder(
      listenable: checks,
      builder: (context, _) {
        final report = checks[draft ? '' : proxy.id];
        final targets = report?.targets ?? checks.settings.selected;
        final busy = report?.running ?? false;
        final time = report?.finishedAt;
        final label = report == null
            ? 'Выберите адреса и запустите проверку'
            : busy
            ? 'Проверено ${report.results.length} из ${targets.length}'
            : 'Доступно ${report.summary}';
        return CheckPanel(
          title: proxy.title,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  if (time != null) Text(_timestamp(time), style: muted),
                ],
              ),
              const SizedBox(height: 10),
              if (report != null)
                for (final target in targets)
                  _TargetRow(target: target, result: report.results[target]),
              const SizedBox(height: 8),
              Text(
                'Ответ сайта не гарантирует работу всех функций сервиса.',
                style: muted,
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => showCheckSettings(context, desktop: desktop),
                  icon: const Icon(HopperIcons.slidersHorizontal, size: 18),
                  label: const Text('Настроить адреса'),
                ),
              ),
            ],
          ),
          action: FilledButton(
            onPressed: busy || targets.isEmpty
                ? null
                : () => s.checkSites(proxy: proxy, draft: draft),
            child: Text(
              busy
                  ? 'Проверка…'
                  : report == null
                  ? 'Проверить'
                  : 'Проверить ещё раз',
            ),
          ),
        );
      },
    );
  }
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({required this.target, required this.result});
  final CheckTarget target;
  final CheckResult? result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final color = r == null
        ? context.hopper.muted
        : _statusColor(context, r.status);
    final muted = TextStyle(color: context.hopper.muted, fontSize: 12);
    final icon = switch (r?.status) {
      CheckStatus.ok => HopperIcons.checkCircleFill,
      CheckStatus.failed => HopperIcons.x,
      CheckStatus.limited => HopperIcons.info,
      null => HopperIcons.circle,
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.hopper.divider)),
      ),
      child: Row(
        children: [
          AnimatedSwitcher(
            duration: Motion.duration(context, Motion.fast),
            child: Icon(icon, key: ValueKey(icon), color: color, size: 21),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  target.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                Text(target.label, style: muted),
                if (r != null)
                  Text(
                    r.message,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (r == null || r.ms != null)
            Text(
              r == null ? '…' : '${r.ms} мс',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
        ],
      ),
    );
  }
}
