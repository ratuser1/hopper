import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/desktop_window.dart';
import '../../services/windows_release.dart';
import '../../services/windows_updates.dart';
import '../../state/app_state.dart';
import '../../theme/hopper_theme.dart';
import '../../version.dart';
import '../../widgets/common.dart';

class WindowsUpdatePanel extends StatelessWidget {
  const WindowsUpdatePanel({super.key, required this.updates});
  final WindowsUpdates updates;

  Future<void> _confirm(BuildContext context, WindowsRelease release) async {
    final s = AppScope.read(context);
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.hopper.card,
        title: Text('Установить Hopper ${release.version}?'),
        content: Text(
          '${release.preview ? 'Это предварительная версия. ' : ''}'
          'Hopper скачает установщик с GitHub (${(release.size / 1048576).toStringAsFixed(1)} МБ) и проверит файл. '
          'Затем откроется мастер установки, текущее подключение прервётся и Hopper закроется. '
          'Профили и настройки сохранятся.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Скачать и установить'),
          ),
        ],
      ),
    );
    if (proceed != true || !context.mounted) return;
    await updates.install(release, (file) async {
      if (!await s.flush()) return false;
      return await DesktopWindow.channel.invokeMethod<bool>(
            'installUpdate',
            file.path,
          ) ==
          true;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final c = context.hopper;
      final release = updates.available;
      final progress = updates.progress;
      final status =
          updates.error ??
          (updates.checking
              ? 'Проверяем GitHub…'
              : updates.launching
              ? 'Открываем установщик…'
              : progress != null
              ? 'Скачано ${(progress * 100).floor()}%'
              : release != null
              ? 'Доступна ${release.preview ? 'предварительная ' : ''}версия ${release.version}'
              : updates.checked
              ? 'Установлена актуальная версия'
              : 'Hopper $hopperVersion');
      return GroupCard(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Автопроверка',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        updates.automatic
                            ? 'Раз в сутки через GitHub'
                            : 'Только по кнопке «Проверить»',
                        style: TextStyle(color: c.muted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                HopperSwitch(
                  value: updates.automatic,
                  compact: true,
                  label: 'Автопроверка обновлений',
                  onChanged: updates.setAutomatic,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  status,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: updates.error == null ? null : c.warnText,
                  ),
                ),
                if (updates.busy) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: progress),
                ],
                Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    if (updates.busy)
                      TextButton(
                        onPressed: updates.launching ? null : updates.cancel,
                        child: const Text('Отмена'),
                      )
                    else ...[
                      if (release != null)
                        TextButton(
                          onPressed: () async {
                            if (!await launchUrl(release.page) &&
                                context.mounted) {
                              showHopperToast(
                                context,
                                'Не удалось открыть GitHub',
                              );
                            }
                          },
                          child: const Text('Что нового'),
                        ),
                      TextButton(
                        onPressed: updates.saving ? null : updates.check,
                        child: const Text('Проверить'),
                      ),
                      if (release != null && release.installable)
                        FilledButton(
                          onPressed: () => _confirm(context, release),
                          child: const Text('Обновить'),
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
