import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:throttlepath/theme/app_theme.dart';
import 'package:throttlepath/ui/trip_detail_screen.dart';

/// The numbered stint marker shared by the trip map and the stint list.
void main() {
  Future<void> pumpBadge(
    WidgetTester tester, {
    required ThemeData theme,
    required int number,
    double textScale = 1,
  }) {
    return tester.pumpWidget(MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: Center(child: StintBadge(index: number - 1))),
    ));
  }

  BoxDecoration decorationOf(WidgetTester tester) => tester
      .widget<Container>(find.descendant(
          of: find.byType(StintBadge), matching: find.byType(Container)))
      .decoration! as BoxDecoration;

  Color ringOf(WidgetTester tester) =>
      (decorationOf(tester).border! as Border).top.color;

  final themes = {
    'dark': (buildDarkTheme(), AppPalette.dark),
    'light': (buildLightTheme(), AppPalette.light),
  };

  for (final MapEntry(key: name, value: (theme, palette)) in themes.entries) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('one size for 1, 9, 10, 12 — $name, text x$scale',
          (tester) async {
        for (final n in [1, 9, 10, 12]) {
          await pumpBadge(tester, theme: theme, number: n, textScale: scale);

          expect(tester.takeException(), isNull);
          expect(tester.getSize(find.byType(StintBadge)),
              const Size.square(StintBadge.size));

          final text = tester.widget<Text>(find.text('$n'));
          expect(text.textScaler, TextScaler.noScaling);

          // The number stays inside the disc.
          final badge = tester.getRect(find.byType(StintBadge));
          final label = tester.getRect(find.text('$n'));
          expect(badge.contains(label.topLeft), isTrue);
          expect(badge.contains(label.bottomRight), isTrue);
        }
      });
    }

    testWidgets('fill and number colour come from the theme — $name',
        (tester) async {
      await pumpBadge(tester, theme: theme, number: 3);

      expect(decorationOf(tester).color, palette.surface);
      expect(tester.widget<Text>(find.text('3')).style!.color,
          palette.textBright);
    });
  }

  testWidgets('two digits use a smaller font than one', (tester) async {
    Future<double> fontSize(int n) async {
      await pumpBadge(tester, theme: buildDarkTheme(), number: n);
      return tester.widget<Text>(find.text('$n')).style!.fontSize!;
    }

    final one = await fontSize(9);
    final two = await fontSize(10);
    expect(two, lessThan(one));
  });

  testWidgets('ring colours repeat every six stints', (tester) async {
    Future<Color> ring(int index) async {
      await pumpBadge(tester, theme: buildDarkTheme(), number: index + 1);
      return ringOf(tester);
    }

    final first = await ring(0);
    final second = await ring(1);
    final seventh = await ring(6);
    expect(seventh, first);
    expect(second, isNot(first));
  });
}
