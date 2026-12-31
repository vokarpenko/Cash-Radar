import 'package:cash_radar/app/app_theme.dart';
import 'package:cash_radar/features/analytics/analytics_repository.dart';
import 'package:cash_radar/features/dashboard/calendar_day_sheet.dart';
import 'package:cash_radar/features/dashboard/financial_calendar.dart';
import 'package:cash_radar/features/dashboard/radar_data.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/shared/category_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

TransactionEntry operation({
  String type = 'expense',
  String accountCurrency = 'RUB',
  String? transfer,
  String? fee,
}) => TransactionEntry(
  id: 'op',
  accountId: 'a',
  accountName: 'Карта',
  accountActive: true,
  categoryId: 'c',
  categoryName: 'Еда',
  type: type,
  date: '2024-03-01',
  amount: '0.01',
  currency: 'RUB',
  accountAmount: accountCurrency == 'AMD' ? '0.07' : '0.01',
  accountCurrency: accountCurrency,
  transferGroupId: transfer,
  transferFeeGroupId: fee,
);

void main() {
  for (final (original, amount, debit, amd, rub) in [
    ('CNY', '478.95', '26200.36', 2620036, 655009),
    ('GEL', '30.78', '4415.70', 441570, 110393),
  ]) {
    test('$original uses the recorded AMD debit in AMD and RUB reports', () {
      final event = {
        'transaction_type': 'expense',
        'transaction_date': '2024-03-01',
        'category_id': 'c',
        'category_name': 'Еда',
        'amount': amount,
        'currency': original,
        'account_amount': debit,
        'account_currency': 'AMD',
      };
      final date = DateTime.utc(2024, 3, 1);
      final rates = ExchangeRates(values: {'AMD': '1', 'RUB': '4'}, asOf: date);
      final entry = TransactionEntry.fromJson({
        ...event,
        'id': 'id',
        'account_id': 'a',
        'account_active': true,
        'account_name': 'Карта',
      });
      for (final (code, expected) in [('AMD', amd), ('RUB', rub)]) {
        final report = RadarData.fromEvents(date, code, [event], rates: rates);
        expect(report.current.cumulative.single, BigInt.from(expected));
        expect(
          DayActivity([entry], code, rates).totals.expense,
          BigInt.from(expected),
        );
      }
    });
  }

  test('calendar ranks equal days together and limits outlier impact', () {
    expect(expenseLevels([0, 1, 2, 2, 3, 100000].map(BigInt.from).toList()), [
      0,
      1,
      2,
      2,
      3,
      4,
    ]);
    expect(expenseLevels([BigInt.zero, BigInt.one]), [0, 4]);
    expect(expenseLevels([BigInt.zero]), [0]);
  });

  test(
    'calendar rounds grouped expenses, counts fees and excludes transfers',
    () {
      final day = DayActivity(
        [
          operation(),
          operation(fee: 'g'),
          operation(transfer: 'g'),
          operation(type: 'income', transfer: 'g'),
          operation(type: 'income', accountCurrency: 'AMD'),
        ],
        'AMD',
        ExchangeRates(
          values: {'AMD': '1', 'RUB': '1.5'},
          asOf: DateTime.utc(2024, 3, 1),
        ),
      );
      expect(day.totals.expense, BigInt.from(3));
      expect(day.totals.income, BigInt.from(7));
      expect(day.estimated, {'expense'});
    },
  );

  testWidgets(
    'calendar shares chart data, handles leap days and opens only elapsed dates',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final today = DateTime.utc(2024, 3, 2);
      final requests = <DateTime>[], days = <DateTime>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            categoryColorsProvider.overrideWithValue(CategoryColors([])),
            radarLoaderProvider.overrideWithValue((end, code) async {
              requests.add(end);
              return RadarData.fromEvents(end, code, [
                {
                  'transaction_date': '2024-03-01',
                  'transaction_type': 'expense',
                  'category_id': 'c',
                  'category_name': 'Еда',
                  'currency': 'RUB',
                  'amount': '0.01',
                },
              ]);
            }),
            calendarDayLoaderProvider.overrideWithValue((
              date,
              code,
              rates,
            ) async {
              days.add(date);
              return DayActivity(
                date.day == 1 ? [operation()] : [],
                code,
                rates,
              );
            }),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: FinancialCalendar(
                owner: 'user',
                today: today,
                currency: 'RUB',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder cell(String key) => find.byKey(ValueKey('calendar-$key'));
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(
        tester.getCenter(cell('2024-03-01')).dx,
        closeTo(tester.getCenter(find.text('Пт')).dx, 1),
      );
      expect(find.text('Меньше'), findsNothing);
      await tap(find.byTooltip('Цвета календаря'));
      expect(find.text('Меньше'), findsOneWidget);
      expect(find.text('Больше'), findsOneWidget);
      expect(find.textContaining('Четыре оттенка'), findsOneWidget);
      await tap(find.byTooltip('Закрыть'));
      expect(find.text('Меньше'), findsNothing);
      await tap(cell('2024-03-03'));
      expect(days, isEmpty);
      await tap(cell('2024-03-01'));
      expect(days, [DateTime.utc(2024, 3, 1)]);
      expect(find.text('0.01 RUB'), findsOneWidget);
      expect(find.text('Еда'), findsOneWidget);
      await tap(find.byTooltip('Закрыть'));
      await tap(cell('2024-03-02'));
      expect(find.text('За этот день нет операций.'), findsOneWidget);
      await tap(find.byTooltip('Закрыть'));
      await tap(find.byTooltip('Предыдущий месяц'));
      expect(cell('2024-02-29'), findsOneWidget);
      expect(cell('2024-02-30'), findsNothing);
      expect(requests, [today]);
      await tap(find.byTooltip('Предыдущий месяц'));
      await tap(find.byTooltip('Предыдущий месяц'));
      expect(cell('2023-12-31'), findsOneWidget);
      expect(requests, [today, DateTime.utc(2024, 1, 31)]);
      await tap(find.byTooltip('К текущему месяцу'));
      expect(cell('2024-03-01'), findsOneWidget);
      expect(requests, hasLength(2));
    },
  );
}
