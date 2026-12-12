import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/postgrest_pages.dart';

enum AiList { matches, suggestions, skipped }

class AiMerchant {
  const AiMerchant({
    required this.id,
    required this.name,
    required this.kind,
    this.categoryId,
    this.enabled = true,
    this.confidence,
  });

  final String id, name, kind;
  final String? categoryId;
  final bool enabled;
  final double? confidence;

  factory AiMerchant.fromJson(Map<String, dynamic> row) => AiMerchant(
    id: row['id'] as String,
    name: row['merchant_name'] as String,
    kind: row['kind'] as String,
    categoryId: row['category_id'] as String?,
    enabled: row['enabled'] as bool? ?? true,
    confidence: (row['confidence'] as num?)?.toDouble(),
  );
}

abstract interface class AiRulesRepository {
  Future<List<AiMerchant>> load(AiList list);
  Future<void> setEnabled(String id, bool enabled);
  Future<void> changeCategory(String id, String categoryId);
  Future<void> deleteMatch(String id);
  Future<void> allowRetry(String id);
  Future<void> review(String id, {required bool accept});
}

class SupabaseAiRulesRepository implements AiRulesRepository {
  SupabaseAiRulesRepository(this.client);
  final SupabaseClient client;

  @override
  Future<List<AiMerchant>> load(AiList list) async {
    const fields = 'id,kind,merchant_name';
    final query = switch (list) {
      AiList.matches =>
        client.from('ai_merchant_rules').select('$fields,category_id,enabled'),
      AiList.suggestions =>
        client
            .from('ai_suggestions')
            .select('$fields,category_id,confidence')
            .eq('status', 'pending'),
      AiList.skipped => client.from('ai_unrecognized_merchants').select(fields),
    };
    final rows = await readPostgrestPages(
      query.order('merchant_name').order('id').range,
    );
    return rows.map(AiMerchant.fromJson).toList(growable: false);
  }

  @override
  Future<void> setEnabled(String id, bool enabled) async {
    await client
        .from('ai_merchant_rules')
        .update({'enabled': enabled})
        .eq('id', id)
        .select('id')
        .single();
  }

  @override
  Future<void> changeCategory(String id, String categoryId) async {
    await client
        .from('ai_merchant_rules')
        .update({'category_id': categoryId})
        .eq('id', id)
        .select('id')
        .single();
  }

  @override
  Future<void> deleteMatch(String id) async {
    await client
        .from('ai_merchant_rules')
        .delete()
        .eq('id', id)
        .select('id')
        .single();
  }

  @override
  Future<void> allowRetry(String id) async {
    await client
        .from('ai_unrecognized_merchants')
        .delete()
        .eq('id', id)
        .select('id')
        .single();
  }

  @override
  Future<void> review(String id, {required bool accept}) async {
    await client.rpc(
      'ai_review_suggestion',
      params: {'p_id': id, 'p_accept': accept},
    );
  }
}

final aiRulesRepositoryProvider = Provider<AiRulesRepository>(
  (ref) => SupabaseAiRulesRepository(Supabase.instance.client),
  dependencies: const [],
);

final aiMerchantsProvider = FutureProvider.autoDispose
    .family<List<AiMerchant>, AiList>(
      (ref, list) => ref.watch(aiRulesRepositoryProvider).load(list),
      dependencies: [aiRulesRepositoryProvider],
      retry: (_, _) => null,
    );
