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
      const labels = ['Радар', 'Счета', 'Операции', 'Аналитика', 'Импорт'];
      final slotWidth = (width - 40) / labels.length;
      final icons = tester.widgetList<Icon>(find.byType(Icon)).toList();
      expect(
        icons.map((icon) => icon.icon),
        AppTab.values.map((tab) => tab.mobileIcon),
      );
      final initialCenters = [
        for (final icon in icons) tester.getCenter(find.byIcon(icon.icon!)),
      ];

      const yellow = Color(0xffffd600);
      final activeColor = brightness == Brightness.dark
          ? yellow
          : const Color(0xff1c1c1e);
      final pill = find.descendant(
        of: find.byType(AnimatedAlign),
        matching: find.byType(DecoratedBox),
      );
      expect(pill, findsOneWidget);
      final decoration =
          tester.widget<DecoratedBox>(pill).decoration as ShapeDecoration;
      expect(decoration.color, yellow.withValues(alpha: .28));
      expect(
        (decoration.shape as StadiumBorder).side.color,
        yellow.withValues(alpha: .45),
      );
      expect(tester.getCenter(pill).dx, closeTo(initialCenters.first.dx, .001));

      void checkSlots() {
        expect(tester.getSize(pill).width, closeTo(slotWidth, .001));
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
          final color = active ? activeColor : const Color(0xff8e8e93);
          expect(style.color, color);
          expect(tester.widget<Icon>(icon).color, color);
        }
      }

      checkSlots();
      // Redirect the moving pill before it settles. The slots must stay fixed.
      for (final label in [
        'Операции',
        'Импорт',
        'Счета',
        'Радар',
        'Аналитика',
      ]) {
        final from = tester.getCenter(pill).dx;
        final target = tester.getCenter(find.byTooltip(label)).dx;
        await tester.tap(find.byTooltip(label));
        await tester.pump();
        expect(tester.getCenter(pill).dx, closeTo(from, .001));
        expect(selected.mobileLabel, label);
        checkSlots();
        await tester.pump(const Duration(milliseconds: 90));
        final progress = (tester.getCenter(pill).dx - from) / (target - from);
        expect(progress, inExclusiveRange(0, 1));
        checkSlots();
      }
      await tester.pump(const Duration(milliseconds: 210));
      expect(
        tester.getCenter(pill).dx,
        closeTo(initialCenters[selected.index].dx, .001),
      );
      await tester.pumpAndSettle();
      checkSlots();
      for (final label in labels) {
        await tester.tap(find.byTooltip(label));
        await tester.pumpAndSettle();
        final outline = (decoration.shape as StadiumBorder).getOuterPath(
          tester.getRect(pill),
        );
        final caption = tester.getRect(find.text(label));
        for (final point in [
          caption.topLeft,
          caption.topRight,
          caption.bottomLeft,
          caption.bottomRight,
        ]) {
          expect(outline.contains(point), isTrue, reason: '$label at $width');
        }
      }
      expect(tester.takeException(), isNull);
    });
  }
}
