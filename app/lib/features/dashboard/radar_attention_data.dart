import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/postgrest_pages.dart';
import '../analytics/period_report.dart';
import '../transactions/transactions_repository.dart';

typedef ReadyStatement = ({String id, String filename, DateTime created});

class RadarAttentionData {
  const RadarAttentionData({
    required this.notifications,
    required this.categories,
    required this.statements,
  });

  // A failed source must not turn into an "all clear" or hide other tasks.
  final int? notifications, categories;
  final List<ReadyStatement>? statements;

  bool get incomplete =>
      notifications == null || categories == null || statements == null;
  int get count =>
      (notifications ?? 0) + (categories ?? 0) + (statements?.length ?? 0);
}

Future<T?> _read<T>(Future<T> Function() request) async {
  try {
    return await request();
  } on Exception {
    return null;
  }
}

Future<RadarAttentionData> _loadAttention(String owner, DateTime today) async {
  final client = Supabase.instance.client;
  final (notifications, categories, statements) = await (
    _read<int>(
      () => client
          .from('notification_event_details')
          .count()
          .eq('user_id', owner)
          .isFilter('dismissed_at', null)
          .isFilter('matched_transaction_id', null),
    ),
    _read<int>(
      () => client
          .from('transaction_details')
          .count()
          .eq('status', 'confirmed')
          .eq('categorization_source', 'fallback')
          .inFilter('category_name', fallbackCategoryNames)
          .eq('is_internal_transfer', false)
          .isFilter('transfer_group_id', null)
          .gte(
            'transaction_date',
            dateKey(DateTime.utc(today.year, today.month)),
          )
          .lte('transaction_date', dateKey(today)),
    ),
    _read(() async {
      final query = client
          .from('import_batches')
          .select('id,original_filename,created_at')
          .eq('status', 'ready')
          .order('created_at', ascending: false)
          .order('id');
      final rows = await readPostgrestPages(query.range);
      return [
        for (final row in rows)
          (
            id: row['id'] as String,
            filename: row['original_filename'] as String,
            created: DateTime.parse(row['created_at'] as String).toLocal(),
          ),
      ];
    }),
  ).wait;
  return RadarAttentionData(
    notifications: notifications,
    categories: categories,
    statements: statements,
  );
}

final radarAttentionLoaderProvider = Provider(
  (ref) => _loadAttention,
  dependencies: const [],
);
final radarAttentionProvider = FutureProvider.autoDispose
    .family<RadarAttentionData, (String, DateTime)>(
      (ref, key) => ref.watch(radarAttentionLoaderProvider)(key.$1, key.$2),
      dependencies: [radarAttentionLoaderProvider],
      retry: (_, _) => null,
    );
