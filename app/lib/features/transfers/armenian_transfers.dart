import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../accounts/money.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import '../transactions/transactions_repository.dart';

class TransferQuote {
  const TransferQuote(this.rate, this.at);
  final String rate;
  final DateTime at;

  String estimate(String rubles) {
    final rates = ExchangeRates(values: {'RUB': rate, 'AMD': '1'}, asOf: at);
    return ExchangeRates.display(
      rates.convert(ExchangeRates.cents(rubles), 'RUB', 'AMD'),
    );
  }

  String get label {
    final local = at.toLocal();
    final time = local.toString().substring(11, 16);
    return 'Rate.am · 1 RUB ≈ $rate AMD · ${dateKey(local)} $time';
  }
}

class PendingTransfer {
  const PendingTransfer({
    required this.id,
    required this.target,
    required this.name,
    required this.bank,
    required this.sent,
    required this.rubles,
    this.quote,
  });
  final String id, target, name, bank, sent, rubles;
  final TransferQuote? quote;

  factory PendingTransfer.fromJson(Map<String, dynamic> row) => PendingTransfer(
    id: row['debit_id'],
    target: row['target_id'],
    name: row['target_name'],
    bank: row['bank_code'],
    sent: row['sent_on'],
    rubles: row['rubles'],
    quote: row['rate'] == null
        ? null
        : TransferQuote(row['rate'], DateTime.parse(row['rate_at'])),
  );
}

class ArmenianTransfers {
  SupabaseClient get _client => Supabase.instance.client;

  Future<TransferQuote> quote(String bank) async {
    final response = await _client.functions
        .invoke('exchange-rates', queryParameters: {'transfer_bank': bank})
        .timeout(const Duration(seconds: 12));
    final data = response.data as Map;
    if (data['bank'] != bank) throw const FormatException('Wrong bank');
    return TransferQuote(data['rates']['RUB'], DateTime.parse(data['asOf']));
  }

  Future<String> start(
    String event,
    String source,
    String target,
    String bank,
    TransferQuote? quote,
    bool allowDuplicate,
  ) => _client.rpc<String>(
    'start_armenian_transfer',
    params: {
      'p_event_id': event,
      'p_account_id': source,
      'p_target_id': target,
      'p_bank_code': bank,
      'p_rate': quote?.rate,
      'p_rate_at': quote?.at.toUtc().toIso8601String(),
      'p_allow_duplicate': allowDuplicate,
    },
  );

  Future<List<PendingTransfer>> pending() async {
    final rows = await _client.rpc<PostgrestList>('pending_armenian_transfers');
    return rows.map(PendingTransfer.fromJson).toList();
  }

  Future<void> stop(String id) async {
    await _client.rpc('stop_armenian_transfer', params: {'p_debit_id': id});
  }

  Future<void> finish(
    String id,
    String amount,
    String date, {
    String? existing,
    bool allowDuplicate = false,
  }) async {
    await _client.rpc(
      'finish_armenian_transfer',
      params: {
        'p_debit_id': id,
        'p_amount': amount,
        'p_date': date,
        'p_existing_id': existing,
        'p_allow_duplicate': allowDuplicate,
      },
    );
  }

  Future<List<TransactionEntry>> candidates(
    PendingTransfer item,
    String amount,
    String date,
  ) async {
    final day = DateTime.parse(date);
    final rows = await _client
        .from('transaction_details')
        .select()
        .eq('account_id', item.target)
        .eq('transaction_type', 'income')
        .gte(
          'transaction_date',
          dateKey(DateTime(day.year, day.month, day.day - 1)),
        )
        .lte(
          'transaction_date',
          dateKey(DateTime(day.year, day.month, day.day + 1)),
        );
    return rows
        .map(TransactionEntry.fromJson)
        .where(
          (t) =>
              t.date.compareTo(item.sent) >= 0 &&
              t.canEdit &&
              Money.displayStored(t.accountAmount) ==
                  Money.displayStored(amount),
        )
        .toList();
  }
}

final armenianTransfersProvider = Provider(
  (ref) => ArmenianTransfers(),
  dependencies: const [],
);
final transferQuoteProvider = FutureProvider.autoDispose
    .family<TransferQuote, String>(
      (ref, bank) => ref.watch(armenianTransfersProvider).quote(bank),
      dependencies: [armenianTransfersProvider],
      retry: (_, _) => null,
    );
final pendingTransfersProvider = FutureProvider.autoDispose
    .family<List<PendingTransfer>, String>(
      (ref, owner) => ref.watch(armenianTransfersProvider).pending(),
      dependencies: [armenianTransfersProvider],
      retry: (_, _) => null,
    );
