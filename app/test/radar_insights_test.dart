import 'package:cash_radar/app/app_theme.dart';
import 'package:cash_radar/features/analytics/analytics_repository.dart';
import 'package:cash_radar/features/analytics/period_report.dart';
import 'package:cash_radar/features/dashboard/radar_data.dart';
import 'package:cash_radar/features/dashboard/radar_carousel.dart';
import 'package:cash_radar/features/dashboard/radar_insights.dart';
import 'package:cash_radar/features/dashboard/radar_insights_provider.dart';
import 'package:cash_radar/shared/category_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final today = DateTime.utc(2026, 12, 25);
RadarExpense payment(
  int day,
  int value, {
  String category = 'Еда',
  String merchant = '',
  int month = 12,
  String currency = 'AMD',
}) {
  final amount = BigInt.from(value * 100);
  return RadarExpense(
    date: DateTime.utc(2026, month, day),
    categoryId: category,
    category: category,
    merchant: merchant,
    amount: amount,
    original: amount,
    currency: currency,
  );
}

RadarData chartFor(List<RadarExpense> rows) =>
    RadarData.fromEvents(today, 'AMD', [
      for (final row in rows)
        {
          'category_id': row.categoryId,
          'category_name': row.category,
          'transaction_type': 'expense',
          'transaction_date': dateKey(row.date),
          'amount': ExchangeRates.display(row.amount),
          'currency': 'AMD',
        },
    ]);

List<RadarInsight> insights(List<RadarExpense> rows, {int? budget}) =>
    buildRadarInsights(
      chart: chartFor(rows),
      expenses: rows,
      limits: {if (budget != null) 'Еда': BigInt.from(budget * 100)},
    );

void main() {
  final recurring = [
    for (final m in [10, 11, 12])
      payment(14, 2500, month: m, merchant: 'Radio', category: 'Музыка'),
  ];
  final frequent = [
    for (var i = 1; i <= 6; i++) payment(i, 3000, merchant: 'Glovo'),
  ];
  test(
    'prioritizes a budget and avoids duplicates and stale import streaks',
    () {
      final cards = insights([
        ...recurring,
        ...frequent,
        payment(26, 9999999),
        payment(5, 100000, month: 7),
      ], budget: 20000);
      expect(cards.map((c) => c.kind), [
        InsightKind.budget,
        InsightKind.recurring,
      ]);
      expect(cards.first.body, contains('90%'));
      expect(cards.first.expenses, hasLength(6));
      expect(insights(frequent).single.kind, InsightKind.frequent);
      expect(insights([]), isEmpty);
      expect(insights([payment(1, 9000)]), isEmpty);
    },
  );
  test(
    'possible recurring charge requires matching dates, amounts and currency',
    () {
      for (final other in [
        payment(23, 2500, month: 10, merchant: 'Radio'),
        payment(14, 2500, month: 10, merchant: 'Radio', currency: 'RUB'),
        payment(14, 2501, month: 10, merchant: 'Radio'),
      ]) {
        expect(insights([other, ...recurring.skip(1)]), isEmpty);
      }
    },
  );
  test(
    'compares matching days and detects check changes even on equal totals',
    () {
      final rows = [
        for (var i = 1; i <= 5; i++) payment(i, 6000),
        for (var i = 1; i <= 10; i++) payment(i, 3000, month: 11),
        payment(29, 50000, month: 11),
      ];
      final card = insights(rows).single;
      expect(card.kind, InsightKind.average);
      expect(card.expenses, hasLength(15));
      expect(card.body, contains('100%'));
      expect(
        insights([
          for (var i = 1; i <= 4; i++) ...[
            payment(i, 3000),
            payment(i, 6000, month: 11),
          ],
        ]).single.kind,
        InsightKind.category,
      );
    },
  );
  test('caps distinct observations, uses complete weeks and bounded gaps', () {
    final rows = [
      for (int age = 1; age <= 84; age++)
        payment(today.day - age, age <= 7 ? 100 : 3000, category: 'Транспорт'),
      for (int d = 1; d <= 10; d++) payment(d, 1500, category: 'Мелочи'),
      ...recurring,
      ...frequent,
      payment(25, 50000, category: 'Техника'),
      for (int d = 1; d <= 3; d++) payment(d, 6000, category: 'Доставка еды'),
      for (int d = 1; d <= 2; d++) payment(d, 2000, category: 'Продукты'),
    ];
    final cards = insights(rows, budget: 20000);
    expect(cards, hasLength(5));
    expect(
      cards.map((c) => c.kind),
      containsAll([
        InsightKind.weekly,
        InsightKind.delivery,
        InsightKind.large,
      ]),
    );
    final gap = insights([
      for (int d = 1; d <= 13; d++) payment(d, 1000),
      payment(21, 1000),
    ]);
    expect(
      gap.map((c) => c.kind),
      containsAll([InsightKind.small, InsightKind.pause]),
    );
  });
  testWidgets('swipe through insights, see matching operations and close', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rows = [...recurring, ...frequent];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          categoryColorsProvider.overrideWithValue(CategoryColors([])),
          radarLoaderProvider.overrideWithValue((_, _) async => chartFor(rows)),
          radarInsightsLoaderProvider.overrideWithValue(
            (_) async => insights(rows),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: RadarCarousel(
                owner: 'user',
                today: today,
                currency: 'AMD',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    final cards = find.descendant(
      of: find.byType(PageView),
      matching: find.byType(Card),
    );
    expect(find.text('🔄'), findsOneWidget);
    final first = tester.getRect(cards);
    expect(first.left, 20);
    expect(first.right, 340);
    final swipe = await tester.startGesture(first.center);
    await swipe.moveBy(const Offset(-40, 0));
    await tester.pump();
    await swipe.moveBy(const Offset(-145, 0));
    await tester.pump();
    expect(cards, findsNWidgets(2));
    expect(
      tester.getRect(cards.last).left - tester.getRect(cards.first).right,
      closeTo(16, .01),
    );
    await swipe.moveBy(const Offset(-80, 0));
    await swipe.up();
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('🛍️'), findsOneWidget);
    expect(tester.getRect(cards), first);
    await tester.tap(find.text('Glovo'));
    await tester.pumpAndSettle();
    expect(find.text('Операции · 6'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });
}
