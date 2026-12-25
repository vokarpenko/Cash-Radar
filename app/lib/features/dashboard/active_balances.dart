import '../accounts/accounts_repository.dart';
import '../analytics/analytics_repository.dart';

Map<String, BigInt> activeBalances(List<AccountSummary> accounts) {
  final totals = <String, BigInt>{};
  for (final account in accounts.where((a) => a.isActive)) {
    final amount = ExchangeRates.cents(account.currentBalance);
    totals.update(
      account.currency,
      (value) => value + amount,
      ifAbsent: () => amount,
    );
  }
  return totals;
}
