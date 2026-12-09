import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Stores native session tokens in the platform's protected storage.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage(String projectUrl, {this._persistent = true})
    : _key = 'cash_radar_auth_${Uri.parse(projectUrl).host}';

  final String _key;
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  bool _persistent;
  Future<void> _writes = Future.value();

  Future<void> _write(Future<void> Function() operation) {
    final next = _writes.then((_) => operation());
    _writes = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> suspendPersistence() {
    _persistent = false;
    return removePersistedSession();
  }

  void resumePersistence() => _persistent = true;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() =>
      _persistent ? _storage.read(key: _key) : Future.value(null);

  @override
  Future<void> removePersistedSession() =>
      _write(() => _storage.delete(key: _key));

  @override
  Future<void> persistSession(String persistSessionString) => _write(() async {
    if (_persistent) {
      await _storage.write(key: _key, value: persistSessionString);
    }
  });
}
