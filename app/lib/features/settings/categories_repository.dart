import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract class CategoriesRepository {
  Future<void> create(String name, String kind);
  Future<void> rename(String id, String name);
}

class SupabaseCategoriesRepository implements CategoriesRepository {
  SupabaseCategoriesRepository(this.client);
  final SupabaseClient client;

  @override
  Future<void> create(String name, String kind) async {
    await client.from('categories').insert({'name': name, 'kind': kind});
  }

  @override
  Future<void> rename(String id, String name) async {
    await client.from('categories').update({'name': name}).eq('id', id);
  }
}

final categoriesRepositoryProvider = Provider<CategoriesRepository>(
  (ref) => SupabaseCategoriesRepository(Supabase.instance.client),
  dependencies: const [],
);
