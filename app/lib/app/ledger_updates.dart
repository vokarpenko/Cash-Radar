import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/accounts/accounts_repository.dart';
import '../features/analytics/analytics_repository.dart';
import '../features/analytics/period_report.dart';
import '../features/transactions/transactions_repository.dart';
import '../features/transfers/transfers_repository.dart';

void invalidateLedger(WidgetRef ref) {
  ref.invalidate(accountsProvider);
  ref.invalidate(transactionsProvider);
  ref.invalidate(monthlyAnalyticsProvider);
  ref.invalidate(periodReportProvider);
  ref.invalidate(transferCandidatesProvider);
  ref.invalidate(transferGroupsProvider);
}
