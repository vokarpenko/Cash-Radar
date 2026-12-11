import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

bool get localLockSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);
final localLockEnabledProvider = Provider<bool>(
  (ref) => false,
  dependencies: const [],
);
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

Future<String?> showFourDigitPinDialog(BuildContext context, String title) =>
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PinEntryScreen(title: title),
    );

class _PinEntryScreen extends StatefulWidget {
  const _PinEntryScreen({required this.title});
  final String title;

  @override
  State<_PinEntryScreen> createState() => _PinEntryScreenState();
}

class _PinEntryScreenState extends State<_PinEntryScreen> {
  String _pin = '';

  @override
  Widget build(BuildContext context) => PinUnlockView(
    title: widget.title,
    digits: _pin.length,
    onDigit: (digit) {
      if (_pin.length >= 4) return;
      setState(() => _pin += digit);
      if (_pin.length == 4) Navigator.of(context).pop(_pin);
    },
    onDelete: () {
      if (_pin.isNotEmpty) {
        setState(() => _pin = _pin.substring(0, _pin.length - 1));
      }
    },
    onPassword: () => Navigator.of(context).pop(),
    exitIcon: Icons.close,
    exitTooltip: 'Отмена',
  );
}

Future<void> configureLocalLock(BuildContext context, String owner) async {
  try {
    final existing = await LocalLockStore.read(owner);
    if (!context.mounted) return;
    if (existing != null) {
      final old = await showFourDigitPinDialog(
        context,
        'Введите текущий PIN-код',
      );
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
    final pin = await showFourDigitPinDialog(context, 'Придумайте PIN-код');
    if (pin == null || !context.mounted) return;
    final confirm = await showFourDigitPinDialog(context, 'Повторите PIN-код');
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
    final pin = await showFourDigitPinDialog(
      context,
      'Введите текущий PIN-код',
    );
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
    this.offerSetup = true,
  });
  final String owner;
  final Widget child;
  final Future<void> Function() signOut;
  final bool offerSetup;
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
  bool _biometricAttempted = false;
  bool _checkingPin = false;
  int _lockGeneration = 0;
  DateTime? _backgroundSince;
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
      if (_locked && _biometric) _tryAutomaticBiometric();
      if (!_hasPin && widget.offerSetup) {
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
      _backgroundSince ??= DateTime.now();
      _lockGeneration++;
    } else if (state == AppLifecycleState.resumed) {
      final since = _backgroundSince;
      _backgroundSince = null;
      final elapsed = since == null ? null : DateTime.now().difference(since);
      if (_hasPin &&
          elapsed != null &&
          (elapsed.isNegative || elapsed >= const Duration(minutes: 5))) {
        if (!_locked) _biometricAttempted = false;
        _pin.clear();
        Navigator.of(
          context,
          rootNavigator: true,
        ).popUntil((route) => route is! PopupRoute);
        setState(() {
          _locked = true;
          _error = null;
        });
      }
      if (_locked && _biometric) _tryAutomaticBiometric();
    }
  }

  void _tryAutomaticBiometric() {
    if (_biometricAttempted || _authenticating) return;
    _biometricAttempted = true;
    _unlockBiometric();
  }

  Future<void> _unlockBiometric() async {
    if (_authenticating) return;
    _biometricAttempted = true;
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
    } on LocalAuthException catch (error) {
      if (mounted &&
          error.code != LocalAuthExceptionCode.userCanceled &&
          error.code != LocalAuthExceptionCode.userRequestedFallback) {
        setState(() => _error = 'Биометрия недоступна. Введите PIN-код.');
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
    return PinUnlockView(
      digits: _pin.text.length,
      error: _error,
      onDigit: _checkingPin
          ? null
          : (digit) {
              if (_pin.text.length >= 4) return;
              setState(() {
                _pin.text += digit;
                _error = null;
              });
              if (_pin.text.length == 4) _unlockPin();
            },
      onDelete: _checkingPin
          ? null
          : () {
              if (_pin.text.isEmpty) return;
              setState(() {
                _pin.text = _pin.text.substring(0, _pin.text.length - 1);
                _error = null;
              });
            },
      onBiometric: _biometric ? _unlockBiometric : null,
      onPassword: () async {
        final owner = widget.owner;
        try {
          await widget.signOut();
          await LocalLockStore.remove(owner);
        } catch (_) {
          if (mounted) {
            setState(() => _error = 'Не удалось выйти из аккаунта.');
          }
        }
      },
    );
  }
}

class PinUnlockView extends StatelessWidget {
  const PinUnlockView({
    super.key,
    required this.digits,
    required this.onDigit,
    required this.onDelete,
    required this.onPassword,
    this.onBiometric,
    this.error,
    this.title = 'Введите\nкороткий код',
    this.exitIcon = Icons.logout,
    this.exitTooltip = 'Войти в аккаунт заново',
  });

  final int digits;
  final ValueChanged<String>? onDigit;
  final VoidCallback? onDelete;
  final VoidCallback onPassword;
  final VoidCallback? onBiometric;
  final String? error;
  final String title;
  final IconData exitIcon;
  final String exitTooltip;

  @override
  Widget build(BuildContext context) {
    const foreground = Colors.white;
    const digitStyle = TextStyle(color: foreground, fontSize: 36);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final keypadBottomGap = (screenHeight * 0.045).clamp(16.0, 40.0);
    Widget keyButton(Widget child, VoidCallback? onTap, String label) =>
        Semantics(
          button: true,
          label: label,
          child: InkResponse(
            onTap: onTap,
            radius: 42,
            child: SizedBox(width: 80, height: 70, child: Center(child: child)),
          ),
        );
    return Scaffold(
      backgroundColor: const Color(0xff101010),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton(
                      tooltip: exitTooltip,
                      color: foreground,
                      onPressed: onPassword,
                      icon: Icon(exitIcon),
                    ),
                  ),
                  const Spacer(flex: 2),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: foreground,
                      fontSize: 29,
                      fontWeight: FontWeight.w700,
                      height: 1.18,
                    ),
                  ),
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      4,
                      (index) => Container(
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: index < digits ? foreground : Colors.white30,
                        ),
                      ),
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  Spacer(flex: screenHeight < 700 ? 1 : 2),
                  for (var row = 0; row < 3; row++)
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          for (var column = 1; column <= 3; column++)
                            keyButton(
                              Text('${row * 3 + column}', style: digitStyle),
                              onDigit == null
                                  ? null
                                  : () => onDigit!('${row * 3 + column}'),
                              '${row * 3 + column}',
                            ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        keyButton(
                          Icon(
                            Icons.fingerprint,
                            color: onBiometric != null
                                ? foreground
                                : Colors.transparent,
                            size: 32,
                          ),
                          onBiometric,
                          'Биометрия',
                        ),
                        keyButton(
                          const Text('0', style: digitStyle),
                          onDigit == null ? null : () => onDigit!('0'),
                          '0',
                        ),
                        keyButton(
                          const Icon(
                            Icons.backspace_outlined,
                            color: foreground,
                            size: 26,
                          ),
                          onDelete,
                          'Удалить цифру',
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: keypadBottomGap),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
