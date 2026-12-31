import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/cached_ledger_query.dart';
import '../../shared/postgrest_pages.dart';
import '../accounts/money.dart';

const fallbackCategoryNames = ['Прочие расходы', 'Прочие доходы'];
const categoryReviewFilter = 'fallback';

class TransactionEntry {
  const TransactionEntry({
    required this.id,
    required this.accountId,
    required this.accountName,
    required this.accountActive,
    required this.categoryId,
    required this.categoryName,
    required this.type,
    required this.date,
    required this.amount,
    required this.currency,
    required this.accountAmount,
    required this.accountCurrency,
    this.description,
    this.merchantName,
    this.transferGroupId,
    this.transferFeeGroupId,
    this.updatedAt,
    this.postingDate,
    this.bankOperationCode,
    this.originalAmountKnown = true,
    this.isInternalTransferCategory = false,
    this.needsCategoryReview = false,
  });
  final String id,
      accountId,
      accountName,
      categoryId,
      categoryName,
      type,
      date,
      amount,
      currency,
      accountAmount,
      accountCurrency;
  final bool accountActive, needsCategoryReview;
  final String? description,
      merchantName,
      transferGroupId,
      transferFeeGroupId,
      updatedAt,
      postingDate,
      bankOperationCode;
  final bool originalAmountKnown, isInternalTransferCategory;
  bool get canEdit => transferGroupId == null && transferFeeGroupId == null;
  bool get isTransfer => transferGroupId != null || isInternalTransferCategory;

  factory TransactionEntry.fromJson(Map<String, dynamic> row) =>
      TransactionEntry(
        id: row['id'] as String,
        accountId: row['account_id'] as String,
        accountName: row['account_name'] as String,
        accountActive: row['account_active'] as bool,
        needsCategoryReview:
            row['status'] == 'confirmed' &&
            row['categorization_source'] == 'fallback' &&
            fallbackCategoryNames.contains(row['category_name']) &&
            row['transfer_group_id'] == null &&
            row['is_internal_transfer'] == false,
        categoryId: row['category_id'] as String,
        categoryName: row['category_name'] as String,
        type: row['transaction_type'] as String,
        date: row['transaction_date'] as String,
        amount: row['amount'] as String,
        currency: row['currency'] as String,
        accountAmount: row['account_amount'] as String,
        accountCurrency: row['account_currency'] as String,
        description: row['raw_description'] as String?,
        merchantName: row['merchant_name'] as String?,
        transferGroupId: row['transfer_group_id'] as String?,
        transferFeeGroupId: row['transfer_fee_group_id'] as String?,
        updatedAt: row['updated_at'] as String?,
        postingDate: row['posting_date'] as String?,
        bankOperationCode: row['bank_operation_code'] as String?,
        originalAmountKnown: row['original_amount_known'] as bool? ?? true,
        isInternalTransferCategory:
            row['is_internal_transfer'] as bool? ?? false,
      );
}

class TransactionCategory {
  const TransactionCategory({
    required this.id,
    required this.name,
    required this.kind,
    this.isInternalTransfer = false,
    this.createdAt,
  });
  final String id, name, kind;
  final DateTime? createdAt;
  final bool isInternalTransfer;
}

class TransactionInput {
  const TransactionInput({
    required this.accountId,
    required this.categoryId,
    required this.type,
    required this.date,
    required this.amount,
    required this.currency,
    required this.accountAmount,
    required this.accountCurrency,
    this.description,
  });
  final String accountId,
      categoryId,
      type,
      date,
      amount,
      currency,
      accountAmount,
      accountCurrency;
  final String? description;
  Map<String, dynamic> toJson() => {
    'account_id': accountId,
    'category_id': categoryId,
    'transaction_type': type,
    'transaction_date': date,
    'amount': amount,
    'currency': currency,
    'account_amount': accountAmount,
    'account_currency': accountCurrency,
    'raw_description': description?.trim().isEmpty == true
        ? null
        : description?.trim(),
  };
}

class PendingNotification {
  const PendingNotification({
    required this.id,
    required this.source,
    required this.kind,
    required this.amount,
    required this.currency,
    required this.merchant,
    required this.cardLast4,
    required this.occurredAt,
    required this.timeSource,
    this.equivalentAmount,
    this.equivalentCurrency,
    this.rateBank,
    this.matchedTransactionId,
    this.matchedDate,
    this.matchedDescription,
  });
  final String id,
      source,
      kind,
      amount,
      currency,
      merchant,
      occurredAt,
      timeSource;
  final String? cardLast4;
  final String? matchedTransactionId, matchedDate, matchedDescription;
  final String? equivalentAmount, equivalentCurrency, rateBank;

  bool acceptsCurrency(String code) =>
      code == (equivalentCurrency ?? currency) ||
      (rateBank != null && code == currency);

  String get amountLabel {
    final original = '${Money.formatStored(amount)} $currency';
    if (equivalentAmount == null || equivalentCurrency == null) return original;
    final prefix = rateBank == null ? '' : '≈ ';
    return '$original ($prefix${Money.formatStored(equivalentAmount!)} $equivalentCurrency)';
  }

  String? get rateLabel => switch (rateBank) {
    'ameria' => 'Оценка по курсу Ameriabank на Rate.am',
    'acba' => 'Оценка по курсу ACBA на Rate.am',
    _ => null,
  };

  factory PendingNotification.fromJson(Map<String, dynamic> row) =>
      PendingNotification(
        id: row['id'] as String,
        source: row['source'] as String,
        kind: row['kind'] as String,
        amount: row['amount'] as String,
        currency: row['currency'] as String,
        merchant: row['merchant'] as String,
        cardLast4: row['card_last4'] as String?,
        occurredAt: row['occurred_at'] as String,
        timeSource: row['time_source'] as String,
        equivalentAmount: row['equivalent_amount'] as String?,
        equivalentCurrency: row['equivalent_currency'] as String?,
        rateBank: row['rate_bank'] as String?,
        matchedTransactionId: row['matched_transaction_id'] as String?,
        matchedDate: row['matched_date'] as String?,
        matchedDescription: row['matched_description'] as String?,
      );
}

abstract interface class TransactionsRepository {
  Future<List<TransactionEntry>> loadTransactions();
  Future<TransactionEntry?> loadTransaction(String id);
  Future<List<PendingNotification>> loadPendingNotifications(String userId);
  Future<String> dismissNotification(String id);
  Future<void> restoreNotification(String id, String token);
  Future<List<TransactionCategory>> loadCategories();
  Future<void> createTransaction(TransactionInput input);
  Future<void> updateTransaction(String id, TransactionInput input);
  Future<void> deleteTransaction(String id);
  Future<int> categorizeGroup(
    List<TransactionEntry> entries,
    String categoryId,
  );
}

class SupabaseTransactionsRepository implements TransactionsRepository {
  SupabaseTransactionsRepository(this.client);
  final SupabaseClient client;

  @override
  Future<List<PendingNotification>> loadPendingNotifications(
    String userId,
  ) async {
    if (userId.isEmpty) return [];
    Future<PostgrestList> load({required bool onlyUnmatched}) {
      final query = client
          .from('notification_event_details')
          .select()
          .eq('user_id', userId)
          .isFilter('dismissed_at', null);
      final filtered = onlyUnmatched
          ? query.isFilter('matched_transaction_id', null)
          : query;
      return readPostgrestPages(
        filtered.order('created_at', ascending: false).order('id').range,
      );
    }

    PostgrestList rows;
    try {
      rows = await load(onlyUnmatched: true);
    } on PostgrestException catch (error) {
      // Pages can deploy before the corresponding database migration.
      if (error.code != '42703') rethrow;
      rows = await load(onlyUnmatched: false);
    }
    return rows.map(PendingNotification.fromJson).toList(growable: false);
  }

  @override
  Future<String> dismissNotification(String id) async {
    final token = await client.rpc<String?>(
      'dismiss_notification_with_undo',
      params: {'p_id': id},
    );
    if (token == null) throw StateError('Notification changed');
    return token;
  }

  @override
  Future<void> restoreNotification(String id, String token) async {
    final restored = await client.rpc<bool>(
      'restore_dismissed_notification',
      params: {'p_id': id, 'p_token': token},
    );
    if (!restored) throw StateError('Notification changed');
  }

  @override
  Future<TransactionEntry?> loadTransaction(String id) async {
    final row = await client
        .from('transaction_details')
        .select()
        .eq('id', id)
        .maybeSingle();
    return row == null ? null : TransactionEntry.fromJson(row);
  }

  @override
  Future<List<TransactionEntry>> loadTransactions() async {
    final query = client
        .from('transaction_details')
        .select()
        .order('transaction_date', ascending: false)
        .order('created_at', ascending: false)
        .order('id');
    final rows = await readPostgrestPages(query.range);
    return rows.map(TransactionEntry.fromJson).toList(growable: false);
  }

  @override
  Future<List<TransactionCategory>> loadCategories() async {
    final query = client
        .from('categories')
        .select('id,name,kind,is_internal_transfer,created_at')
        .inFilter('kind', ['income', 'expense'])
        .order('name')
        .order('id');
    final rows = await readPostgrestPages(query.range);
    return rows
        .map(
          (row) => TransactionCategory(
            id: row['id'] as String,
            name: row['name'] as String,
            kind: row['kind'] as String,
            createdAt: DateTime.parse(row['created_at'] as String),
            isInternalTransfer: row['is_internal_transfer'] as bool? ?? false,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<void> createTransaction(TransactionInput input) async {
    await client.from('transactions').insert(input.toJson());
  }

  @override
  Future<void> updateTransaction(String id, TransactionInput input) async {
    await client
        .from('transactions')
        .update(input.toJson())
        .eq('id', id)
        .select('id')
        .single();
  }

  @override
  Future<int> categorizeGroup(
    List<TransactionEntry> entries,
    String categoryId,
  ) async {
    if (entries.isEmpty || entries.length > 30) {
      throw ArgumentError('Invalid batch size');
    }
    // Keep each version paired with its own ID. Later manual edits must win.
    final conditions = entries
        .map((entry) {
          final version = DateTime.parse(
            entry.updatedAt!,
          ).toUtc().toIso8601String();
          return 'and(id.eq.${entry.id},updated_at.eq.$version)';
        })
        .join(',');
    final rows = await client
        .from('transactions')
        .update({'category_id': categoryId})
        .eq('user_id', client.auth.currentUser!.id)
        .eq('status', 'confirmed')
        .eq('categorization_source', 'fallback')
        .eq('category_id', entries.first.categoryId)
        .or(conditions)
        .select('id');
    return rows.length;
  }

  @override
  Future<void> deleteTransaction(String id) async {
    await client
        .from('transactions')
        .delete()
        .eq('id', id)
        .select('id')
        .single();
  }
}

final transactionsRepositoryProvider = Provider<TransactionsRepository>(
  (ref) => SupabaseTransactionsRepository(Supabase.instance.client),
  dependencies: const [],
);
final transactionsProvider =
    AsyncNotifierProvider.autoDispose<
      CachedLedgerQuery<List<TransactionEntry>>,
      List<TransactionEntry>
    >(
      () => CachedLedgerQuery(
        (ref) => ref.watch(transactionsRepositoryProvider).loadTransactions,
      ),
      dependencies: [transactionsRepositoryProvider],
      retry: (_, _) => null,
    );
final transactionCategoriesProvider =
    FutureProvider.autoDispose<List<TransactionCategory>>(
      (ref) => ref.watch(transactionsRepositoryProvider).loadCategories(),
      dependencies: [transactionsRepositoryProvider],
      retry: (_, _) => null,
    );

final pendingNotificationsProvider = FutureProvider.autoDispose
    .family<List<PendingNotification>, String>(
      (ref, userId) => ref
          .watch(transactionsRepositoryProvider)
          .loadPendingNotifications(userId),
      dependencies: [transactionsRepositoryProvider],
      retry: (_, _) => null,
    );
