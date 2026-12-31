import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/accounts/accounts_repository.dart';
import '../features/analytics/analytics_repository.dart';
import '../features/analytics/period_report.dart';
import '../features/dashboard/radar_data.dart';
import '../features/transactions/transactions_repository.dart';
import '../features/transfers/armenian_transfers.dart';

void invalidateLedger(WidgetRef ref) {
  ref.invalidate(pendingTransfersProvider);
  ref.invalidate(accountsProvider);
  ref.invalidate(transactionsProvider);
  ref.invalidate(monthlyAnalyticsProvider);
  ref.invalidate(periodReportProvider);
  ref.invalidate(radarDataProvider);
}
