import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth_navigation.dart';
import '../../app/ledger_updates.dart';
import '../../shared/adaptive_dialog.dart';
import '../../shared/loading_skeleton.dart';
import '../accounts/accounts_repository.dart';
import '../accounts/bank_icon.dart';
import '../accounts/money.dart';
import '../transfers/armenian_transfers.dart';
import '../notifications/notification_bridge.dart';
import 'notification_matches_repository.dart';
import 'transactions_repository.dart';

enum NotificationCreateResult { created, findMatches }

class NotificationTransactionForm extends ConsumerStatefulWidget {
  const NotificationTransactionForm({
    required this.notification,
    required this.owner,
    super.key,
  });
  final PendingNotification notification;
  final String owner;

  @override
  ConsumerState<NotificationTransactionForm> createState() =>
      _NotificationTransactionFormState();
}

class _NotificationTransactionFormState
    extends ConsumerState<NotificationTransactionForm> {
  late final AuthNavigation _navigation;
  String? _accountId, _categoryId, _depositId, _error;
  bool _abroad = false;
  bool _categoryTouched = false;
  bool _saving = false, _closing = false;

  @override
  void initState() {
    super.initState();
    _navigation = ref.read(authNavigationProvider);
    _navigation.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (_closing ||
        (_navigation.hasSession && _navigation.userId == widget.owner)) {
      return;
    }
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    _navigation.removeListener(_onSessionChanged);
    super.dispose();
  }

  Future<void> _save(
    String? account, {
    String? category,
    String? deposit,
    bool allowDuplicate = false,
    bool suggested = false,
    AccountSummary? target,
    TransferQuote? quote,
  }) async {
    final internalTransfer =
        (widget.notification.source == 'acba' &&
            (widget.notification.kind == 'account_debit' ||
                widget.notification.kind == 'account_credit')) ||
        widget.notification.kind == 'own_accounts';
    if (_saving ||
        account == null ||
        (_abroad
            ? target == null
            : internalTransfer
            ? deposit == null
            : category == null) ||
        !_navigation.hasSession ||
        _navigation.userId != widget.owner) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repository = ref.read(notificationMatchesRepositoryProvider);
      if (_abroad) {
        final id = await ref
            .read(armenianTransfersProvider)
            .start(
              widget.notification.id,
              account,
              target!.id,
              target.bankCode!,
              quote,
              allowDuplicate,
            );
        if (!mounted || _navigation.userId != widget.owner) return;
        invalidateLedger(ref);
        if (NotificationBridge.supported) {
          final scheduled = await NotificationBridge.remindTransfer(
            widget.owner,
            id,
            target.bankCode!,
            const Duration(hours: 4),
          );
          if (!mounted || _navigation.userId != widget.owner) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                scheduled
                    ? 'Напомним проверить зачисление через 4 часа.'
                    : 'Перевод сохранён. Напоминания недоступны. Проверьте разрешение на уведомления Cash Radar.',
              ),
            ),
          );
        }
      } else if (internalTransfer) {
        await repository.createTransfer(
          widget.notification.id,
          account,
          deposit!,
          allowDuplicate: allowDuplicate,
        );
      } else {
        await repository.createTransaction(
          widget.notification.id,
          account,
          category!,
          allowDuplicate: allowDuplicate,
          suggested: suggested,
        );
      }
      if (!mounted ||
          !_navigation.hasSession ||
          _navigation.userId != widget.owner) {
        return;
      }
      if (!_abroad) invalidateLedger(ref);
      Navigator.of(context).pop(NotificationCreateResult.created);
    } on PostgrestException catch (error) {
      if (!mounted ||
          !_navigation.hasSession ||
          _navigation.userId != widget.owner) {
        return;
      }
      if (error.code == 'P0001' &&
          error.message == 'Possible duplicate transaction' &&
          !allowDuplicate) {
        setState(() => _saving = false);
        final choice = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Возможное совпадение'),
            content: const Text(
              'На этом счёте уже есть операция с такой суммой и близкой датой. Проверьте, не относится ли уведомление к ней.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Посмотреть совпадения'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Создать всё равно'),
              ),
            ],
          ),
        );
        if (!mounted ||
            !_navigation.hasSession ||
            _navigation.userId != widget.owner) {
          return;
        }
        if (choice == false) {
          Navigator.of(context).pop(NotificationCreateResult.findMatches);
        } else if (choice == true) {
          await _save(
            account,
            category: category,
            deposit: deposit,
            allowDuplicate: true,
            suggested: suggested,
            target: target,
            quote: quote,
          );
        }
      } else {
        setState(
          () => _error = error.code == '22023' || error.code == '42501'
              ? 'Уведомление, счёт или категория изменились. Обновите список и попробуйте снова.'
              : 'Не удалось создать операцию. Попробуйте снова.',
        );
      }
    } catch (_) {
      if (mounted && _navigation.userId == widget.owner) {
        setState(
          () => _error = 'Не удалось создать операцию. Попробуйте снова.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.notification;
    final income = item.kind == 'credit' || item.kind == 'account_credit';
    final internalTransfer =
        (item.source == 'acba' &&
            (item.kind == 'account_debit' || item.kind == 'account_credit')) ||
        item.kind == 'own_accounts';
    final accounts = ref.watch(accountsProvider);
    final categories = ref.watch(transactionCategoriesProvider);
    final suggestion = ref.watch(
      notificationSuggestedAccountProvider((widget.owner, item.id)),
    );
    final targetSuggestion = item.kind == 'own_accounts'
        ? ref.watch(
            notificationSuggestedTargetAccountProvider((widget.owner, item.id)),
          )
        : null;
    final canTransfer =
        item.source == 'raiffeisen' &&
        item.kind == 'account_debit' &&
        item.currency == 'RUB';
    final targets =
        accounts.asData?.value
            .where(
              (a) =>
                  a.isActive &&
                  isBankAccountType(a.type) &&
                  a.currency == 'AMD' &&
                  (a.bankCode == 'acba_am' || a.bankCode == 'ameria_am'),
            )
            .toList() ??
        <AccountSummary>[];
    final target = _abroad
        ? targets.where((a) => a.id == _depositId).firstOrNull
        : null;
    final quote = target == null
        ? null
        : ref.watch(transferQuoteProvider(target.bankCode!));
    final availableAccounts =
        accounts.asData?.value
            .where(
              (a) =>
                  a.isActive &&
                  item.acceptsCurrency(a.currency) &&
                  (!_abroad ||
                      (a.bankCode == 'raiffeisen_ru' &&
                          isBankAccountType(a.type))) &&
                  (!internalTransfer ||
                      (item.kind == 'own_accounts'
                          ? isBankAccountType(a.type)
                          : a.type == 'card')),
            )
            .toList() ??
        [];
    final availableCategories =
        categories.asData?.value
            .where((c) => c.kind == (income ? 'income' : 'expense'))
            .toList() ??
        [];
    final candidateAccount =
        _accountId ??
        (_abroad && availableAccounts.length == 1
            ? availableAccounts.single.id
            : suggestion.asData?.value);
    final account = availableAccounts.any((a) => a.id == candidateAccount)
        ? candidateAccount
        : null;
    final card = availableAccounts.where((a) => a.id == account).firstOrNull;
    final availableDeposits =
        accounts.asData?.value
            .where(
              (a) =>
                  a.isActive &&
                  (item.kind == 'own_accounts'
                      ? isBankAccountType(a.type)
                      : a.type == 'bank') &&
                  a.currency == item.currency &&
                  a.bankId != null &&
                  a.bankId == card?.bankId &&
                  a.id != account,
            )
            .toList() ??
        [];
    final candidateDeposit =
        _depositId ??
        (item.kind == 'own_accounts'
            ? targetSuggestion?.asData?.value
            : availableDeposits.length == 1
            ? availableDeposits.first.id
            : null);
    final deposit = availableDeposits.any((a) => a.id == candidateDeposit)
        ? candidateDeposit
        : null;
    final ownCategories = availableCategories
        .where((c) => c.isInternalTransfer)
        .toList();
    final categoryChoice =
        _categoryId ??
        ((item.kind == 'own_transfer' ||
                    (item.source == 'raiffeisen' &&
                        item.kind == 'credit' &&
                        item.merchant == 'Перевод собственных средств')) &&
                ownCategories.length == 1
            ? ownCategories.first.id
            : ref
                  .watch(notificationCategorySuggestionsProvider(widget.owner))
                  .asData
                  ?.value[item.id]
                  ?.categoryId);
    final category = availableCategories.any((c) => c.id == categoryChoice)
        ? categoryChoice
        : null;
    return AdaptiveFormDialog(
      title: Text(
        internalTransfer || _abroad
            ? 'Перевод между своими счетами'
            : 'Создать операцию',
      ),
      width: 460,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(item.merchant, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '${item.kind == 'own_accounts'
                ? 'Со счёта на счёт'
                : internalTransfer
                ? (income ? 'Со счёта на карту' : 'С карты на счёт')
                : _abroad
                ? 'Списание'
                : (income ? 'Доход' : 'Расход')} · ${item.amountLabel}',
          ),
          if (item.rateLabel case final label?)
            Text(
              card?.currency == item.currency
                  ? 'Счёт в валюте операции. Пересчёт не нужен.'
                  : '$label. Проверьте сумму перед сохранением.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (item.kind == 'pre_purchase' ||
              item.kind == 'pre_purchase_completion')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Сумма холда может отличаться от окончательной суммы в выписке.',
              ),
            ),
          const SizedBox(height: 16),
          if (canTransfer)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Перевод за границу'),
              subtitle: const Text('На свой счёт в ACBA или Ameria · AMD'),
              value: _abroad,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _abroad = value;
                      _depositId = null;
                      _error = null;
                      if (value && card?.bankCode != 'raiffeisen_ru') {
                        _accountId = null;
                      }
                    }),
            ),
          accounts.when(
            loading: () => const SkeletonField(),
            error: (_, _) => TextButton(
              onPressed: () => ref.invalidate(accountsProvider),
              child: const Text('Не удалось загрузить счета. Повторить'),
            ),
            data: (_) => availableAccounts.isEmpty
                ? Text(
                    _abroad
                        ? 'Добавьте активный рублёвый счёт Райффайзенбанка.'
                        : transactionOnlyCurrencies.contains(item.currency) &&
                              item.equivalentCurrency == null
                        ? 'Курс недоступен. Если уведомление ещё в шторке, добавьте его повторно через настройки.'
                        : 'Нет активных счетов в валюте ${item.equivalentCurrency ?? item.currency}. Создайте подходящий счёт в разделе «Счета».',
                  )
                : DropdownButtonFormField<String>(
                    key: ValueKey(account),
                    initialValue: account,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: _abroad || item.kind == 'own_accounts'
                          ? 'Счёт списания'
                          : internalTransfer
                          ? 'Карта'
                          : 'Счёт',
                    ),
                    items: [
                      for (final a in availableAccounts)
                        DropdownMenuItem(
                          value: a.id,
                          child: BankLabel(
                            label: '${a.name} · ${a.currency}',
                            bankName: a.bankName,
                            isBank: isBankAccountType(a.type),
                          ),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() {
                            _accountId = value;
                            _depositId = null;
                          }),
                  ),
          ),
          const SizedBox(height: 16),
          if (_abroad) ...[
            if (targets.isEmpty)
              const Text('Добавьте активный счёт ACBA или Ameria в AMD.')
            else
              DropdownButtonFormField<String>(
                key: ValueKey('target-${target?.id}'),
                initialValue: target?.id,
                decoration: const InputDecoration(labelText: 'Счёт зачисления'),
                isExpanded: true,
                items: [
                  for (final a in targets)
                    DropdownMenuItem(
                      value: a.id,
                      child: BankLabel(
                        bankName: a.bankName,
                        label: '${a.name} · ${a.bankName}',
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _depositId = value),
              ),
            if (quote != null) ...[
              const SizedBox(height: 12),
              quote.when(
                loading: () => const Text('Загружаем курс Rate.am…'),
                error: (_, _) => TextButton(
                  onPressed: _saving
                      ? null
                      : () => ref.invalidate(
                          transferQuoteProvider(target!.bankCode!),
                        ),
                  child: const Text('Курс недоступен. Повторить'),
                ),
                data: (q) => Text(
                  'В пути ≈ ${Money.formatStored(q.estimate(item.amount))} AMD\n${q.label}',
                ),
              ),
              const Text(
                'Драмы появятся на балансе после подтверждения на главном экране.',
              ),
            ],
          ] else if (internalTransfer)
            DropdownButtonFormField<String>(
              key: ValueKey('deposit-$deposit'),
              initialValue: deposit,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: item.kind == 'own_accounts'
                    ? 'Счёт зачисления'
                    : 'Счёт ACBA',
              ),
              items: [
                for (final a in availableDeposits)
                  DropdownMenuItem(
                    value: a.id,
                    child: Text(
                      '${a.name} · ${a.currency}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _depositId = value),
            )
          else
            categories.when(
              loading: () => const SkeletonField(),
              error: (_, _) => TextButton(
                onPressed: () => ref.invalidate(transactionCategoriesProvider),
                child: const Text('Не удалось загрузить категории. Повторить'),
              ),
              data: (_) => availableCategories.isEmpty
                  ? const Text(
                      'Нет подходящих категорий. Создайте категорию в настройках.',
                    )
                  : DropdownButtonFormField<String>(
                      key: ValueKey('category-$category'),
                      initialValue: category,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Категория'),
                      items: [
                        for (final c in availableCategories)
                          DropdownMenuItem(
                            value: c.id,
                            child: Text(
                              c.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() {
                              _categoryTouched = true;
                              _categoryId = value;
                            }),
                    ),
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
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed:
              _saving ||
                  account == null ||
                  quote?.isLoading == true ||
                  (_abroad
                      ? target == null
                      : internalTransfer
                      ? deposit == null
                      : category == null)
              ? null
              : () => _save(
                  account,
                  category: category,
                  deposit: deposit,
                  target: target,
                  quote: quote?.asData?.value,
                  suggested:
                      !_categoryTouched &&
                      ref
                              .read(
                                notificationCategorySuggestionsProvider(
                                  widget.owner,
                                ),
                              )
                              .asData
                              ?.value[item.id]
                              ?.categoryId ==
                          category,
                ),
          child: Text(
            _saving
                ? 'Сохранение…'
                : _abroad
                ? 'Отметить в пути'
                : internalTransfer
                ? 'Создать перевод'
                : 'Создать',
          ),
        ),
      ],
    );
  }
}
