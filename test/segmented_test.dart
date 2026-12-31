import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/theme/hopper_theme.dart';
import 'package:hopper/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const full = 510.0;
  final indicator = find.descendant(
    of: find.byType(Stack),
    matching: find.byType(DecoratedBox),
  );

  Widget control({
    required List<String> options,
    required String selected,
    required ValueChanged<String> onChanged,
    double width = full,
    bool dense = true,
  }) => Theme(
    data: HopperTheme.light,
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: width,
          child: Segmented<String>(
            dense: dense,
            values: options,
            labelOf: (value) => value,
            selected: selected,
            onChanged: onChanged,
          ),
        ),
      ),
    ),
  );

  for (final (options, selected, dense) in [
    (['SOCKS5', 'HTTP'], 'HTTP', true),
    (['Системный', 'TUN', 'Прокси'], 'TUN', true),
    (['Все', 'Только эти', 'Кроме этих'], 'Кроме этих', true),
    (['Светлая', 'Тёмная', 'Система'], 'Светлая', false),
    (['3 с', '5 с', '10 с', '15 с'], '15 с', true),
  ]) {
    testWidgets('restore keeps $selected highlighted on the first frame', (
      tester,
    ) async {
      final changes = <String>[];
      Widget panel(double width) => control(
        options: options,
        selected: selected,
        onChanged: changes.add,
        width: width,
        dense: dense,
      );
      await tester.pumpWidget(panel(full));
      final before = tester.getRect(indicator);
      expect(
        before.center.dx,
        closeTo(tester.getCenter(find.text(selected)).dx, .01),
      );
      await tester.pumpWidget(panel(160));
      await tester.pump(Motion.slow);
      await tester.pumpWidget(panel(full));
      expect(tester.getRect(indicator), before);
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.getRect(indicator), before);
      // Some Windows configurations also report an empty client area.
      await tester.pumpWidget(panel(0));
      await tester.pumpWidget(panel(full));
      expect(tester.getRect(indicator), before);
      expect(changes, isEmpty);
    });
  }

  testWidgets('user selection still slides between options', (tester) async {
    const options = ['SOCKS5', 'HTTP'];
    var selected = options.first;
    Widget panel() => control(
      options: options,
      selected: selected,
      onChanged: (value) => selected = value,
    );
    await tester.pumpWidget(panel());
    final start = tester.getCenter(indicator).dx;
    final end = tester.getCenter(find.text('HTTP')).dx;
    await tester.tap(find.text('HTTP'));
    expect(selected, 'HTTP');
    await tester.pumpWidget(panel());
    await tester.pump(const Duration(milliseconds: 65));
    expect(
      tester.getCenter(indicator).dx,
      allOf(greaterThan(start), lessThan(end)),
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(indicator).dx, closeTo(end, .01));
  });
}
