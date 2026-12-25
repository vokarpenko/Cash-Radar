import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/postgrest_pages.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import 'radar_data.dart';
import 'radar_insights.dart';

// Optional evidence must not disable the existing highlights if unavailable.
Future<PostgrestList> _optionalRows(
  Future<PostgrestList> Function() load,
) async {
  try {
    return await load();
  } on Exception {
    return const [];
  }
}

/// Duplicate links must never multiply the amount or give an ambiguous time.
Map<String, DateTime> matchedBankTimes(PostgrestList events) {
  final times = <String, DateTime>{};
  final conflicts = <String>{};
  for (final event in events) {
    final id = event['matched_transaction_id'] as String?;
    final time = DateTime.tryParse(
      event['occurred_at'] as String? ?? '',
    )?.toLocal();
    if (id == null || time == null) continue;
    if (times[id] != null && times[id] != time) conflicts.add(id);
    times[id] = time;
  }
  times.removeWhere((id, _) => conflicts.contains(id));
  return times;
}

Future<List<RadarInsight>> _loadInsights(RadarData chart) async {
  final client = Supabase.instance.client;
  final start = chart.current.start;
  final today = DateTime.utc(
    start.year,
    start.month,
    chart.current.daily.length,
  );
  final since = today.subtract(const Duration(days: 89));
  final yearStart = today.subtract(const Duration(days: 364));
  final beforePrevious = DateTime.utc(start.year, start.month - 1, 0);
  final checkRecord = monthCovered(
    chart.previous.daily.indexed
        .where((e) => e.$2.isNotEmpty)
        .map((e) => DateTime.utc(start.year, start.month - 1, e.$1 + 1)),
  );
  // Read individual rows only for the last 90 days, current income and fees.
  final base = client
      .from('transaction_details')
      .select(
        'id,transaction_type,transaction_date,category_id,category_name,merchant_name,amount,currency,account_amount,account_currency',
      )
      .eq('status', 'confirmed')
      .eq('is_internal_transfer', false)
      .isFilter('transfer_group_id', null)
      .lte('transaction_date', dateKey(today));
  final query = base
      .gte('transaction_date', dateKey(since))
      .or(
        'transaction_type.eq.expense,and(transaction_type.eq.income,transaction_date.gte.${dateKey(start)})',
      )
      .order('transaction_date', ascending: false)
      .order('id');
  final fees = base
      .eq('transaction_type', 'expense')
      .gte('transaction_date', dateKey(yearStart))
      .or(
        'transfer_fee_group_id.not.is.null,raw_description.ilike."Комиссия:*",category_name.ilike.Комисси*,category_name.ilike."Банковские комиссии"',
      )
      .order('transaction_date', ascending: false)
      .order('id');
  final events = client
      .from('notification_event_details')
      .select('id,matched_transaction_id,occurred_at')
      .eq('time_source', 'bank')
      .eq('kind', 'purchase')
      .not('matched_transaction_id', 'is', null)
      .isFilter('dismissed_at', null)
      .gte('matched_date', dateKey(start))
      .lte('matched_date', dateKey(today))
      .order('id');
  final results = await Future.wait([
    readPostgrestPages(query.range),
    readPostgrestPages(
      client
          .rpc<PostgrestList>(
            'effective_monthly_budgets',
            params: {'p_month': dateKey(start)},
          )
          .range,
    ),
    _optionalRows(() => readPostgrestPages(fees.range)),
    _optionalRows(() => readPostgrestPages(events.range)),
    if (checkRecord)
      _optionalRows(
        () => loadPeriodActivity(
          client,
          DateTime.utc(start.year, start.month - 6),
          beforePrevious,
        ),
      ),
  ]);
  final budgets = results[1];
  final feeIds = {for (final row in results[2]) row['id'] as String};
  final rows = {
    for (final row in [...results[0], ...results[2]]) row['id'] as String: row,
  }.values;
  final times = matchedBankTimes(results[3]);
  final older = checkRecord
      ? results[4].where((e) => e['transaction_type'] == 'expense')
      : const <PostgrestMap>[];
  final code = chart.currency;
  bool needsRate(PostgrestMap e) =>
      e['currency'] != code && e['account_currency'] != code;
  final convert = rows.any(needsRate) || budgets.any(needsRate);
  final rates = convert || older.any(needsRate)
      ? await RateQuoteCache.load(client)
      : null;
  final monthly = <DateTime, BigInt>{};
  final dates = <DateTime, Set<DateTime>>{};
  for (final event in older) {
    final day = calendarDay(
      DateTime.parse(event['transaction_date'] as String),
    );
    final month = DateTime.utc(day.year, day.month);
    (dates[month] ??= {}).add(day);
    monthly[month] =
        (monthly[month] ?? BigInt.zero) + periodAmount(event, code, rates);
  }
  monthly.removeWhere((month, _) => !monthCovered(dates[month]!));
  final limits = <String, BigInt>{};
  for (final b in budgets) {
    final amount = ExchangeRates.cents(b['amount'] as String);
    final currency = b['currency'] as String;
    limits[b['category_id'] as String] = currency == code
        ? amount
        : rates!.convert(amount, currency, code);
  }
  return buildRadarInsights(
    chart: chart,
    limits: limits,
    approximate: convert,
    earlierMonths: monthly,
    operations: [
      for (final row in rows)
        RadarOperation(
          isIncome: row['transaction_type'] == 'income',
          isFee: feeIds.contains(row['id']),
          bankTime: times[row['id']],
          date: calendarDay(DateTime.parse(row['transaction_date'] as String)),
          categoryId: row['category_id'] as String,
          category: row['category_name'] as String,
          merchant: (row['merchant_name'] as String? ?? '').trim(),
          amount: periodAmount(row, code, rates),
          original: ExchangeRates.cents(row['amount'] as String),
          currency: row['currency'] as String,
        ),
    ],
  );
}

final radarInsightsLoaderProvider = Provider(
  (ref) => _loadInsights,
  dependencies: const [],
);

final radarInsightsProvider = FutureProvider.autoDispose
    .family<List<RadarInsight>, (String, DateTime, String)>(
      (ref, key) async {
        final load = ref.watch(radarInsightsLoaderProvider);
        final chart = await ref.watch(radarDataProvider(key).future);
        if (!ref.mounted) return const [];
        return load(chart);
      },
      dependencies: [radarInsightsLoaderProvider, radarDataProvider],
      retry: (_, _) => null,
    );
