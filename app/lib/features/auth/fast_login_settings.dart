import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'fast_login.dart';
import 'local_lock.dart';

class FastLoginSettings extends StatefulWidget {
  const FastLoginSettings({super.key, required this.controller});
  final FastLoginController controller;

  @override
  State<FastLoginSettings> createState() => _FastLoginSettingsState();
}

class _FastLoginSettingsState extends State<FastLoginSettings> {
  bool _busy = false;
  FastLoginController get _controller => widget.controller;

  Future<String?> _password() async {
    var password = '';
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Подтвердите личность'),
        content: TextField(
          autofocus: true,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Пароль аккаунта'),
          onChanged: (value) => password = value,
          onSubmitted: (value) {
            if (value.isNotEmpty) Navigator.pop(dialog, value);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (password.isNotEmpty) Navigator.pop(dialog, password);
            },
            child: const Text('Подтвердить'),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirm(
    String title,
    String description,
    String button,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(description),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(button),
            ),
          ],
        ),
      ) ??
      false;

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } on FastLoginException catch (error) {
      _message(error.message);
    } on PlatformException catch (error) {
      _message(FastLoginException(error.code).message);
    } catch (_) {
      _message(const FastLoginException('unavailable').message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPin() => _run(() async {
    final enroll = _controller.record == null;
    if (enroll && !await _controller.supported()) {
      throw const FastLoginException('unsupported');
    }
    if (!mounted) return;
    final password = await _password();
    if (password == null || !mounted) return;
    final pin = await showFourDigitPinDialog(
      context,
      'Задайте PIN быстрого входа',
    );
    if (pin == null || !mounted) return;
    final repeat = await showFourDigitPinDialog(context, 'Повторите PIN');
    if (repeat == null || !mounted) return;
    if (pin != repeat) {
      _message('PIN-коды не совпадают.');
      return;
    }
    if (enroll) {
      final available = await _controller.biometricAvailable();
      if (!mounted) return;
      final biometric =
          available &&
          await _confirm(
            'Включить биометрию?',
            'Вы сможете входить по PIN или подтверждать вход биометрией.',
            'Включить',
          );
      if (!mounted) return;
      try {
        await _controller.enroll(pin, password, biometric: biometric);
      } on FastLoginException catch (error) {
        if (!biometric || !mounted || error.code != 'cancelled') rethrow;
        await _controller.enroll(pin, password, biometric: false);
      }
      final owner = _controller.record?.owner;
      if (owner != null) await LocalLockStore.remove(owner).catchError((_) {});
      _message('Быстрый вход подключён.');
    } else {
      await _controller.changePin(pin, password);
      _message('PIN изменён.');
    }
  });

  Future<void> _setBiometric(bool enable) => _run(() async {
    if (enable && !await _controller.biometricAvailable()) {
      throw const FastLoginException('biometric_unavailable');
    }
    if (!mounted) return;
    final password = await _password();
    if (password == null || !mounted) return;
    await _controller.setBiometrics(enable, password);
    _message(enable ? 'Биометрия включена.' : 'Биометрия отключена.');
  });

  Future<void> _revoke(String device) => _run(() async {
    if (!await _confirm(
          'Отключить быстрый вход?',
          'Чтобы снова подключить это устройство, понадобится пароль аккаунта.',
          'Отключить',
        ) ||
        !mounted) {
      return;
    }
    await _controller.revoke(device);
    _message('Быстрый вход отключён.');
  });

  Future<void> _devices() => _run(() async {
    final devices = await _controller.devices();
    if (!mounted) return;
    final selected = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Устройства быстрого входа'),
        children: [
          if (devices.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Подключённых устройств нет.'),
            ),
          for (final device in devices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, device['id'] as String),
              child: ListTile(
                leading: const Icon(Icons.phone_android),
                title: Text(
                  device['id'] == _controller.record?.device
                      ? 'Это устройство'
                      : 'Android • ${(device['id'] as String).substring(0, 8)}',
                ),
                subtitle: Text(
                  'Подключено ${MaterialLocalizations.of(dialog).formatCompactDate(DateTime.parse(device['createdAt'] as String).toLocal())}',
                ),
                trailing: const Icon(Icons.link_off),
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final confirmed = await _confirm(
      'Отозвать устройство?',
      'На этом устройстве потребуется обычный вход.',
      'Отозвать',
    );
    if (confirmed && mounted) await _controller.revoke(selected);
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final device = _controller.record;
      return Column(
        children: [
          if (fastLoginEnabled)
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: Text(
                device == null ? 'Подключить быстрый вход' : 'Изменить PIN',
              ),
              subtitle: const Text('Четырёхзначный PIN для этого устройства'),
              onTap: _busy ? null : _setPin,
            ),
          if (device != null && fastLoginEnabled)
            ListTile(
              leading: const Icon(Icons.fingerprint),
              title: Text(
                device.biometricKey == null
                    ? 'Подключить биометрию'
                    : 'Настроить биометрию заново',
              ),
              onTap: _busy ? null : () => _setBiometric(true),
            ),
          if (device?.biometricKey != null)
            ListTile(
              title: const Text('Отключить биометрию'),
              leading: const Icon(Icons.fingerprint),
              onTap: _busy ? null : () => _setBiometric(false),
            ),
          if (device != null)
            ListTile(
              leading: const Icon(Icons.link_off),
              title: const Text('Отключить быстрый вход на этом устройстве'),
              onTap: _busy ? null : () => _revoke(device.device),
            ),
          if (fastLoginEnabled)
            ListTile(
              leading: const Icon(Icons.phonelink_setup),
              title: const Text('Устройства быстрого входа'),
              onTap: _busy ? null : _devices,
            ),
          const Divider(height: 1),
        ],
      );
    },
  );
}
