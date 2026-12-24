import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/availability.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';

Future<void> showCheckPanel(
  BuildContext context,
  Widget content, {
  required bool desktop,
}) {
  final c = context.hopper;
  if (desktop) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: c.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        child: SizedBox(width: 440, child: content),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: c.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .9,
        ),
        child: content,
      ),
    ),
  );
}

Future<void> showCheckSettings(BuildContext context, {required bool desktop}) =>
    showCheckPanel(context, const _CheckSettings(), desktop: desktop);

class CheckPanel extends StatelessWidget {
  const CheckPanel({
    super.key,
    required this.title,
    required this.body,
    this.action,
  });
  final String title;
  final Widget body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                ),
              ),
            ),
            CircleButton(
              icon: HopperIcons.x,
              tooltip: 'Закрыть',
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Flexible(child: SingleChildScrollView(child: body)),
        if (action != null) ...[const SizedBox(height: 12), action!],
      ],
    ),
  );
}

class _CheckSettings extends StatelessWidget {
  const _CheckSettings();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final settings = s.availability.settings;
    final muted = TextStyle(color: context.hopper.muted, fontSize: 13);
    void update({
      List<CheckTarget>? custom,
      Set<String>? enabled,
      int? seconds,
    }) {
      s.setChecks(
        CheckSettings(
          custom: custom ?? settings.custom,
          enabled: enabled ?? settings.enabled,
          seconds: seconds ?? settings.seconds,
        ),
      );
    }

    Future<void> edit([CheckTarget? previous]) async {
      final result = await showDialog<CheckTarget>(
        context: context,
        builder: (_) => _AddressEditor(settings: settings, previous: previous),
      );
      if (!context.mounted || result == null) return;
      final enabled = {...settings.enabled};
      if (previous == null || enabled.remove(previous.address)) {
        enabled.add(result.address);
      }
      update(
        custom: [
          for (final t in settings.custom) t == previous ? result : t,
          if (previous == null) result,
        ],
        enabled: enabled,
      );
    }

    Widget row(CheckTarget target, {bool custom = false}) {
      final checked = settings.enabled.contains(target.address);
      void toggle(bool value) {
        final enabled = {...settings.enabled};
        value ? enabled.add(target.address) : enabled.remove(target.address);
        update(enabled: enabled);
      }

      return InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => toggle(!checked),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Checkbox(
                value: checked,
                onChanged: (v) => toggle(v == true),
                semanticLabel: target.name,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      target.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      target.tcp ? 'TCP · ${target.label}' : target.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                  ],
                ),
              ),
              if (custom) ...[
                IconButton(
                  tooltip: 'Изменить адрес',
                  icon: const Icon(HopperIcons.pencilSimple, size: 18),
                  onPressed: () => edit(target),
                ),
                IconButton(
                  tooltip: 'Удалить адрес',
                  icon: const Icon(HopperIcons.trash, size: 18),
                  onPressed: () => update(
                    custom: [...settings.custom]..remove(target),
                    enabled: {...settings.enabled}..remove(target.address),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return CheckPanel(
      title: 'Проверка доступности',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Глобус на вкладке «Прокси» проверяет выбранные адреса. Запросы отправляются только по нажатию.',
            style: muted,
          ),
          const SizedBox(height: 14),
          const SectionLabel('Таймаут на адрес'),
          const SizedBox(height: 6),
          Segmented<int>(
            values: CheckSettings.timeouts,
            labelOf: (n) => '$n с',
            selected: settings.seconds,
            onChanged: (n) => update(seconds: n),
            dense: true,
          ),
          const SizedBox(height: 12),
          const SectionLabel('Свои адреса'),
          for (final target in settings.custom) row(target, custom: true),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => edit(),
              icon: const Icon(HopperIcons.plus, size: 18),
              label: const Text('Добавить адрес'),
            ),
          ),
          const SectionLabel('Сервисы'),
          for (final target in CheckTarget.presets) row(target),
        ],
      ),
      action: FilledButton(
        onPressed: () => Navigator.pop(context),
        child: Text(
          settings.enabled.isEmpty
              ? 'Готово · адреса не выбраны'
              : 'Готово · выбрано ${settings.enabled.length}',
        ),
      ),
    );
  }
}

class _AddressEditor extends StatefulWidget {
  const _AddressEditor({required this.settings, this.previous});
  final CheckSettings settings;
  final CheckTarget? previous;

  @override
  State<_AddressEditor> createState() => _AddressEditorState();
}

class _AddressEditorState extends State<_AddressEditor> {
  late final _name = TextEditingController(text: widget.previous?.name);
  late final _address = TextEditingController(text: widget.previous?.address);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  void _save() {
    final parsed = CheckTarget.parse(_address.text, name: _name.text);
    final repeated = [
      ...CheckTarget.presets,
      ...widget.settings.custom,
    ].any((t) => t != widget.previous && t.address == parsed?.address);
    if (parsed == null || repeated) {
      setState(
        () => _error = repeated ? 'Такой адрес уже есть в списке' : 'Проверьте адрес и порт. Ссылки с логином или параметрами не поддерживаются.',
      );
      return;
    }
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: context.hopper.card,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
    scrollable: true,
    title: Text(widget.previous == null ? 'Добавить адрес' : 'Изменить адрес'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HopperField(
            label: 'Название',
            controller: _name,
            hint: 'Необязательно',
            inputFormatters: [LengthLimitingTextInputFormatter(48)],
          ),
          const SizedBox(height: 10),
          HopperField(
            label: 'Адрес',
            controller: _address,
            hint: 'example.org',
            keyboardType: TextInputType.url,
            error: _error != null,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 10),
          Text(
            _error ?? 'Сайт открывается по HTTPS. Для HTTP укажите http://, для проверки TCP — адрес с портом, например example.org:443.',
            style: TextStyle(
              color: _error == null
                  ? context.hopper.muted
                  : context.hopper.warnText,
              fontSize: 13,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(onPressed: _save, child: const Text('Сохранить')),
    ],
  );
}
