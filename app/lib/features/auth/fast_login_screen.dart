import 'package:flutter/material.dart';

import 'fast_login.dart';
import 'local_lock.dart';

class FastLoginScreen extends StatefulWidget {
  const FastLoginScreen({super.key, required this.controller});
  final FastLoginController controller;

  @override
  State<FastLoginScreen> createState() => _FastLoginScreenState();
}

class _FastLoginScreenState extends State<FastLoginScreen>
    with WidgetsBindingObserver {
  String _pin = '';
  String? _error;
  bool _busy = false;
  bool _biometricAttempted = false;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometrics());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometrics());
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }
    if (state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused) {
      return;
    }
    _attempt++;
    setState(() {
      _pin = '';
      _error = null;
      _busy = false;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _canStartBiometrics {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        widget.controller.locked &&
        widget.controller.record?.biometricKey != null &&
        !_busy &&
        _pin.isEmpty;
  }

  Future<void> _tryBiometrics() async {
    if (_biometricAttempted || !_canStartBiometrics) return;
    _biometricAttempted = true;
    final attempt = _attempt;
    final available = await widget.controller.biometricAvailable().catchError(
      (Object _) => false,
    );
    if (available && _attempt == attempt && _canStartBiometrics) {
      await _submit();
    }
  }

  Future<void> _submit({String? pin}) async {
    _biometricAttempted = true;
    final attempt = ++_attempt;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.unlock(pin: pin);
    } catch (error) {
      if (mounted && _attempt == attempt) {
        setState(
          () => _error = error is FastLoginException
              ? error.message
              : const FastLoginException('unavailable').message,
        );
      }
    } finally {
      if (mounted && _attempt == attempt) {
        setState(() {
          _pin = '';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PinUnlockView(
    digits: _pin.length,
    error: _error,
    onDigit: _busy
        ? null
        : (digit) {
            if (_pin.length >= 4) return;
            setState(() {
              _pin += digit;
              _error = null;
            });
            if (_pin.length == 4) _submit(pin: _pin);
          },
    onDelete: _busy
        ? null
        : () {
            if (_pin.isNotEmpty) {
              setState(() => _pin = _pin.substring(0, _pin.length - 1));
            }
          },
    onBiometric: widget.controller.record?.biometricKey != null && !_busy
        ? () => _submit()
        : null,
    onPassword: widget.controller.usePassword,
  );
}
