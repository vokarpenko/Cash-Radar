import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/category_badge.dart';
import '../../shared/postgrest_pages.dart';
import '../accounts/money.dart';
import '../analytics/analytics_format.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import '../transactions/transactions_repository.dart';

class DayActivity {
  DayActivity(this.items, String currency, ExchangeRates? rates) {
    // Match period_analytics_activity: round once per group, not per purchase.
    final foreign = <(String, String, String, String, String), BigInt>{};
    for (final item in items) {
      if (item.isTransfer) continue;
      if (item.currency == currency || item.accountCurrency == currency) {
        final amount = item.currency == currency
            ? item.amount
            : item.accountAmount;
        totals.add(item.type, ExchangeRates.cents(amount), 1);
      } else {
        final key = (
          item.type,
          item.accountId,
          item.categoryId,
          item.currency,
          item.accountCurrency,
        );
        foreign[key] =
            (foreign[key] ?? BigInt.zero) +
            ExchangeRates.cents(
              transactionOnlyCurrencies.contains(item.currency)
                  ? item.accountAmount
                  : item.amount,
            );
        totals.count++;
        estimated.add(item.type);
      }
    }
    for (final entry in foreign.entries) {
      totals.add(
        entry.key.$1,
        rates!.convert(
          entry.value,
          transactionOnlyCurrencies.contains(entry.key.$4)
              ? entry.key.$5
              : entry.key.$4,
          currency,
        ),
        0,
      );
    }
  }

  final List<TransactionEntry> items;
  final totals = Turnover();
  final estimated = <String>{};
}

final calendarDayLoaderProvider = Provider(
  (ref) => _loadDay,
  dependencies: const [],
);

Future<DayActivity> _loadDay(
  DateTime date,
  String currency,
  ExchangeRates? rates,
) async {
  final client = Supabase.instance.client;
  final query = client
      .from('transaction_details')
      .select()
      .eq('transaction_date', dateKey(date))
      .eq('status', 'confirmed')
      .order('created_at', ascending: false)
      .order('id');
  final rows = await readPostgrestPages(query.range);
  final items = rows.map(TransactionEntry.fromJson).toList(growable: false);
  if (rates == null &&
      items.any(
        (item) =>
            !item.isTransfer &&
            item.currency != currency &&
            item.accountCurrency != currency,
      )) {
    rates = await RateQuoteCache.load(client);
  }
  return DayActivity(items, currency, rates);
}

final _activityProvider = FutureProvider.autoDispose
    .family<DayActivity, (DateTime, String, ExchangeRates?)>(
      (ref, key) =>
          ref.watch(calendarDayLoaderProvider)(key.$1, key.$2, key.$3),
      dependencies: [calendarDayLoaderProvider],
      retry: (_, _) => null,
    );

class CalendarDaySheet extends ConsumerWidget {
  const CalendarDaySheet({
    super.key,
    required this.date,
    required this.currency,
    required this.rates,
  });
  final DateTime date;
  final String currency;
  final ExchangeRates? rates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final query = _activityProvider((date, currency, rates));
    final label = MaterialLocalizations.of(context).formatFullDate(date);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${label[0].toUpperCase()}${label.substring(1)}',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: ref
                .watch(query)
                .when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(48),
                    child: CircularProgressIndicator(),
                  ),
                  error: (_, _) => Padding(
                    padding: const EdgeInsets.all(24),
                    child: TextButton.icon(
                      onPressed: () => ref.invalidate(query),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Загрузить операции ещё раз'),
                    ),
                  ),
                  data: (day) => ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                    itemCount: day.items.length + 1,
                    itemBuilder: (context, index) {
                      if (index > 0) return _Operation(day.items[index - 1]);
                      if (day.items.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Text('За этот день нет операций.'),
                        );
                      }
                      Widget total(
                        String title,
                        String type,
                        BigInt amount,
                      ) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.bodySmall),
                          Text(
                            '${day.estimated.contains(type) ? '≈ ' : ''}${analyticsAmount(amount)} $currency',
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 18,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              total('Расходы', 'expense', day.totals.expense),
                              total('Доходы', 'income', day.totals.income),
                            ],
                          ),
                          if (day.estimated.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                '≈ По текущему курсу',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          const Divider(height: 28),
                          Text(
                            'Операции · ${day.items.length}',
                            style: theme.textTheme.titleSmall,
                          ),
                          if (day.items.any((item) => item.isTransfer))
                            Text(
                              'Переводы между своими счетами не входят в итоги.',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      );
                    },
                  ),
                ),
          ),
        ],
      ),
    );
  }
}

class _Operation extends StatelessWidget {
  const _Operation(this.item);
  final TransactionEntry item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final category = item.isTransfer ? 'Перевод' : item.categoryName;
    final merchant = item.merchantName?.trim() ?? '';
    final sign = item.type == 'income' ? '+' : '−';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          CategoryBadge.icon(
            category,
            kind: item.type,
            categoryId: item.categoryId,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text(
                      merchant.isEmpty ? category : merchant,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      '$sign${analyticsAmount(ExchangeRates.cents(item.amount))} ${item.currency}',
                      style: theme.textTheme.titleSmall,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  merchant.isEmpty
                      ? item.accountName
                      : '$category · ${item.accountName}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
