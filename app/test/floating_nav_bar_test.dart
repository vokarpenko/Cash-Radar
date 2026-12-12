import 'package:cash_radar/app/app_navigation.dart';
import 'package:cash_radar/app/app_theme.dart';
import 'package:cash_radar/app/floating_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (width, scale, brightness) in [
    (360.0, 1.0, Brightness.light),
    (320.0, 2.0, Brightness.dark),
    (383.0, 1.0, Brightness.dark),
  ]) {
    testWidgets('five fixed tabs at width $width and text scale $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      tester.view.padding = const FakeViewPadding(bottom: 34);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var selected = AppTab.dashboard;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              extendBody: true,
              bottomNavigationBar: FloatingNavBar(
                selected: selected,
                onSelected: (tab) => setState(() => selected = tab),
              ),
            ),
          ),
        ),
      );
      final glass = find.byType(BackdropFilter);
      expect(tester.getRect(glass), Rect.fromLTWH(16, 688, width - 32, 66));
      const labels = ['Обзор', 'Счета', 'Операции', 'Аналитика', 'Импорт'];
      final slotWidth = (width - 40) / labels.length;
      final icons = tester.widgetList<Icon>(find.byType(Icon)).toList();
      expect(
        icons.map((icon) => icon.icon),
        AppTab.values.map((tab) => tab.icon),
      );
      final initialCenters = [
        for (final icon in icons) tester.getCenter(find.byIcon(icon.icon!)),
      ];

      void checkSlots() {
        expect(find.byType(Text), findsNWidgets(5));
        for (final (index, label) in labels.indexed) {
          final slot = tester.getRect(find.byTooltip(label));
          expect(slot.left, closeTo(20 + slotWidth * index, .001));
          expect(slot.width, closeTo(slotWidth, .001));
          expect(slot.height, 58);
          final icon = find.byIcon(icons[index].icon!);
          expect(tester.getCenter(icon), initialCenters[index]);
          expect(tester.getCenter(icon).dx, closeTo(slot.center.dx, .001));
          expect(tester.getSize(icon), const Size.square(22));
          final caption = find.text(label);
          final bounds = tester.getRect(caption);
          expect(bounds.left, greaterThanOrEqualTo(slot.left));
          expect(bounds.right, lessThanOrEqualTo(slot.right));
          expect(bounds.top, greaterThan(tester.getBottomLeft(icon).dy));
          expect(bounds.bottom, lessThan(slot.bottom));
          final active = index == selected.index;
          final style = tester.widget<Text>(caption).style!;
          expect(style.fontWeight, active ? FontWeight.w700 : FontWeight.w500);
          expect(
            style.color,
            active ? const Color(0xff1c1c1e) : const Color(0xff8e8e93),
          );
        }
      }

      checkSlots();
      // Interrupt the fill animation to catch any movement between frames.
      for (final label in [
        'Операции',
        'Импорт',
        'Счета',
        'Обзор',
        'Аналитика',
      ]) {
        await tester.tap(find.byTooltip(label));
        await tester.pump();
        expect(selected.label, label);
        checkSlots();
        await tester.pump(const Duration(milliseconds: 90));
        checkSlots();
      }
      await tester.pumpAndSettle();
      checkSlots();
      expect(tester.takeException(), isNull);
    });
  }
}
