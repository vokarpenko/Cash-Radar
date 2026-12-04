import '../../shared/loading_skeleton.dart';
import '../../shared/adaptive_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../app/auth_navigation.dart';
import '../../app/ledger_updates.dart';
import 'accounts_repository.dart';
import 'bank_icon.dart';
import 'money.dart';
import 'money_input_formatter.dart';

class AccountForm extends ConsumerStatefulWidget {
  const AccountForm({super.key, this.account});
  final AccountSummary? account;
  @override
  ConsumerState<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _balance;
  late final TextEditingController _statementLast4;
  late final String? _userId;
  late final AuthNavigation _navigation;
  late String _type;
  late String _currency;
  String? _bankId;
  bool _saving = false;
  bool _closingForSessionChange = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final a = widget.account;
    _name = TextEditingController(text: a?.name ?? '');
    _statementLast4 = TextEditingController(text: a?.statementLast4 ?? '');
    _balance = TextEditingController(
      text: a == null ? '0' : Money.displayStored(a.initialBalance),
    );
    _type = a?.type ?? 'bank';
    _currency = a?.currency ?? 'AMD';
    _bankId = a?.bankId;
    _navigation = ref.read(authNavigationProvider);
    _userId = _navigation.userId;
    _navigation.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (_closingForSessionChange ||
        (_navigation.hasSession && _navigation.userId == _userId)) {
      return;
    }
    _closingForSessionChange = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).removeRoute(route);
    });
  }

  @override
  void dispose() {
    _navigation.removeListener(_onSessionChanged);
    _name.dispose();
    _balance.dispose();
    _statementLast4.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final nav = ref.read(authNavigationProvider);
    if (!nav.hasSession || _userId == null || nav.userId != _userId) {
      setState(() => _error = 'Сессия изменилась. Откройте форму заново.');
      return;
    }
    final amount = Money.tryParse(_balance.text)!;
    final input = AccountInput(
      name: _name.text,
      type: _type,
      currency: _currency,
      initialBalance: amount.value,
      bankId: _bankId,
      statementLast4: _statementLast4.text,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = ref.read(accountsRepositoryProvider);
      if (widget.account == null) {
        await repo.createAccount(input);
      } else {
        await repo.updateAccount(widget.account!.id, input);
      }
      if (!mounted || nav.userId != _userId) return;
      invalidateLedger(ref);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Не удалось сохранить счёт. Проверьте подключение и повторите попытку.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final banks = isBankAccountType(_type) ? ref.watch(banksProvider) : null;
    return AdaptiveFormDialog(
      title: Text(widget.account == null ? 'Новый счёт' : 'Редактировать счёт'),
      width: 440,
      body: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _name,
              enabled: !_saving,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Название'),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Введите название' : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              borderRadius: BorderRadius.circular(16),
              dropdownColor: Theme.of(context).colorScheme.surface,
              menuMaxHeight: 320,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Тип'),
              items: const [
                DropdownMenuItem(value: 'bank', child: Text('Банковский счёт')),
                DropdownMenuItem(
                  value: 'card',
                  child: Text('Банковская карта'),
                ),
                DropdownMenuItem(value: 'cash', child: Text('Наличные')),
                DropdownMenuItem(value: 'other', child: Text('Другой кошелёк')),
              ],
              onChanged: _saving
                  ? null
                  : (v) => setState(() {
                      _type = v!;
                      if (!isBankAccountType(_type)) _bankId = null;
                    }),
            ),
            if (banks != null) ...[
              const SizedBox(height: 20),
              banks.when(
                loading: () => const SkeletonField(),
                error: (error, stack) => TextButton(
                  onPressed: _saving
                      ? null
                      : () => ref.invalidate(banksProvider),
                  child: const Text('Не удалось загрузить банки. Повторить'),
                ),
                data: (items) => DropdownButtonFormField<String>(
                  isExpanded: true,
                  borderRadius: BorderRadius.circular(16),
                  dropdownColor: Theme.of(context).colorScheme.surface,
                  menuMaxHeight: 320,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  initialValue: items.any((b) => b.id == _bankId)
                      ? _bankId
                      : null,
                  decoration: const InputDecoration(labelText: 'Банк'),
                  items: [
                    for (final bank in items)
                      DropdownMenuItem(
                        value: bank.id,
                        child: BankLabel(label: bank.name, bankName: bank.name),
                      ),
                  ],
                  validator: (v) => v == null ? 'Выберите банк' : null,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _bankId = v),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _statementLast4,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                decoration: InputDecoration(
                  labelText: _type == 'card'
                      ? 'Последние 4 цифры карты'
                      : 'Последние 4 цифры счёта',
                  helperText:
                      'Для автоматического распределения выписок из Gmail.',
                  helperMaxLines: 2,
                ),
                validator: (v) => v != null && v.isNotEmpty && v.length != 4
                    ? 'Укажите 4 цифры'
                    : null,
              ),
            ],
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              isExpanded: true,
              borderRadius: BorderRadius.circular(16),
              dropdownColor: Theme.of(context).colorScheme.surface,
              menuMaxHeight: 320,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              initialValue: supportedCurrencies.contains(_currency)
                  ? _currency
                  : null,
              decoration: InputDecoration(
                labelText: 'Валюта',
                helperText: widget.account?.hasTransactions == true
                    ? 'Нельзя менять валюту счёта с операциями.'
                    : null,
              ),
              items: [
                for (final currency in supportedCurrencies)
                  DropdownMenuItem(value: currency, child: Text(currency)),
              ],
              validator: (v) => v == null ? 'Выберите валюту' : null,
              onChanged: _saving || widget.account?.hasTransactions == true
                  ? null
                  : (v) => setState(() => _currency = v!),
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _balance,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              inputFormatters: [MoneyInputFormatter(allowNegative: true)],
              decoration: const InputDecoration(
                labelText: 'Начальный баланс',
                helperText: 'До 2 знаков после запятой; можно указать минус.',
              ),
              validator: (v) => Money.tryParse(v ?? '') == null
                  ? 'Введите сумму до 18 цифр и 2 знаков после запятой'
                  : null,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: _saving || (banks != null && !banks.hasValue)
              ? null
              : _save,
          child: Text(_saving ? 'Сохранение…' : 'Сохранить'),
        ),
      ],
    );
  }
}
