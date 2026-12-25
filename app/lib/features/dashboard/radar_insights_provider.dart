import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/postgrest_pages.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import 'radar_data.dart';
import 'radar_insights.dart';

Future<List<RadarInsight>> _loadInsights(RadarData chart) async {
  final client = Supabase.instance.client;
  final start = chart.current.start;
  final today = DateTime.utc(
    start.year,
    start.month,
    chart.current.daily.length,
  );
  final since = today.subtract(const Duration(days: 89));
  final query = client
      .from('transaction_details')
      .select(
        'id,transaction_date,category_id,category_name,merchant_name,amount,currency,account_amount,account_currency',
      )
      .eq('status', 'confirmed')
      .eq('transaction_type', 'expense')
      .eq('is_internal_transfer', false)
      .isFilter('transfer_group_id', null)
      .gte('transaction_date', dateKey(since))
      .lte('transaction_date', dateKey(today))
      .order('transaction_date', ascending: false)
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
  ]);
  final rows = results.first, budgets = results.last;
  final code = chart.currency;
  final convert =
      rows.any((e) => e['currency'] != code && e['account_currency'] != code) ||
      budgets.any((b) => b['currency'] != code);
  final rates = convert ? await RateQuoteCache.load(client) : null;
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
    expenses: [
      for (final row in rows)
        RadarExpense(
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
