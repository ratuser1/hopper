// Иконки Phosphor (из макетов). Шрифты берутся из пакета phosphor_flutter,
// но классы пакета не используем: во Flutter 3.50 IconData стал final,
// а PhosphorIconData от него наследуется — release-сборка падает.
// Обычные const IconData к тому же позволяют вырезать неиспользуемые глифы.

import 'package:flutter/widgets.dart';

abstract final class HopperIcons {
  static const globe = IconData(
    0xe288,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const arrowLeft = IconData(
    0xe058,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const arrowsClockwise = IconData(
    0xe094,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const caretDown = IconData(
    0xe136,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const caretRight = IconData(
    0xe13a,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const circle = IconData(
    0xe18a,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const clipboardText = IconData(
    0xe198,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const downloadSimple = IconData(
    0xe20c,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const hardDrives = IconData(
    0xe2a0,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const house = IconData(
    0xe2c2,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const magnifyingGlass = IconData(
    0xe30c,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const plus = IconData(
    0xe3d4,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const power = IconData(
    0xe3da,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const slidersHorizontal = IconData(
    0xe434,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const squaresFour = IconData(
    0xe464,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const trash = IconData(
    0xe4a6,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const uploadSimple = IconData(
    0xe4c0,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const x = IconData(
    0xe4f6,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const checkCircleFill = IconData(
    0xe184,
    fontFamily: 'PhosphorFill',
    fontPackage: 'phosphor_flutter',
  );
  static const hardDrivesFill = IconData(
    0xe2a0,
    fontFamily: 'PhosphorFill',
    fontPackage: 'phosphor_flutter',
  );
  static const houseFill = IconData(
    0xe2c2,
    fontFamily: 'PhosphorFill',
    fontPackage: 'phosphor_flutter',
  );
  static const squaresFourFill = IconData(
    0xe464,
    fontFamily: 'PhosphorFill',
    fontPackage: 'phosphor_flutter',
  );

  // Десктоп.
  static const minus = IconData(
    0xe32a,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const square = IconData(
    0xe45e,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const gear = IconData(
    0xe270,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const info = IconData(
    0xe2ce,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const appWindow = IconData(
    0xe5da,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const signOut = IconData(
    0xe42a,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const copy = IconData(
    0xe1ca,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const pencilSimple = IconData(
    0xe3b4,
    fontFamily: 'PhosphorBold',
    fontPackage: 'phosphor_flutter',
  );
  static const gearFill = IconData(
    0xe270,
    fontFamily: 'PhosphorFill',
    fontPackage: 'phosphor_flutter',
  );
}
