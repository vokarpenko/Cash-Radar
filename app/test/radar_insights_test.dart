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
RadarOperation payment(
  int day,
  int value, {
  String category = 'Еда',
  String merchant = '',
  int month = 12,
  String currency = 'AMD',
  bool income = false,
  bool fee = false,
  DateTime? bankTime,
}) {
  final amount = BigInt.from(value * 100);
  return RadarOperation(
    date: DateTime.utc(2026, month, day),
    isIncome: income,
    isFee: fee,
    bankTime: bankTime,
    categoryId: category,
    category: category,
    merchant: merchant,
    amount: amount,
    original: amount,
    currency: currency,
  );
}

RadarData chartFor(List<RadarOperation> rows) =>
    RadarData.fromEvents(today, 'AMD', [
      for (final row in rows)
        {
          'category_id': row.categoryId,
          'category_name': row.category,
          'transaction_type': row.isIncome ? 'income' : 'expense',
          'transaction_date': dateKey(row.date),
          'amount': ExchangeRates.display(row.amount),
          'currency': 'AMD',
        },
    ]);

List<RadarInsight> allInsights(List<RadarOperation> rows, {int? budget}) =>
    buildRadarInsights(
      chart: chartFor(rows),
      operations: rows,
      limits: {if (budget != null) 'Еда': BigInt.from(budget * 100)},
    );

List<RadarInsight> insights(List<RadarOperation> rows, {int? budget}) =>
    featuredRadarInsights(allInsights(rows, budget: budget));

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
      expect(cards.first.operations, hasLength(6));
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
      expect(card.operations, hasLength(15));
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
    final all = allInsights(rows, budget: 20000);
    final cards = featuredRadarInsights(all);
    expect(all.length, greaterThan(5));
    expect(all, containsAll(cards));
    expect(all.map((card) => card.kind), contains(InsightKind.frequent));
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

  test(
    'coffee, taxi and savings use calendar days and exclude income from spending',
    () {
      final cards = insights([
        for (var d = 1; d <= 3; d++) payment(d, 1000, merchant: 'Coffee House'),
        for (var d = 1; d <= 4; d++) payment(d, 3000, category: 'Такси'),
        payment(4, 20000, category: 'Зарплата', income: true),
        payment(4, 90000, month: 11, income: true),
      ]);
      expect(
        cards.singleWhere((c) => c.kind == InsightKind.coffee).operations,
        hasLength(3),
      );
      expect(
        cards.singleWhere((c) => c.kind == InsightKind.taxi).body,
        contains('480.00 AMD'),
      );
      final savings = cards.singleWhere((c) => c.kind == InsightKind.savings);
      expect(savings.body, contains('25%'));
      expect(savings.operations.where((row) => row.isIncome), hasLength(1));
    },
  );

  test('favorite and new merchants need distinct visits and prior history', () {
    final cards = insights([
      for (var d = 1; d <= 12; d++)
        payment(d, 1000, month: 10, merchant: 'Cafe'),
      for (var d = 1; d <= 4; d++)
        payment(d, 6000, merchant: 'Market', category: 'Продукты'),
      for (var d = 5; d <= 7; d++) payment(d, 1000, merchant: 'Cafe'),
      for (var d = 8; d <= 10; d++) payment(d, 1000, merchant: 'Other'),
      payment(25, 2000, merchant: 'Bistro', category: 'Рестораны'),
      payment(25, 3000, merchant: 'CAFE'),
    ]);
    expect(
      cards.singleWhere((c) => c.kind == InsightKind.favorite).title,
      'Market',
    );
    expect(
      cards.singleWhere((c) => c.kind == InsightKind.newMerchant).body,
      contains('Bistro'),
    );
  });

  test('night requires unambiguous matched bank time on the same date', () {
    final time = DateTime(2026, 12, 1, 5, 59);
    final times = matchedBankTimes([
      for (final id in ['a', 'a', 'b'])
        {
          'matched_transaction_id': id,
          'occurred_at': time.toUtc().toIso8601String(),
        },
      {
        'matched_transaction_id': 'b',
        'occurred_at': time
            .add(const Duration(hours: 10))
            .toUtc()
            .toIso8601String(),
      },
    ]);
    expect(times, {'a': time});
    final rows = [
      payment(1, 3000, bankTime: times['a']),
      payment(2, 3000, bankTime: time),
      payment(1, 3000, bankTime: DateTime(2026, 12, 1, 6)),
      payment(1, 1000),
    ];
    expect(insights(rows), isEmpty);
    final night = insights([
      ...rows,
      payment(2, 3000, bankTime: DateTime(2026, 12, 2)),
    ]).single;
    expect(night.kind, InsightKind.night);
    expect(night.operations, hasLength(2));
  });

  test(
    'recurring total counts each service once and fees use a 365 day window',
    () {
      final cards = insights([
        ...recurring,
        for (final m in [10, 11, 12])
          payment(7, 4000, month: m, merchant: 'Film', category: 'Кино'),
        payment(25 - 364, 110, fee: true),
        payment(25 - 365, 220, fee: true),
        payment(12, 90, fee: true),
      ]);
      expect(cards.map((e) => e.kind), [
        InsightKind.subscriptions,
        InsightKind.fees,
      ]);
      expect(cards.first.operations, hasLength(2));
      expect(cards.first.body, contains('6 500.00 AMD'));
      expect(cards.last.body, contains('200.00 AMD'));
    },
  );

  test('pace and record require complete comparison periods', () {
    final rows = [
      for (final d in [1, 3, 6, 9, 12, 15, 21, 24]) ...[
        payment(d, 3000, month: 11),
        payment(d, 5000),
      ],
    ];
    final earlier = {
      for (int m = 6; m <= 10; m++) DateTime.utc(2026, m): BigInt.from(3000000),
    };
    List<InsightKind> kinds() => buildRadarInsights(
      chart: chartFor(rows),
      operations: rows,
      limits: {},
      earlierMonths: earlier,
    ).map((e) => e.kind).toList();
    expect(kinds(), containsAll([InsightKind.record, InsightKind.pace]));
    earlier.remove(DateTime.utc(2026, 6));
    expect(kinds(), isNot(contains(InsightKind.record)));
    rows.removeWhere((e) => e.date.month == 11 && e.date.day >= 24);
    expect(kinds(), isNot(contains(InsightKind.pace)));
  });

  test('weekday and busy day compare equal windows without today', () {
    final rows = [
      for (var age = 1; age <= 56; age++)
        payment(
          25 - age,
          today.subtract(Duration(days: age)).weekday == 6 ? 6000 : 3000,
        ),
      for (var i = 0; i < 7; i++) payment(25, 3000),
    ];
    final cards = insights(rows);
    expect(
      cards.singleWhere((e) => e.kind == InsightKind.weekday).body,
      contains('субботам'),
    );
    expect(
      cards.singleWhere((e) => e.kind == InsightKind.busyDay).operations,
      hasLength(7),
    );
    expect(insights([for (var i = 0; i < 8; i++) payment(25, 3000)]), isEmpty);
  });
  testWidgets(
    'all insights includes repeated topics and opens a card beyond five',
    (tester) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rows = [
        for (var i = 1; i <= 9; i++) payment(1, 3000, category: 'Категория $i'),
      ];
      final chart = chartFor(rows);
      final all = buildRadarInsights(
        chart: chart,
        operations: rows,
        limits: {for (final row in rows) row.categoryId: row.amount},
      );
      expect(all, hasLength(9));
      expect(featuredRadarInsights(all), hasLength(1));
      var loads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            categoryColorsProvider.overrideWithValue(CategoryColors([])),
            radarLoaderProvider.overrideWithValue((_, _) async => chart),
            radarInsightsLoaderProvider.overrideWithValue((_) async {
              loads++;
              return all;
            }),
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
      expect(find.text('Категория 9'), findsNothing);
      await tester.tap(find.text('Все (9)'));
      await tester.pumpAndSettle();
      expect(find.text('Все наблюдения · 9'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      final last = find.text('Категория 9');
      final position = tester.getTopLeft(last);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(find.text('Операции · 1'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(last), position);
      await tester.tap(find.byTooltip('Закрыть'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(loads, 1);
    },
  );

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
            (_) async => allInsights(rows),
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
