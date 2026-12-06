// Тема Hopper: значения взяты из макетов на холсте.
// Зависимости в pubspec.yaml:
//   google_fonts: ^6.0.0
//   phosphor_flutter: ^2.0.0   (иконки: PhosphorIconsBold / PhosphorIconsFill)
//
// Подключение:
//   MaterialApp(theme: HopperTheme.light, ...)
// Свои цвета в виджетах:
//   final c = context.hopper;   // c.card, c.chip, c.muted ...

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Палитра из макетов (светлая тема).
abstract final class HopperPalette {
  static const bg = Color(0xFFF4EEE3); // фон экрана
  static const card = Color(0xFFFBF8F2); // кремовые карточки, нижняя панель
  static const chip = Color(0xFFEAE1D1); // плашки, поля ввода, сегменты
  static const line = Color(0xFFE6DCC9); // граница нижней панели
  static const divider = Color(0xFFEFE6D6); // разделители в списках
  static const off = Color(0xFFD8CDB9); // выключенный переключатель, пустой кружок
  static const text = Color(0xFF3A3228); // основной текст
  static const muted = Color(0xFF6F6556); // вторичный текст, иконки
  static const accent = Color(0xFFB7CDB0); // шалфей: главная кнопка, выбранное
  static const onAccent = Color(0xFF2F2A24); // текст/иконки на акценте
  static const accentText = Color(0xFF56664F); // акцентный текст («Добавить»)
  static const warnText = Color(0xFF9A5B3A); // «нет ответа»
}

/// Скругления и размеры из макетов.
abstract final class HopperRadius {
  static const card = 24.0; // карточки-группы
  static const field = 16.0; // поля ввода, поиск
  static const segment = 18.0; // контейнер сегментов
  static const segmentItem = 14.0; // выбранный сегмент
  static const button = 20.0; // большие кнопки («Сохранить»)
}

abstract final class HopperSize {
  static const screenPadding = 20.0; // отступ экрана по бокам
  static const iconButton = 44.0; // круглые кнопки в шапке (настройки, крестик)
  static const powerButton = 148.0; // главная кнопка
  static const powerRing1 = 172.0; // ближнее кольцо (акцент 40%)
  static const powerRing2 = 200.0; // дальнее кольцо (акцент 20%)
  static const icon = 22.0;
}

/// Цвета, которых нет в стандартном ColorScheme.
@immutable
class HopperColors extends ThemeExtension<HopperColors> {
  const HopperColors({
    required this.card,
    required this.chip,
    required this.divider,
    required this.off,
    required this.muted,
    required this.accentText,
    required this.warnText,
  });

  final Color card;
  final Color chip;
  final Color divider;
  final Color off;
  final Color muted;
  final Color accentText;
  final Color warnText;

  static const light = HopperColors(
    card: HopperPalette.card,
    chip: HopperPalette.chip,
    divider: HopperPalette.divider,
    off: HopperPalette.off,
    muted: HopperPalette.muted,
    accentText: HopperPalette.accentText,
    warnText: HopperPalette.warnText,
  );

  @override
  HopperColors copyWith({
    Color? card,
    Color? chip,
    Color? divider,
    Color? off,
    Color? muted,
    Color? accentText,
    Color? warnText,
  }) =>
      HopperColors(
        card: card ?? this.card,
        chip: chip ?? this.chip,
        divider: divider ?? this.divider,
        off: off ?? this.off,
        muted: muted ?? this.muted,
        accentText: accentText ?? this.accentText,
        warnText: warnText ?? this.warnText,
      );

  @override
  HopperColors lerp(HopperColors? other, double t) {
    if (other == null) return this;
    return HopperColors(
      card: Color.lerp(card, other.card, t)!,
      chip: Color.lerp(chip, other.chip, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      off: Color.lerp(off, other.off, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      warnText: Color.lerp(warnText, other.warnText, t)!,
    );
  }
}

extension HopperThemeX on BuildContext {
  HopperColors get hopper => Theme.of(this).extension<HopperColors>()!;
}

abstract final class HopperTheme {
  static ThemeData get light {
    const p = HopperPalette;

    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: p.accent,
      onPrimary: p.onAccent,
      primaryContainer: p.accent,
      onPrimaryContainer: p.onAccent,
      secondary: p.accentText,
      onSecondary: Colors.white,
      secondaryContainer: p.chip,
      onSecondaryContainer: p.text,
      surface: p.bg,
      onSurface: p.text,
      onSurfaceVariant: p.muted,
      surfaceContainerLowest: p.card,
      surfaceContainerLow: p.card,
      surfaceContainer: p.card,
      surfaceContainerHigh: p.chip,
      surfaceContainerHighest: p.chip,
      outline: p.off,
      outlineVariant: p.divider,
      error: p.warnText,
      onError: Colors.white,
    );

    // Nunito, жирные заголовки как в макетах.
    final base = GoogleFonts.nunitoTextTheme().apply(
      bodyColor: p.text,
      displayColor: p.text,
    );
    final text = base.copyWith(
      // «Прокси», «Приложения» — заголовок экрана
      headlineSmall: base.headlineSmall?.copyWith(
          fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.26),
      // «Подключено»
      titleLarge: base.titleLarge
          ?.copyWith(fontSize: 24, height: 30 / 24, fontWeight: FontWeight.w800),
      // «Новый прокси», «Настройки»
      titleMedium: base.titleMedium
          ?.copyWith(fontSize: 22, fontWeight: FontWeight.w800),
      // название в строке списка
      bodyLarge: base.bodyLarge
          ?.copyWith(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w700),
      // обычный текст
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 15, height: 20 / 15),
      // адрес, подсказки
      bodySmall: base.bodySmall
          ?.copyWith(fontSize: 13, height: 18 / 13, color: p.muted),
      // кнопки и сегменты
      labelLarge: base.labelLarge
          ?.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
      // подписи нижней панели
      labelSmall: base.labelSmall
          ?.copyWith(fontSize: 12, fontWeight: FontWeight.w700),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.bg,
      textTheme: text,
      extensions: const [HopperColors.light],
      splashFactory: InkSparkle.splashFactory,

      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.headlineSmall,
      ),

      // Карточки-группы без теней.
      cardTheme: const CardThemeData(
        color: p.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(HopperRadius.card)),
        ),
        clipBehavior: Clip.antiAlias,
      ),

      dividerTheme: const DividerThemeData(
        color: p.divider,
        thickness: 1,
        space: 1,
      ),

      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        minVerticalPadding: 12,
        iconColor: p.muted,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall,
      ),

      // Нижняя панель: кремовая, акцентная «таблетка» у активной вкладки.
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 72,
        indicatorColor: p.accent,
        indicatorShape: const StadiumBorder(),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((s) =>
            text.labelSmall!.copyWith(
              color: s.contains(WidgetState.selected) ? p.text : p.muted,
              fontWeight: s.contains(WidgetState.selected)
                  ? FontWeight.w800
                  : FontWeight.w700,
            )),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
              size: HopperSize.icon,
              color: s.contains(WidgetState.selected) ? p.onAccent : p.muted,
            )),
      ),

      // Переключатели: шалфей + тёмный кружок / бежевый + серый кружок.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? p.onAccent : p.muted),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? p.accent : p.off),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        thumbIcon: WidgetStateProperty.all(null),
      ),

      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? p.accentText : p.off),
      ),

      // Поля ввода: бежевая заливка, без рамки и подчёркивания.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.chip,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        labelStyle: text.bodySmall
            ?.copyWith(fontWeight: FontWeight.w700, color: p.muted),
        floatingLabelStyle: text.bodySmall
            ?.copyWith(fontWeight: FontWeight.w700, color: p.muted),
        hintStyle: text.bodyMedium?.copyWith(color: p.muted),
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(HopperRadius.field)),
          borderSide: BorderSide.none,
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(HopperRadius.field)),
          borderSide: BorderSide.none,
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(HopperRadius.field)),
          borderSide: BorderSide(color: p.accentText, width: 1.5),
        ),
      ),

      // Сегменты («SOCKS5 / HTTP», «Все / Только эти / Кроме этих»).
      // В макете это бежевый контейнер с выбранной шалфейной «таблеткой» —
      // SegmentedButton это приближает; точная копия — свой виджет на Row.
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.selected) ? p.accent : p.chip),
          foregroundColor: WidgetStateProperty.all(p.onAccent),
          side: WidgetStateProperty.all(BorderSide.none),
          textStyle: WidgetStateProperty.all(text.labelLarge),
          minimumSize: WidgetStateProperty.all(const Size(0, 44)),
          shape: WidgetStateProperty.all(const RoundedRectangleBorder(
            borderRadius:
                BorderRadius.all(Radius.circular(HopperRadius.segment)),
          )),
        ),
      ),

      // «Сохранить»: большая шалфейная кнопка.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          minimumSize: const Size.fromHeight(56),
          elevation: 0,
          textStyle: text.labelLarge
              ?.copyWith(fontSize: 16, fontWeight: FontWeight.w800),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(HopperRadius.button)),
          ),
        ),
      ),

      // Круглые кнопки в шапке (настройки, крестик, «проверить все»).
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          backgroundColor: p.chip,
          foregroundColor: p.text,
          fixedSize: const Size.square(HopperSize.iconButton),
          iconSize: HopperSize.icon,
        ),
      ),

      // Текстовые кнопки («Добавить», «Добавить прокси»).
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accentText,
          textStyle: text.labelLarge
              ?.copyWith(fontSize: 15, fontWeight: FontWeight.w800),
        ),
      ),

      iconTheme: const IconThemeData(color: p.text, size: HopperSize.icon),
    );
  }
}