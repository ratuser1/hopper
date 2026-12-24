import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/icons.dart';

import '../models/proxy.dart';
import '../services/local_bridge.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import '../widgets/common.dart';
import 'check_results.dart';

class AddProxyScreen extends StatefulWidget {
  const AddProxyScreen({super.key, this.editing, this.onSaved, this.onDeleted});

  final ValueChanged<Proxy>? onSaved;
  final VoidCallback? onDeleted;

  /// Если задан — режим редактирования.
  final Proxy? editing;

  @override
  State<AddProxyScreen> createState() => _AddProxyScreenState();
}

class _AddProxyScreenState extends State<AddProxyScreen>
    with SingleTickerProviderStateMixin {
  late ProxyType _type = widget.editing?.type ?? ProxyType.socks5;
  late final _host = TextEditingController(text: widget.editing?.host);
  late final _port = TextEditingController(
    text: widget.editing?.port.toString(),
  );
  late final _user = TextEditingController(text: widget.editing?.username);
  late final _pass = TextEditingController(text: widget.editing?.password);
  late final _name = TextEditingController(text: widget.editing?.name);
  late bool _authOpen = _desktop || (widget.editing?.hasAuth ?? true);

  late String? _viaId = widget.editing?.viaId;
  bool get _desktop => widget.onSaved != null;
  bool _checking = false;
  bool _hostError = false;
  bool _portError = false;
  bool _pasted = false;
  Timer? _pasteTimer;

  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void dispose() {
    _pasteTimer?.cancel();
    for (final c in [_host, _port, _user, _pass, _name]) {
      c.dispose();
    }
    _shake.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } on PlatformException {
      if (mounted) {
        showHopperToast(context, 'Не удалось прочитать буфер обмена');
      }
      return;
    }
    final p = data?.text == null ? null : Proxy.tryParse(data!.text!);
    if (!mounted) return;
    if (p == null) {
      if (_pasted) setState(() => _pasted = false);
      showHopperToast(context, 'В буфере нет ссылки на прокси');
      return;
    }
    _pasteTimer?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      _type = p.type;
      _host.text = p.host;
      _port.text = p.port.toString();
      _user.text = p.username;
      _pass.text = p.password;
      if (p.name.isNotEmpty) _name.text = p.name;
      if (p.hasAuth) _authOpen = true;
      _hostError = _portError = false;
      _pasted = true;
    });
    if (_desktop) {
      showHopperToast(context, 'Прокси вставлен');
    } else {
      _pasteTimer = Timer(const Duration(milliseconds: 2200), () {
        if (mounted) setState(() => _pasted = false);
      });
    }
  }

  Proxy? _draft() {
    final host = Proxy.normalizeHost(_host.text);
    final port = int.tryParse(_port.text.trim());
    final state = AppScope.read(context);
    final draft = Proxy(
      id: widget.editing?.id ?? '',
      type: _type,
      host: host,
      port: port ?? 0,
      name: _name.text.trim(),
      username: _user.text.trim(),
      password: _pass.text,
      viaId: _viaId,
    );
    setState(() {
      _hostError = !Proxy.validHost(host);
      _portError = port == null || port < 1 || port > 65535;
    });
    if (draft.error != null || !state.canRouteVia(draft, _viaId)) {
      HapticFeedback.heavyImpact();
      if (!MediaQuery.disableAnimationsOf(context)) _shake.forward(from: 0);
      showHopperToast(
        context,
        draft.error ??
            'Цепочка не должна содержать циклы или больше шести прокси',
      );
      return null;
    }
    return draft;
  }

  void _save() {
    final draft = _draft();
    if (draft == null) return;
    final saved = AppScope.read(context).upsert(draft);
    if (_desktop) {
      widget.onSaved!(saved);
      showHopperToast(context, 'Прокси сохранён');
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _check() async {
    final draft = _draft();
    if (draft == null) return;
    setState(() => _checking = true);
    final timer = Stopwatch()..start();
    final error = await LocalBridge.probe(
      AppScope.read(context).chainFor(draft),
    );
    if (!mounted) return;
    setState(() => _checking = false);
    showHopperToast(
      context,
      error ?? 'Сервер отвечает · ${timer.elapsedMilliseconds} мс',
    );
  }

  Future<void> _delete() async {
    final p = widget.editing!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        final c = context.hopper;
        return AlertDialog(
          backgroundColor: c.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(HopperRadius.card),
          ),
          title: const Text(
            'Удалить прокси?',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          content: Text(
            '«${p.title}» пропадёт из списка.',
            style: TextStyle(fontSize: 15, color: c.muted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('Отмена', style: TextStyle(color: c.muted)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('Удалить', style: TextStyle(color: c.warnText)),
            ),
          ],
        );
      },
    );
    if (ok == true && mounted) {
      AppScope.read(context).remove(p.id);
      if (_desktop) {
        widget.onDeleted?.call();
      } else {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    final editing = widget.editing != null;

    final state = AppScope.of(context);
    final options = state.proxies
        .where(
          (p) =>
              p.id != widget.editing?.id &&
              (widget.editing == null ||
                  state.canRouteVia(widget.editing!, p.id)),
        )
        .toList();
    final fields = AnimatedBuilder(
      animation: _shake,
      builder: (_, child) => Transform.translate(
        offset: Offset(
          math.sin(_shake.value * math.pi * 6) * 10 * (1 - _shake.value),
          0,
        ),
        child: child,
      ),
      child: ListView(
        padding: _desktop
            ? EdgeInsets.zero
            : const EdgeInsets.fromLTRB(20, 12, 20, 12),
        children: [
          if (!_desktop) ...[
            Pressable(
              onTap: _paste,
              child: AnimatedContainer(
                duration: Motion.duration(context, Motion.medium),
                curve: Motion.curve,
                height: 52,
                decoration: BoxDecoration(
                  color: _pasted ? scheme.primary : c.card,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: AnimatedSwitcher(
                    duration: Motion.duration(context, Motion.medium),
                    child: Row(
                      key: ValueKey(_pasted),
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _pasted
                              ? HopperIcons.checkCircleFill
                              : HopperIcons.clipboardText,
                          size: HopperSize.icon,
                          color: _pasted ? scheme.onPrimary : scheme.onSurface,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _pasted ? 'Прокси вставлен' : 'Вставить из буфера',
                          style: TextStyle(
                            fontSize: 16,
                            color: _pasted
                                ? scheme.onPrimary
                                : scheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Segmented<ProxyType>(
            dense: _desktop,
            values: ProxyType.values,
            labelOf: (t) => t.label,
            selected: _type,
            onChanged: (t) => setState(() => _type = t),
          ),
          SizedBox(height: _desktop ? 8 : 12),
          Row(
            children: [
              Expanded(
                child: HopperField(
                  label: 'Адрес',
                  controller: _host,
                  hint: 'de1.example.net',
                  keyboardType: TextInputType.url,
                  error: _hostError,
                  onChanged: (_) {
                    if (_hostError) {
                      setState(() => _hostError = false);
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 96,
                child: HopperField(
                  label: 'Порт',
                  controller: _port,
                  hint: '1080',
                  keyboardType: TextInputType.number,
                  error: _portError,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(5),
                  ],
                  onChanged: (_) {
                    if (_portError) {
                      setState(() => _portError = false);
                    }
                  },
                ),
              ),
            ],
          ),
          SizedBox(height: _desktop ? 8 : 12),
          if (!_desktop)
            // «Логин и пароль» — раскрывается со стрелкой.
            Pressable(
              scale: 0.98,
              onTap: () => setState(() => _authOpen = !_authOpen),
              child: SizedBox(
                height: 40,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Логин и пароль',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      AnimatedRotation(
                        turns: _authOpen ? 0.5 : 0,
                        duration: Motion.duration(context, Motion.slow),
                        curve: Motion.emphasized,
                        child: Icon(
                          HopperIcons.caretDown,
                          size: HopperSize.icon,
                          color: c.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Motion.resize(
            duration: Motion.duration(context, Motion.slow),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: AnimatedOpacity(
              opacity: _authOpen ? 1 : 0,
              duration: Motion.duration(context, Motion.medium),
              child: _authOpen
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: HopperField(
                              label: 'Логин',
                              controller: _user,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: HopperField(
                              label: 'Пароль',
                              controller: _pass,
                              obscure: true,
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ),
          SizedBox(height: _desktop ? 8 : 16),
          ListenableBuilder(
            listenable: _host,
            builder: (_, _) => HopperField(
              label: _desktop ? 'Название' : 'Название (необязательно)',
              controller: _name,
              hint: _host.text.trim().isEmpty
                  ? 'Мой прокси'
                  : _host.text.trim(),
              textInputAction: TextInputAction.done,
            ),
          ),

          if (options.isNotEmpty || _desktop || _viaId != null) ...[
            SizedBox(height: _desktop ? 14 : 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: c.chip,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Подключаться через',
                    style: TextStyle(
                      color: c.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isDense: true,
                      isExpanded: true,
                      dropdownColor: c.card,
                      borderRadius: BorderRadius.circular(16),
                      value: options.any((p) => p.id == _viaId) ? _viaId : '',
                      icon: Icon(
                        HopperIcons.caretDown,
                        color: c.muted,
                        size: 18,
                      ),
                      style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                        inherit: false,
                        decoration: TextDecoration.none,
                        color: scheme.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Напрямую'),
                        ),
                        for (final p in options)
                          DropdownMenuItem(
                            value: p.id,
                            child: Text(
                              p.name.trim().isEmpty
                                  ? '${p.type.label} · ${p.address}'
                                  : '${p.title} · ${p.address}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) =>
                          setState(() => _viaId = id == '' ? null : id),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    final header = Row(
      children: [
        if (!_desktop) ...[
          CircleButton(
            icon: HopperIcons.x,
            tooltip: 'Закрыть',
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Text(
            !editing
                ? 'Новый прокси'
                : _desktop
                ? widget.editing!.title
                : 'Изменить прокси',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: _desktop ? 20 : 22,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        Tooltip(
          message: 'Проверить доступность через этот прокси',
          child: CircleButton(
            icon: HopperIcons.globe,
            tooltip: 'Проверить доступность через этот прокси',
            onTap: () {
              final p = _draft();
              if (p == null) return;
              FocusScope.of(context).unfocus();
              showProxyCheck(context, p, desktop: _desktop);
            },
          ),
        ),
        if (_desktop || editing) const SizedBox(width: 8),
        if (_desktop && !editing)
          CircleButton(
            icon: HopperIcons.clipboardText,
            tooltip: 'Вставить из буфера',
            onTap: _paste,
          ),
        if (editing)
          CircleButton(
            icon: HopperIcons.trash,
            tooltip: 'Удалить',
            onTap: _delete,
            child: Icon(
              HopperIcons.trash,
              color: c.warnText,
              size: _desktop ? 18 : 22,
            ),
          ),
      ],
    );
    if (_desktop) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          children: [
            header,
            const SizedBox(height: 12),
            Expanded(child: fields),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: c.chip,
                      foregroundColor: scheme.onSurface,
                      minimumSize: const Size(120, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: _checking ? null : _check,
                    child: Text(
                      _checking ? 'Проверка…' : 'Проверить',
                      maxLines: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(128, 44),
                      textStyle: Theme.of(context).textTheme.bodyMedium!
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w800),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: _save,
                    child: const Text('Сохранить', maxLines: 1),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 68,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: header,
              ),
            ),
            Expanded(child: fields),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Pressable(
                onTap: _save,
                haptic: false,
                child: IgnorePointer(
                  child: FilledButton(
                    onPressed: () {},
                    child: const Text('Сохранить'),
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
