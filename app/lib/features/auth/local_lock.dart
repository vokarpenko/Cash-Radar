import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

bool get localLockSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);
final localLockChanged = ValueNotifier<int>(0);

class LocalLockStore {
  static const _storage = FlutterSecureStorage();
  static String _key(String owner) => 'local_lock_v1_$owner';
  static final _kdf = Pbkdf2.hmacSha256(iterations: 210000, bits: 256);

  static Future<Map<String, dynamic>?> read(String owner) async {
    final value = await _storage.read(key: _key(owner));
    return value == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(value) as Map);
  }

  static Future<void> write(String owner, Map<String, dynamic> data) =>
      _storage.write(key: _key(owner), value: jsonEncode(data));

  static Future<void> remove(String owner) => _storage.delete(key: _key(owner));

  static Future<String> _hash(String pin, List<int> salt) async {
    final key = await _kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(pin)),
      nonce: salt,
    );
    return base64Encode(await key.extractBytes());
  }

  static Future<void> setPin(
    String owner,
    String pin, {
    bool biometric = false,
  }) async {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    await write(owner, {
      'salt': base64Encode(salt),
      'hash': await _hash(pin, salt),
      'biometric': biometric,
      'failures': 0,
      'until': 0,
    });
  }

  static Future<bool> verify(String owner, String pin) async {
    final data = await read(owner);
    if (data == null) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if ((data['until'] as int? ?? 0) > now) return false;
    final actual = base64Decode(
      await _hash(pin, base64Decode(data['salt'] as String)),
    );
    final expected = base64Decode(data['hash'] as String);
    var diff = actual.length ^ expected.length;
    for (var i = 0; i < actual.length && i < expected.length; i++) {
      diff |= actual[i] ^ expected[i];
    }
    final valid = diff == 0;
    final failures = valid ? 0 : (data['failures'] as int? ?? 0) + 1;
    data['failures'] = failures;
    data['until'] = failures >= 5 ? now + 30000 : 0;
    await write(owner, data);
    return valid;
  }
}

Future<String?> _pinDialog(BuildContext context, String title) async {
  var pin = '';
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        autofocus: true,
        obscureText: true,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(4),
        ],
        decoration: const InputDecoration(labelText: '4 цифры'),
        onChanged: (v) => pin = v,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () {
            if (pin.length == 4) {
              Navigator.pop(ctx, pin);
            }
          },
          child: const Text('Продолжить'),
        ),
      ],
    ),
  );
}

Future<void> configureLocalLock(BuildContext context, String owner) async {
  try {
    final existing = await LocalLockStore.read(owner);
    if (!context.mounted) return;
    if (existing != null) {
      final old = await _pinDialog(context, 'Введите текущий PIN-код');
      if (old == null || !context.mounted) return;
      if (!await LocalLockStore.verify(owner, old)) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Неверный PIN-код или временная блокировка.'),
            ),
          );
        }
        return;
      }
    }
    if (!context.mounted) return;
    final pin = await _pinDialog(context, 'Придумайте PIN-код');
    if (pin == null || !context.mounted) return;
    final confirm = await _pinDialog(context, 'Повторите PIN-код');
    if (confirm == null || !context.mounted) return;
    if (pin != confirm) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('PIN-коды не совпадают.')));
      return;
    }
    var biometric = existing?['biometric'] == true;
    final auth = LocalAuthentication();
    if (!biometric) {
      try {
        if ((await auth.getAvailableBiometrics()).isNotEmpty &&
            context.mounted) {
          final enable = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Включить вход по биометрии?'),
              content: const Text(
                'Можно использовать отпечаток пальца или распознавание лица для разблокировки.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Не сейчас'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Включить'),
                ),
              ],
            ),
          );
          if (enable == true) {
            biometric = await auth.authenticate(
              localizedReason: 'Подтвердите включение биометрии',
              biometricOnly: true,
            );
          }
        }
      } catch (_) {
        biometric = false;
      }
    }
    await LocalLockStore.setPin(owner, pin, biometric: biometric);
    localLockChanged.value++;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PIN-код сохранён на устройстве.')),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить PIN-код.')),
      );
    }
  }
}

Future<void> configureBiometrics(BuildContext context, String owner) async {
  try {
    final data = await LocalLockStore.read(owner);
    if (!context.mounted) return;
    if (data == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сначала установите PIN-код.')),
      );
      return;
    }
    final pin = await _pinDialog(context, 'Введите текущий PIN-код');
    if (pin == null || !context.mounted) return;
    if (!await LocalLockStore.verify(owner, pin)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Неверный PIN-код или временная блокировка.'),
          ),
        );
      }
      return;
    }
    if (!context.mounted) return;
    final enable = data['biometric'] != true;
    if (enable) {
      final auth = LocalAuthentication();
      if ((await auth.getAvailableBiometrics()).isEmpty ||
          !await auth.authenticate(
            localizedReason: 'Подтвердите включение биометрии',
            biometricOnly: true,
          )) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Биометрия недоступна или не подтверждена.'),
            ),
          );
        }
        return;
      }
    }
    final current = await LocalLockStore.read(owner);
    if (current == null) return;
    current['biometric'] = enable;
    await LocalLockStore.write(owner, current);
    localLockChanged.value++;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enable ? 'Биометрия включена.' : 'Биометрия отключена.',
          ),
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось изменить настройку биометрии.'),
        ),
      );
    }
  }
}

class LocalLockGate extends StatefulWidget {
  const LocalLockGate({
    super.key,
    required this.owner,
    required this.child,
    required this.signOut,
  });
  final String owner;
  final Widget child;
  final Future<void> Function() signOut;
  @override
  State<LocalLockGate> createState() => _LocalLockGateState();
}

class _LocalLockGateState extends State<LocalLockGate>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _locked = false;
  bool _hasPin = false;
  bool _biometric = false;
  bool _authenticating = false;
  bool _checkingPin = false;
  int _lockGeneration = 0;
  String? _error;
  final _pin = TextEditingController();
  final _auth = LocalAuthentication();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    localLockChanged.addListener(_refreshSettings);
    _load();
  }

  Future<void> _refreshSettings() async {
    try {
      final data = await LocalLockStore.read(widget.owner);
      if (mounted) {
        setState(() {
          _hasPin = data != null;
          _biometric = data?['biometric'] == true;
        });
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final data = await LocalLockStore.read(widget.owner);
      if (!mounted) return;
      setState(() {
        _hasPin = data != null;
        _locked = data != null;
        _biometric = data?['biometric'] == true;
        _loading = false;
      });
      if (_locked && _biometric) _unlockBiometric();
      if (!_hasPin) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          final yes = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Защитить приложение PIN-кодом?'),
              content: const Text(
                'PIN-код понадобится для доступа к приложению на этом устройстве.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Позже'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Установить'),
                ),
              ],
            ),
          );
          if (yes == true && mounted) {
            await configureLocalLock(context, widget.owner);
            final data = await LocalLockStore.read(widget.owner);
            if (mounted) {
              setState(() {
                _hasPin = data != null;
                _biometric = data?['biometric'] == true;
              });
            }
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _locked = true;
          _error = 'Не удалось открыть защищённое хранилище.';
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _hasPin && !_authenticating) {
      _lockGeneration++;
      _pin.clear();
      Navigator.of(
        context,
        rootNavigator: true,
      ).popUntil((route) => route is! PopupRoute);
      setState(() {
        _locked = true;
        _error = null;
      });
    } else if (state == AppLifecycleState.resumed &&
        _locked &&
        _biometric &&
        !_authenticating) {
      _unlockBiometric();
    }
  }

  Future<void> _unlockBiometric() async {
    if (_authenticating) return;
    _authenticating = true;
    try {
      final ok = await _auth.authenticate(
        localizedReason: 'Разблокируйте CashRadar',
        biometricOnly: true,
      );
      if (mounted && ok) {
        setState(() {
          _locked = false;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Биометрия недоступна. Введите PIN-код.');
      }
    } finally {
      _authenticating = false;
    }
  }

  Future<void> _unlockPin() async {
    if (_checkingPin) return;
    _checkingPin = true;
    final generation = _lockGeneration;
    final pin = _pin.text;
    try {
      final valid = await LocalLockStore.verify(widget.owner, pin);
      if (!mounted || generation != _lockGeneration) return;
      _pin.clear();
      if (mounted) {
        setState(() {
          _locked = !valid;
          _error = valid
              ? null
              : 'Неверный PIN-код или временная блокировка. Попробуйте позже.';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Не удалось проверить PIN-код.');
    } finally {
      _checkingPin = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    localLockChanged.removeListener(_refreshSettings);
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_locked) return widget.child;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Разблокировка CashRadar',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _pin,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    decoration: const InputDecoration(labelText: 'PIN-код'),
                    onSubmitted: (_) => _unlockPin(),
                  ),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _unlockPin,
                    child: const Text('Открыть'),
                  ),
                  if (_biometric)
                    TextButton.icon(
                      onPressed: _unlockBiometric,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('Биометрия'),
                    ),
                  TextButton(
                    onPressed: () async {
                      final owner = widget.owner;
                      try {
                        await widget.signOut();
                        await LocalLockStore.remove(owner);
                      } catch (_) {
                        if (mounted) {
                          setState(
                            () => _error = 'Не удалось выйти из аккаунта.',
                          );
                        }
                      }
                    },
                    child: const Text('Забыли PIN? Войти заново'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
