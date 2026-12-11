import '../../app/main_scroll_area.dart';
import '../../shared/mobile_refresh.dart';
import '../../shared/loading_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/auth_navigation.dart';
import '../accounts/accounts_repository.dart';
import '../analytics/analytics_format.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import '../settings/currency_repository.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final month = DateTime(now.year, now.month);
    final owner = ref.watch(authNavigationProvider).userId;
    final accounts = ref.watch(accountsProvider);
    final currency = ref.watch(baseCurrencyProvider);
    return MobileRefresh(
      onRefresh: () async {
        final owner = ref.read(authNavigationProvider).userId;
        final currency = ref.read(baseCurrencyProvider).asData?.value;
        ref.invalidate(periodReportProvider);
        await waitForRefresh([
          ref.refresh(accountsProvider.future),
          ref.refresh(baseCurrencyProvider.future),
          if (owner != null && currency != null)
            ref.refresh(
              monthlyAnalyticsProvider((
                owner,
                dateKey(month),
                currency,
              )).future,
            ),
        ]);
      },
      child: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        controller: MainScrollArea.controllerOf(context),
        children: [
          Text('Обзор', style: theme.textTheme.headlineMedium),
          const SizedBox(height: 24),
          _OverviewCard(
            title: 'Остатки на активных счетах',
            action: 'Все счета',
            onOpen: () => context.go('/accounts'),
            child: accounts.when(
              skipLoadingOnRefresh: false,
              loading: () => const SkeletonLine(width: 160, height: 18),
              error: (_, _) =>
                  _Retry(onPressed: () => ref.invalidate(accountsProvider)),
              data: (items) {
                final totals = <String, BigInt>{};
                for (final account in items.where(
                  (account) => account.isActive,
                )) {
                  totals.update(
                    account.currency,
                    (balance) =>
                        balance + ExchangeRates.cents(account.currentBalance),
                    ifAbsent: () => ExchangeRates.cents(account.currentBalance),
                  );
                }
                if (totals.isEmpty) {
                  return const Text('Добавьте активный счёт.');
                }
                final currencies = totals.keys.toList()..sort();
                return Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    for (final code in currencies)
                      Text(
                        '${analyticsAmount(totals[code]!)} $code',
                        style: theme.textTheme.titleLarge,
                      ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          _OverviewCard(
            title: 'Доходы и расходы за месяц',
            action: 'Открыть аналитику',
            onOpen: () => context.go('/analytics'),
            child: currency.when(
              skipLoadingOnRefresh: false,
              loading: () => const SkeletonLine(width: 160, height: 18),
              error: (_, _) =>
                  _Retry(onPressed: () => ref.invalidate(baseCurrencyProvider)),
              data: (code) {
                if (owner == null) return const SizedBox.shrink();
                final period = monthlyAnalyticsProvider((
                  owner,
                  dateKey(month),
                  code,
                ));
                return ref
                    .watch(period)
                    .when(
                      skipLoadingOnRefresh: false,
                      loading: () => const SkeletonLine(width: 160, height: 18),
                      error: (_, _) =>
                          _Retry(onPressed: () => ref.invalidate(period)),
                      data: (report) => _MonthlyTotals(report: report),
                    );
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('История операций'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/transactions'),
            ),
          ),
        ],
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.title,
    required this.action,
    required this.onOpen,
    required this.child,
  });

  final String title, action;
  final VoidCallback onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          child,
          const SizedBox(height: 8),
          TextButton(onPressed: onOpen, child: Text(action)),
        ],
      ),
    ),
  );
}

class _Retry extends StatelessWidget {
  const _Retry({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    child: const Text('Не удалось загрузить. Повторить'),
  );
}

class _MonthlyTotals extends StatelessWidget {
  const _MonthlyTotals({required this.report});
  final MonthlyAnalytics report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totals = {'income': BigInt.zero, 'expense': BigInt.zero};
    for (final row in report.rows) {
      totals[row.type] = totals[row.type]! + row.spent;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 28,
          runSpacing: 12,
          children: [
            for (final (type, label) in [
              ('income', 'Доходы'),
              ('expense', 'Расходы'),
            ])
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label),
                  Text(
                    '${analyticsAmount(totals[type]!)} ${report.currency}',
                    style: theme.textTheme.titleLarge,
                  ),
                ],
              ),
          ],
        ),
        if (report.ratesAsOf != null) ...[
          const SizedBox(height: 8),
          Text(
            'Часть сумм пересчитана по текущему курсу.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}
