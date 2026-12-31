import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/auth_navigation.dart';
import '../../app/main_scroll_area.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/mobile_refresh.dart';
import '../accounts/accounts_repository.dart';
import '../analytics/analytics_format.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import '../settings/currency_repository.dart';
import '../transfers/pending_transfer_cards.dart';
import '../transfers/armenian_transfers.dart';
import 'active_balances.dart';
import 'expense_chart.dart';
import 'financial_calendar.dart';
import 'radar_attention.dart';
import 'radar_attention_data.dart';
import 'radar_carousel.dart';
import 'radar_data.dart';

class RadarScreen extends ConsumerStatefulWidget {
  const RadarScreen({super.key});

  @override
  ConsumerState<RadarScreen> createState() => _RadarScreenState();
}

class _RadarScreenState extends ConsumerState<RadarScreen> {
  late Timer _midnight;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(radarAttentionProvider);
        ref.invalidate(pendingTransfersProvider);
      },
    );
    _scheduleRollover();
  }

  void _scheduleRollover() {
    final now = DateTime.now();
    _midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        setState(_scheduleRollover);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _midnight.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(authNavigationProvider).userId;
    final today = calendarDay(DateTime.now());
    // Release the counts while another tab is active. Returning to Radar
    // must reflect edits, imports and notification matches made elsewhere.
    final attention = owner != null && TickerMode.valuesOf(context).enabled
        ? ref.watch(radarAttentionProvider((owner, today)))
        : const AsyncLoading<RadarAttentionData>();
    final currency = ref.watch(baseCurrencyProvider);
    final accounts = ref.watch(accountsProvider);
    final theme = Theme.of(context);
    const balancesLoading = Padding(
      padding: EdgeInsets.symmetric(vertical: 24),
      child: SkeletonLine(height: 20),
    );
    Widget retry(VoidCallback onRetry) => TextButton(
      onPressed: onRetry,
      child: const Text('Не удалось загрузить. Повторить'),
    );
    final chart = currency.when(
      loading: () => const ExpenseChartSkeleton(),
      error: (_, _) => retry(() => ref.invalidate(baseCurrencyProvider)),
      data: (code) {
        if (owner == null) return const SizedBox.shrink();
        final query = radarDataProvider((owner, today, code));
        return ref
            .watch(query)
            .when(
              loading: () => const ExpenseChartSkeleton(),
              error: (_, _) => retry(() => ref.invalidate(query)),
              data: (data) => ExpenseChart(key: ObjectKey(data), data: data),
            );
      },
    );

    return MobileRefresh(
      onRefresh: () async {
        final code = ref.read(baseCurrencyProvider).asData?.value;
        ref.invalidate(radarDataProvider);
        ref.invalidate(pendingTransfersProvider);
        ref.invalidate(periodReportProvider);
        ref.invalidate(monthlyAnalyticsProvider);
        await waitForRefresh([
          ref.refresh(accountsProvider.future),
          if (owner != null)
            ref.refresh(radarAttentionProvider((owner, today)).future),
          ref.refresh(baseCurrencyProvider.future),
          if (owner != null && code != null)
            ref.read(radarDataProvider((owner, today, code)).future),
        ]);
      },
      child: ListView(
        key: const PageStorageKey('radar'),
        controller: MainScrollArea.controllerOf(context),
        padding: EdgeInsets.only(bottom: MainScrollArea.bottomSpacing(context)),
        children: [
          if (owner != null) PendingTransferCards(owner),
          if (owner != null) ...[
            RadarAttention(owner: owner, today: today, state: attention),
            const SizedBox(height: 12),
          ],
          chart,
          if (owner != null && !currency.hasError) ...[
            const SizedBox(height: 18),
            RadarCarousel(owner: owner, today: today, currency: currency.value),
          ],
          if (owner != null && !currency.hasError) ...[
            const SizedBox(height: 8),
            FinancialCalendar(
              key: ValueKey(owner),
              owner: owner,
              today: today,
              currency: currency.value,
            ),
          ],
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: accounts.when(
              loading: () => balancesLoading,
              error: (_, _) => retry(() => ref.invalidate(accountsProvider)),
              data: (items) {
                final totals = activeBalances(items);
                final codes = totals.keys.toList()..sort();
                return InkWell(
                  onTap: () => context.go('/accounts'),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'На счетах',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            const Icon(Icons.chevron_right, size: 20),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (totals.isEmpty)
                          const Text('Добавьте активный счёт')
                        else
                          Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            children: [
                              for (final code in codes)
                                Text(
                                  '${analyticsAmount(totals[code]!)} $code',
                                  style: theme.textTheme.titleMedium,
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
