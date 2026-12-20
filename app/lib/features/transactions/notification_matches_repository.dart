import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/postgrest_pages.dart';
import 'transactions_repository.dart';

class NotificationCategorySuggestion {
  NotificationCategorySuggestion.fromJson(Map<String, dynamic> row)
    : eventId = row['event_id'] as String,
      categoryId = row['category_id'] as String,
      categoryName = row['category_name'] as String,
      source = row['source'] as String;

  final String eventId, categoryId, categoryName, source;

  String get sourceLabel => switch (source) {
    'rule' || 'delivery' => 'правило',
    'ai' => 'Gemini',
    _ => 'сохранённое соответствие',
  };
}

class NotificationMatch {
  NotificationMatch.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      date = row['transaction_date'] as String,
      description = row['description'] as String?,
      accountName = row['account_name'] as String,
      amount = row['amount'] as String,
      currency = row['currency'] as String,
      accountAmount = row['account_amount'] as String,
      accountCurrency = row['account_currency'] as String,
      version = row['updated_at'] as String,
      exactAmount = row['exact_amount'] as bool;

  final String id,
      date,
      accountName,
      amount,
      currency,
      accountAmount,
      accountCurrency,
      version;
  final String? description;
  final bool exactAmount;
}

class NotificationMatchesRepository {
  NotificationMatchesRepository(this.client);

  final SupabaseClient client;

  Future<bool> autoAiEnabled(String owner) async {
    final profile = await client
        .from('profiles')
        .select('notification_auto_ai')
        .eq('id', owner)
        .single();
    return profile['notification_auto_ai'] as bool;
  }

  Future<void> setAutoAiEnabled(String owner, bool enabled) async {
    await client
        .from('profiles')
        .update({'notification_auto_ai': enabled})
        .eq('id', owner);
  }

  Future<Map<String, dynamic>> categorizeNotifications(String owner) async {
    final session = client.auth.currentSession;
    if (session == null || session.user.id != owner) {
      throw StateError('Session changed');
    }
    final response = await client.functions.invoke(
      'categorize-merchant',
      headers: {'Authorization': 'Bearer ${session.accessToken}'},
      body: {'notification_auto': true},
    );
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, NotificationCategorySuggestion>>
  categorySuggestions() async {
    final rows = await client.rpc<PostgrestList>(
      'notification_category_suggestions',
    );
    return {
      for (final row in rows)
        row['event_id'] as String: NotificationCategorySuggestion.fromJson(row),
    };
  }

  Future<List<PendingNotification>> loadMatched(String userId) async {
    if (userId.isEmpty) return [];
    final query = client
        .from('notification_event_details')
        .select(
          'id,source,kind,amount,currency,merchant,card_last4,occurred_at,time_source,matched_date,matched_description',
        )
        .eq('user_id', userId)
        .isFilter('dismissed_at', null)
        .not('matched_transaction_id', 'is', null)
        .order('created_at', ascending: false)
        .order('id');
    final rows = await readPostgrestPages(query.range);
    return rows.map(PendingNotification.fromJson).toList(growable: false);
  }

  Future<List<NotificationMatch>> candidates(String eventId) async {
    final rows = await client.rpc<PostgrestList>(
      'notification_match_candidates',
      params: {'p_event_id': eventId},
    );
    return rows.map(NotificationMatch.fromJson).toList(growable: false);
  }

  Future<String?> suggestedAccount(String eventId) async =>
      await client.rpc<String?>(
        'notification_suggested_account',
        params: {'p_event_id': eventId},
      );

  Future<void> createTransaction(
    String eventId,
    String accountId,
    String categoryId, {
    bool allowDuplicate = false,
    bool suggested = false,
  }) async {
    await client.rpc(
      suggested
          ? 'create_notification_transaction_suggested'
          : 'create_notification_transaction',
      params: {
        'p_event_id': eventId,
        'p_account_id': accountId,
        'p_category_id': categoryId,
        'p_allow_duplicate': allowDuplicate,
      },
    );
  }

  Future<String?> suggestedTargetAccount(String eventId) async =>
      await client.rpc<String?>(
        'notification_suggested_target_account',
        params: {'p_event_id': eventId},
      );

  Future<void> createTransfer(
    String eventId,
    String cardId,
    String depositId, {
    bool allowDuplicate = false,
  }) async {
    await client.rpc(
      'create_notification_transfer',
      params: {
        'p_event_id': eventId,
        'p_card_id': cardId,
        'p_deposit_id': depositId,
        'p_allow_duplicate': allowDuplicate,
      },
    );
  }

  Future<void> setMatch(String eventId, NotificationMatch? match) async {
    await client.rpc(
      'set_notification_match',
      params: {
        'p_event_id': eventId,
        'p_transaction_id': match?.id,
        'p_transaction_version': match?.version,
      },
    );
  }
}

final notificationMatchesRepositoryProvider =
    Provider<NotificationMatchesRepository>(
      (ref) => NotificationMatchesRepository(Supabase.instance.client),
      dependencies: const [],
    );

final notificationCategorySuggestionsProvider = FutureProvider.autoDispose
    .family<Map<String, NotificationCategorySuggestion>, String>(
      (ref, owner) async {
        if (owner.isEmpty) return {};
        return ref
            .watch(notificationMatchesRepositoryProvider)
            .categorySuggestions();
      },
      dependencies: [notificationMatchesRepositoryProvider],
      retry: (_, _) => null,
    );

final notificationAutoAiEnabledProvider = FutureProvider.autoDispose
    .family<bool, String>(
      (ref, owner) => owner.isEmpty
          ? false
          : ref
                .watch(notificationMatchesRepositoryProvider)
                .autoAiEnabled(owner),
      dependencies: [notificationMatchesRepositoryProvider],
      retry: (_, _) => null,
    );

final matchedNotificationsProvider = FutureProvider.autoDispose
    .family<List<PendingNotification>, String>(
      (ref, owner) =>
          ref.watch(notificationMatchesRepositoryProvider).loadMatched(owner),
      dependencies: [notificationMatchesRepositoryProvider],
      retry: (_, _) => null,
    );

final notificationMatchCandidatesProvider = FutureProvider.autoDispose
    .family<List<NotificationMatch>, (String, String)>(
      (ref, key) =>
          ref.watch(notificationMatchesRepositoryProvider).candidates(key.$2),
      dependencies: [notificationMatchesRepositoryProvider],
      retry: (_, _) => null,
    );

final notificationSuggestedAccountProvider = FutureProvider.autoDispose
    .family<String?, (String, String)>(
      (ref, key) => ref
          .watch(notificationMatchesRepositoryProvider)
          .suggestedAccount(key.$2),
      dependencies: [notificationMatchesRepositoryProvider],
      retry: (_, _) => null,
    );

final notificationSuggestedTargetAccountProvider = FutureProvider.autoDispose
    .family<String?, (String, String)>(
      (ref, key) => ref
          .read(notificationMatchesRepositoryProvider)
          .suggestedTargetAccount(key.$2),
      dependencies: [notificationMatchesRepositoryProvider],
      retry: (_, _) => null,
    );
