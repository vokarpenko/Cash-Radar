import 'package:supabase_flutter/supabase_flutter.dart';

/// Pass a query with a stable ordering, including a unique tie-breaker.
Future<PostgrestList> readPostgrestPages(
  Future<PostgrestList> Function(int from, int to) readPage,
) async {
  const pageSize = 500;
  final result = <PostgrestMap>[];
  for (var from = 0; ; from += pageSize) {
    final page = await readPage(from, from + pageSize - 1);
    result.addAll(page);
    if (page.length < pageSize) return result;
  }
}
