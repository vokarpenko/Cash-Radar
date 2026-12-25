import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/cached_ledger_query.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';

class ExpenseMonth {
  ExpenseMonth(this.start, int days)
    : daily = List.generate(days, (_) => <String, BigInt>{});

  final DateTime start;
  final List<Map<String, BigInt>> daily;
  late final List<BigInt> cumulative = _totals();

  List<BigInt> _totals() {
    var sum = BigInt.zero;
    return [
      for (final day in daily) sum = day.values.fold(sum, (a, b) => a + b),
    ];
  }
}

class CategoryChange {
  CategoryChange(this.id, this.name, this.previous, this.current);
  final String id, name;
  final BigInt previous, current;
  BigInt get delta => current - previous;
}

class RadarData {
  RadarData.fromEvents(
    DateTime today,
    this.currency,
    Iterable<Map<String, dynamic>> events, {
    this.rates,
  }) : current = ExpenseMonth(DateTime.utc(today.year, today.month), today.day),
       previous = ExpenseMonth(
         DateTime.utc(today.year, today.month - 1),
         DateTime.utc(today.year, today.month, 0).day,
       ) {
    final end = calendarDay(today);
    for (final event in events) {
      if (event['transaction_type'] != 'expense') continue;
      final date = calendarDay(
        DateTime.parse(event['transaction_date'] as String),
      );
      if (date.isBefore(previous.start) || date.isAfter(end)) {
        continue;
      }
      final month = date.isBefore(current.start) ? previous : current;
      final id = event['category_id'] as String;
      names[id] = event['category_name'] as String;
      final amount = periodAmount(event, currency, rates);
      month.daily[date.day - 1].update(
        id,
        (total) => total + amount,
        ifAbsent: () => amount,
      );
    }
  }

  final ExpenseMonth current, previous;
  final String currency;
  final ExchangeRates? rates;
  DateTime? get ratesAsOf => rates?.asOf;
  final names = <String, String>{};
  int get commonDays => math.min(current.daily.length, previous.daily.length);
  BigInt get delta =>
      current.cumulative[commonDays - 1] - previous.cumulative[commonDays - 1];
  bool get hasHistory => previous.cumulative.last > BigInt.zero;

  List<CategoryChange> changes() {
    Map<String, BigInt> totals(ExpenseMonth month) {
      final result = <String, BigInt>{};
      for (final day in month.daily.take(commonDays)) {
        for (final e in day.entries) {
          result[e.key] = (result[e.key] ?? BigInt.zero) + e.value;
        }
      }
      return result;
    }

    final before = totals(previous);
    final after = totals(current);
    final rows = <CategoryChange>[];
    for (final entry in names.entries) {
      final oldAmount = before[entry.key] ?? BigInt.zero;
      final newAmount = after[entry.key] ?? BigInt.zero;
      if (newAmount != oldAmount) {
        rows.add(CategoryChange(entry.key, entry.value, oldAmount, newAmount));
      }
    }
    return rows..sort((a, b) => b.delta.abs().compareTo(a.delta.abs()));
  }
}

Future<RadarData> loadRadar(DateTime today, String currency) async {
  final client = Supabase.instance.client;
  final rows = await loadPeriodActivity(
    client,
    today.year == 1900 && today.month == 1
        ? DateTime.utc(1900)
        : DateTime.utc(today.year, today.month - 1),
    today,
  );
  final expenses = rows.where((e) => e['transaction_type'] == 'expense');
  final convert = expenses.any(
    (e) => e['currency'] != currency && e['account_currency'] != currency,
  );
  return RadarData.fromEvents(
    today,
    currency,
    expenses,
    rates: convert ? await RateQuoteCache.load(client) : null,
  );
}

final radarLoaderProvider = Provider(
  (ref) => loadRadar,
  dependencies: const [],
);

final radarDataProvider = AsyncNotifierProvider.autoDispose
    .family<
      CachedLedgerQuery<RadarData>,
      RadarData,
      (String, DateTime, String)
    >(
      (key) => CachedLedgerQuery((ref) {
        final load = ref.watch(radarLoaderProvider);
        return () => load(key.$2, key.$3);
      }),
      dependencies: [radarLoaderProvider],
      retry: (_, _) => null,
    );
