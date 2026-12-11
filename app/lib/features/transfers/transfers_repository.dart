import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Retains the ability to undo existing or automatically created links.
class TransfersRepository {
  TransfersRepository(this.client);
  final SupabaseClient client;

  Future<void> unlink(String id) async =>
      client.rpc('unlink_transfer', params: {'p_id': id});
}

final transfersRepositoryProvider = Provider<TransfersRepository>(
  (ref) => TransfersRepository(Supabase.instance.client),
  dependencies: const [],
);
