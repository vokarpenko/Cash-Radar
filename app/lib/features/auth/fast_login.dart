import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/app_config.dart';
import 'secure_session_storage.dart';

const _fastLoginChannel = MethodChannel('cashradar/fast-login');
const fastLoginEnabled = bool.fromEnvironment('CASHRADAR_FAST_LOGIN');
bool get fastLoginAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final fastLoginProvider = Provider<FastLoginController?>(
  (ref) => null,
  dependencies: const [],
);

class FastLoginException implements Exception {
  const FastLoginException(this.code);
  final String code;

  String get message => switch (code) {
    'invalid_pin' => 'Неверный PIN-код.',
    'pin_locked' =>
      'Вход по PIN заблокирован. Войдите с паролем и задайте новый PIN.',
    'invalid_password' => 'Неверный пароль аккаунта.',
    'expired' => 'Запрос истёк. Повторите попытку.',
    'try_later' => 'Слишком много запросов. Повторите попытку чуть позже.',
    'network' =>
      'Не удалось подключиться к серверу. Проверьте интернет и попробуйте снова.',
    'cancelled' => 'Подтверждение отменено. Вы можете ввести PIN.',
    'biometric_unavailable' => 'Биометрия недоступна. Введите PIN.',
    'biometric_changed' =>
      'Ключ биометрии недействителен. Введите PIN и настройте биометрию заново.',
    'hardware_required' || 'unsupported' =>
      'Для быстрого входа требуется Android 11 или новее и аппаратное хранилище ключей.',
    'mfa_required' =>
      'В аккаунте включена двухфакторная защита. Используйте обычный вход.',
    'ordinary_login_required' =>
      'Войдите в аккаунт с паролем и повторите попытку.',
    _ =>
      'Быстрый вход недоступен. Повторите попытку или войдите в аккаунт с паролем.',
  };
}

class FastLoginRecord {
  const FastLoginRecord(this.device, this.owner, this.biometricKey);
  final String device;
  final String owner;
  final String? biometricKey;

  static Future<FastLoginRecord?> read(String url) async {
    final text = await _fastLoginChannel.invokeMethod<String>('readRecord', {
      'project': Uri.parse(url).origin,
    });
    if (text == null) return null;
    final data = jsonDecode(text) as Map<String, dynamic>;
    return FastLoginRecord(
      data['device'] as String,
      data['owner'] as String,
      data['biometricKey'] as String?,
    );
  }

  Future<void> write(String url) =>
      _fastLoginChannel.invokeMethod<void>('writeRecord', {
        'project': Uri.parse(url).origin,
        'record': jsonEncode({
          'device': device,
          'owner': owner,
          'biometricKey': biometricKey,
        }),
      });

  static Future<void> remove(String url) => _fastLoginChannel
      .invokeMethod<void>('removeRecord', {'project': Uri.parse(url).origin});
}

class FastLoginApi {
  FastLoginApi(this.config, {http.Client? client})
    : _client = client ?? http.Client();
  final AppConfig config;
  final http.Client _client;

  Future<Map<String, dynamic>> call(
    Map<String, Object?> data, {
    String? token,
  }) async {
    final base = config.url.replaceFirst(RegExp(r'/+$'), '');
    try {
      final request =
          http.Request('POST', Uri.parse('$base/functions/v1/fast-login'))
            ..followRedirects = false
            ..headers.addAll({
              'apikey': config.publishableKey,
              'content-type': 'application/json',
              if (token != null) 'authorization': 'Bearer $token',
            })
            ..body = jsonEncode(data);
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 22));
      Map<String, dynamic> result;
      try {
        result = jsonDecode(response.body) as Map<String, dynamic>;
      } catch (_) {
        throw const FastLoginException('unavailable');
      }
      final code = result['code'];
      if (code is String) throw FastLoginException(code);
      if (response.statusCode != 200) {
        throw const FastLoginException('unavailable');
      }
      return result;
    } on TimeoutException {
      throw const FastLoginException('network');
    } on http.ClientException {
      throw const FastLoginException('network');
    }
  }

  void close() => _client.close();
}

class FastLoginKeys {
  Future<bool> supported() async =>
      await _fastLoginChannel.invokeMethod<bool>('supported') ?? false;

  Future<bool> biometricAvailable() async =>
      await _fastLoginChannel.invokeMethod<bool>('biometricAvailable') ?? false;

  Future<String> create(String id, String kind) async =>
      (await _fastLoginChannel.invokeMethod<String>('create', {
        'id': id,
        'kind': kind,
      }))!;

  Future<String> sign(String id, String kind, Uint8List message) async {
    try {
      return (await _fastLoginChannel.invokeMethod<String>('sign', {
        'id': id,
        'kind': kind,
        'message': message,
      }))!;
    } on PlatformException catch (error) {
      if (error.code == 'key_invalidated' && kind == 'biometric') {
        throw const FastLoginException('biometric_changed');
      }
      throw FastLoginException(error.code);
    }
  }

  Future<void> delete(String id, String kind) =>
      _fastLoginChannel.invokeMethod<void>('delete', {'id': id, 'kind': kind});

  Future<void> cancel() => _fastLoginChannel.invokeMethod<void>('cancel');
}

class FastLoginController extends ChangeNotifier with WidgetsBindingObserver {
  FastLoginController({
    required AppConfig config,
    required this._auth,
    required this._storage,
    required this._record,
    FastLoginApi? api,
    FastLoginKeys? keys,
    bool enabled = fastLoginEnabled,
    DateTime Function()? now,
  }) : _url = config.url,
       _now = now ?? DateTime.now,
       _api = api ?? FastLoginApi(config),
       _enabled = enabled,
       _ordinary = !enabled,
       _keys = keys ?? FastLoginKeys() {
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground =
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    _subscription = _auth.onAuthStateChange.listen(
      _onAuthState,
      onError: (Object _) {},
    );
    if (_foreground && _record == null) _auth.startAutoRefresh();
  }

  final String _url;
  final DateTime Function() _now;
  static const _backgroundGrace = Duration(minutes: 5);
  DateTime? _backgroundSince;
  Timer? _backgroundTimer;
  final GoTrueClient _auth;
  final FastLoginApi _api;
  final FastLoginKeys _keys;
  final SecureSessionStorage _storage;
  late final StreamSubscription<AuthState> _subscription;
  FastLoginRecord? _record;
  Future<void>? _forgetting;
  FastLoginRecord? get record => _record;
  final bool _enabled;
  bool _unlocked = false;
  bool _ordinary;
  bool _foreground = false;
  int _generation = 0;

  bool get locked => _record != null && !_ordinary && !_unlocked;

  void usePassword() {
    _generation++;
    unawaited(_keys.cancel().catchError((_) {}));
    _ordinary = true;
    notifyListeners();
  }

  void showFastLogin() {
    if (!_enabled || _record == null) return;
    _ordinary = false;
    notifyListeners();
  }

  void _onAuthState(AuthState state) {
    final session = state.session;
    if (_record == null) {
      if (session != null &&
          _foreground &&
          state.event != AuthChangeEvent.tokenRefreshed) {
        _auth.startAutoRefresh();
      }
      return;
    }
    if (session == null) {
      if (_unlocked) {
        _unlocked = false;
        _auth.stopAutoRefresh();
        notifyListeners();
      }
      return;
    }
    if (state.event == AuthChangeEvent.passwordRecovery && _foreground) {
      _ordinary = true;
      _unlocked = true;
    }
    if ((!_foreground && !_unlocked) || (!_unlocked && !_ordinary)) {
      _clearSession();
      return;
    }
    if (session.user.id != _record?.owner) {
      // An account switch cannot carry the previous account's device credential.
      unawaited(forgetDevice().catchError((_) {}));
    }
    if (_foreground && state.event != AuthChangeEvent.tokenRefreshed) {
      _auth.startAutoRefresh();
    }
  }

  void _clearSession() {
    _auth.stopAutoRefresh();
    if (_auth.currentSession != null) {
      // GoTrue removes the in-memory session synchronously before its
      // best-effort server logout and discards any in-flight refresh result.
      unawaited(_auth.signOut().catchError((_) {}));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (!_foreground) {
        if (state == AppLifecycleState.detached) _lockAfterBackground();
        return;
      }
      _foreground = false;
      _generation++;
      if (_record != null) {
        unawaited(_keys.cancel().catchError((_) {}));
        _auth.stopAutoRefresh();
        if (_unlocked && state != AppLifecycleState.detached) {
          _backgroundSince = _now();
          _backgroundTimer?.cancel();
          _backgroundTimer = Timer(_backgroundGrace, _lockAfterBackground);
        } else {
          _lockAfterBackground();
        }
      } else {
        _auth.stopAutoRefresh();
      }
    } else if (state == AppLifecycleState.resumed) {
      final since = _backgroundSince;
      if (since != null) {
        final elapsed = _now().difference(since);
        if (elapsed.isNegative || elapsed >= _backgroundGrace) {
          _lockAfterBackground();
        }
      }
      _backgroundTimer?.cancel();
      _backgroundSince = null;
      _foreground = true;
      if (_record == null || _unlocked || _ordinary) _auth.startAutoRefresh();
    }
  }

  void _lockAfterBackground() {
    _backgroundTimer?.cancel();
    _backgroundSince = null;
    if (_record == null) return;
    _unlocked = false;
    _ordinary = !_enabled;
    _clearSession();
    notifyListeners();
  }

  Future<void> unlock({String? pin}) async {
    final record = _record;
    if (record == null || !locked || !_foreground) return;
    final generation = _generation;
    final result = await _prove(
      pin == null ? 'biometric' : 'pin',
      record.device,
      pin: pin,
      biometricId: record.biometricKey,
      check: () => _checkGeneration(generation),
    );
    final data = result['session'] as Map<String, dynamic>;
    final session = Session.fromJson(data);
    if (session == null ||
        session.isExpired ||
        session.refreshToken == null ||
        session.user.id != record.owner) {
      throw const FastLoginException('unavailable');
    }
    _checkGeneration(generation);
    _unlocked = true;
    try {
      // With an unexpired response, recoverSession installs these freshly
      // issued tokens without a network refresh or an asynchronous gap.
      await _auth.recoverSession(jsonEncode(data));
      if (_foreground && _generation == generation) _auth.startAutoRefresh();
    } catch (_) {
      _unlocked = false;
      _clearSession();
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  void _checkGeneration(int previous) {
    if (!_foreground || previous != _generation) {
      throw const FastLoginException('interrupted');
    }
  }

  Future<bool> supported() => _keys.supported();
  Future<bool> biometricAvailable() => _keys.biometricAvailable();

  Future<List<Map<String, dynamic>>> devices() async {
    final data = await _api.call({'action': 'list'}, token: _token());
    return (data['devices'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> enroll(
    String pin,
    String password, {
    required bool biometric,
  }) async {
    if (_record != null || _forgetting != null) {
      throw const FastLoginException('unavailable');
    }
    final user = _auth.currentUser;
    if (user == null) throw const FastLoginException('ordinary_login_required');
    final generation = _generation;
    final device = _uuid();
    final bio = biometric ? _uuid() : null;
    final registration = FastLoginRecord(device, user.id, bio);
    var saved = false;
    try {
      final publicKey = await _keys.create(device, 'pin');
      final bioKey = bio == null ? null : await _keys.create(bio, 'biometric');
      await _prove(
        'enroll',
        device,
        pin: pin,
        pinKey: publicKey,
        password: password,
        biometricId: bio,
        biometricKey: bioKey,
        check: () => _checkGeneration(generation),
        beforeSubmit: () async {
          await _storage.suspendPersistence();
          await registration.write(_url);
          _record = registration;
          _unlocked = _foreground && generation == _generation;
          saved = true;
          if (!_unlocked) _clearSession();
          notifyListeners();
        },
      );
    } catch (error) {
      // A lost response can mean the server committed. Keep the marker and
      // keys in that case so startup remains closed and the device is usable.
      if (saved &&
          error is FastLoginException &&
          (error.code == 'network' || error.code == 'unavailable')) {
        rethrow;
      }
      if (saved) await forgetDevice();
      if (!saved) {
        await _deleteKey(device, 'pin');
        if (bio != null) await _deleteKey(bio, 'biometric');
        if (_record == null) _storage.resumePersistence();
      }
      rethrow;
    }
  }

  Future<void> changePin(String pin, String password) async {
    final record = _record!;
    final generation = _generation;
    await _prove(
      'change-pin',
      record.device,
      pin: pin,
      password: password,
      check: () => _checkGeneration(generation),
    );
  }

  Future<void> setBiometrics(bool enable, String password) async {
    final record = _record!;
    final generation = _generation;
    final bio = enable ? _uuid() : null;
    try {
      final key = bio == null ? null : await _keys.create(bio, 'biometric');
      await _prove(
        enable ? 'enable-biometric' : 'disable-biometric',
        record.device,
        password: password,
        biometricId: bio,
        biometricKey: key,
        check: () => _checkGeneration(generation),
      );
      if (!identical(_record, record) || _forgetting != null) {
        throw const FastLoginException('interrupted');
      }
      final updated = FastLoginRecord(record.device, record.owner, bio);
      await updated.write(_url);
      if (!identical(_record, record) || _forgetting != null) {
        throw const FastLoginException('interrupted');
      }
      _record = updated;
    } catch (_) {
      if (bio != null) await _deleteKey(bio, 'biometric');
      rethrow;
    }
    final previous = record.biometricKey;
    if (previous != null) await _deleteKey(previous, 'biometric');
    notifyListeners();
  }

  Future<void> revoke(String device) async {
    await _api.call({'action': 'revoke', 'device': device}, token: _token());
    if (_record?.device == device) {
      await forgetDevice(restoreOrdinary: false);
      _clearSession();
      resumeOrdinaryPersistence();
    }
  }

  void resumeOrdinaryPersistence() {
    if (_record == null) _storage.resumePersistence();
  }

  Future<void> forgetDevice({bool restoreOrdinary = true}) {
    final pending = _forgetting;
    if (pending != null) return pending;
    final record = _record;
    if (record == null) return Future.value();
    return _forgetting = _removeRecord(
      record,
      restoreOrdinary,
    ).whenComplete(() => _forgetting = null);
  }

  Future<void> _removeRecord(
    FastLoginRecord record,
    bool restoreOrdinary,
  ) async {
    await FastLoginRecord.remove(_url);
    _record = null;
    _unlocked = false;
    _ordinary = !_enabled;
    _generation++;
    if (restoreOrdinary) {
      _storage.resumePersistence();
      final session = _auth.currentSession;
      if (session != null) {
        await _storage.persistSession(jsonEncode(session.toJson()));
      }
    }
    notifyListeners();
    await _deleteKey(record.device, 'pin');
    final bio = record.biometricKey;
    if (bio != null) await _deleteKey(bio, 'biometric');
  }

  Future<void> _deleteKey(String id, String kind) =>
      _keys.delete(id, kind).catchError((_) {});

  String _token() =>
      _auth.currentSession?.accessToken ??
      (throw const FastLoginException('ordinary_login_required'));

  Future<Map<String, dynamic>> _prove(
    String operation,
    String device, {
    String? pin,
    String? pinKey,
    String? biometricId,
    String? biometricKey,
    String? password,
    required VoidCallback check,
    Future<void> Function()? beforeSubmit,
  }) async {
    final token = password == null ? null : _token();
    final request = {'device': device, 'operation': operation};
    check();
    final challenge = await _api.call({
      'action': 'challenge',
      ...request,
    }, token: token);
    check();
    final id = challenge['challenge'] as String;
    final message = Uint8List.fromList(
      utf8.encode(
        jsonEncode([
          'CashRadar fast login v1',
          challenge['audience'] as String,
          operation,
          device,
          id,
          challenge['nonce'] as String,
          ?pin,
          if (operation == 'enroll') ...[pinKey!, biometricKey ?? ''],
          if (operation == 'enable-biometric') biometricKey!,
        ]),
      ),
    );
    final isBiometric = operation == 'biometric';
    if (isBiometric && biometricId == null) {
      throw const FastLoginException('biometric_unavailable');
    }
    final signature = await _keys.sign(
      isBiometric ? biometricId! : device,
      isBiometric ? 'biometric' : 'pin',
      message,
    );
    final biometricSignature = biometricKey == null
        ? null
        : await _keys.sign(biometricId!, 'biometric', message);
    check();
    if (beforeSubmit != null) await beforeSubmit();
    check();
    return _api.call({
      'action': 'verify',
      ...request,
      'challenge': id,
      'signature': signature,
      'pin': ?pin,
      'pinKey': ?pinKey,
      'biometricKey': ?biometricKey,
      'biometricSignature': ?biometricSignature,
      'password': ?password,
    }, token: token);
  }

  @override
  void dispose() {
    _backgroundTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription.cancel());
    _api.close();
    super.dispose();
  }
}

String _uuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final value = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
      '${value.substring(12, 16)}-${value.substring(16, 20)}-${value.substring(20)}';
}
