import 'package:cash_radar/app/app_navigation.dart';
import 'package:cash_radar/app/floating_nav_bar.dart';
import 'package:cash_radar/shared/category_colors.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cash_radar/app/app_theme.dart';
import 'package:cash_radar/features/analytics/analytics_repository.dart';
import 'package:cash_radar/features/dashboard/expense_chart.dart';
import 'package:cash_radar/features/dashboard/radar_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> expense(String date, String name, String amount) => {
  'transaction_type': 'expense',
  'transaction_date': date,
  'category_name': name,
  'category_id': name,
  'currency': 'AMD',
  'amount': amount,
};

void main() {
  test('keeps the full total but compares matching days after February', () {
    final data = RadarData.fromEvents(DateTime.utc(2024, 3, 31), 'AMD', [
      expense('2024-02-29', 'Еда', '10'),
      expense('2024-03-29', 'Еда', '30'),
      expense('2024-03-30', 'Такси', '80'),
      {...expense('2024-03-02', 'Доход', '500'), 'transaction_type': 'income'},
    ]);
    expect(data.commonDays, 29);
    expect(data.current.cumulative.last, BigInt.from(11000));
    expect(data.delta, BigInt.from(2000));
    final row = data.changes().single;
    expect(row.name, 'Еда');
    expect(row.previous, BigInt.from(1000));
    expect(row.current, BigInt.from(3000));
    expect(row.delta, BigInt.from(2000));
  });
  test(
    'uses booked and converted amounts and skips future expenses across year boundary',
    () {
      final data = RadarData.fromEvents(
        DateTime.utc(2026, 1, 3),
        'AMD',
        [
          expense('2025-12-01', 'Такси', '15'),
          expense('2025-12-10', 'Такси', '60'),
          {
            ...expense('2026-01-01', 'Еда', '1'),
            'currency': 'USD',
            'account_currency': 'AMD',
            'account_amount': '370',
          },
          {
            ...expense('2026-01-01', 'Еда', '2'),
            'currency': 'RUB',
            'account_currency': 'RUB',
          },
          expense('2026-01-03', 'Еда', '3'),
          expense('2026-01-04', 'Еда', '100'),
        ],
        rates: ExchangeRates(
          values: {'RUB': '4.25', 'AMD': '1'},
          asOf: DateTime.utc(2026),
        ),
      );
      expect(data.current.cumulative, [37850, 37850, 38150].map(BigInt.from));
      expect(data.delta, BigInt.from(36650));
      expect(data.changes().last.name, 'Такси');
      expect(data.changes().last.delta, BigInt.from(-1500));
    },
  );

  testWidgets('scrub the chart and open category changes', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = RadarData.fromEvents(DateTime.utc(2026, 12, 20), 'AMD', [
      expense('2026-11-01', 'Такси', '100'),
      expense('2026-12-02', 'Такси', '110'),
      expense('2026-12-18', 'Кафе', '40'),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          categoryColorsProvider.overrideWithValue(CategoryColors([])),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Scaffold(
            extendBody: true,
            bottomNavigationBar: FloatingNavBar(
              selected: AppTab.dashboard,
              onSelected: (_) {},
            ),
            body: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) =>
                      ListView(children: [ExpenseChart(data: data)]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('+50,0%'), findsOneWidget);
    final chart = find.byKey(const ValueKey('radar-chart'));
    await tester.drag(chart, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 декабря'), findsOneWidget);
    expect(find.text('0.00'), findsOneWidget);
    await tester.tap(find.text('К сегодняшнему дню'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Что изменилось по категориям'));
    await tester.pumpAndSettle();
    expect(find.text('Кафе'), findsOneWidget);
    expect(find.text('+40.00'), findsOneWidget);
    expect(find.text('+50.00 AMD'), findsOneWidget);
    expect(find.text('100.00 → 110.00'), findsOneWidget);
    expect(find.byIcon(Icons.local_taxi_outlined), findsOneWidget);
    final sheet = tester.getRect(find.byType(BottomSheet));
    expect(sheet, const Rect.fromLTWH(0, 0, 360, 780));
    expect(find.byTooltip('Радар').hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byTooltip('Радар').hitTestable(), findsOneWidget);
  });
}
