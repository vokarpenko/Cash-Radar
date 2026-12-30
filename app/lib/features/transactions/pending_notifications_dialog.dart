import '../../shared/loading_skeleton.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth_navigation.dart';
import '../../shared/mobile_refresh.dart';
import '../../shared/adaptive_dialog.dart';
import '../accounts/accounts_repository.dart';
import '../accounts/bank_icon.dart';
import '../accounts/money.dart';
import '../dashboard/radar_insights_provider.dart';
import 'notification_matches_repository.dart';
import 'notification_transaction_form.dart';
import 'transaction_form.dart';
import 'transactions_repository.dart';
import 'armenian_translation.dart';

Future<void> openPendingNotifications(
  BuildContext context,
  WidgetRef ref,
  String owner,
) async {
  ref.invalidate(pendingNotificationsProvider(owner));
  if (isNativeMobile) {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => PendingNotificationsDialog(owner: owner, asPage: true),
      ),
    );
  } else {
    await showDialog<void>(
      context: context,
      builder: (_) => PendingNotificationsDialog(owner: owner),
    );
  }
}

class PendingNotificationsDialog extends ConsumerStatefulWidget {
  const PendingNotificationsDialog({
    required this.owner,
    this.asPage = false,
    super.key,
  });
  final String owner;
  final bool asPage;

  @override
  ConsumerState<PendingNotificationsDialog> createState() =>
      _PendingNotificationsDialogState();
}

class _PendingNotificationsDialogState
    extends ConsumerState<PendingNotificationsDialog> {
  late final AuthNavigation _navigation;
  bool _showMatched = false;
  bool _busy = false;
  bool _closing = false;
  bool _aiBusy = false;
  String? _aiError;
  String? _aiMessage;
  PendingNotification? _selected;
  String? _error;
  final _scroll = ScrollController();
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  bool get _sameUser =>
      _navigation.hasSession && _navigation.userId == widget.owner;

  @override
  void initState() {
    super.initState();
    _navigation = ref.read(authNavigationProvider);
    _navigation.addListener(_onSessionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _categorizeWithAi();
    });
  }

  Future<void> _categorizeWithAi() async {
    if (!_sameUser || _aiBusy) return;
    setState(() {
      _aiBusy = true;
      _aiError = null;
      _aiMessage = null;
    });
    try {
      final repository = ref.read(notificationMatchesRepositoryProvider);
      if (!await repository.autoAiEnabled(widget.owner) ||
          !mounted ||
          !_sameUser) {
        return;
      }
      for (var batch = 0; batch < 4; batch++) {
        if (!_sameUser) return;
        final result = await repository.categorizeNotifications(widget.owner);
        if (!mounted || !_sameUser) return;
        ref.invalidate(notificationCategorySuggestionsProvider(widget.owner));
        final changed =
            (result['rules'] as int? ?? 0) +
            (result['suggestions'] as int? ?? 0) +
            (result['unrecognized'] as int? ?? 0);
        if ((result['missing_categories'] as int? ?? 0) > 0) {
          setState(
            () => _aiMessage =
                'Для некоторых названий нет подходящих категорий. Выберите их вручную.',
          );
          break;
        }
        if (result['remaining'] != true) break;
        if (changed == 0 || batch == 3) {
          setState(
            () => _aiMessage =
                'Остались названия для распознавания. Повторите попытку.',
          );
          break;
        }
      }
    } on FunctionException catch (e) {
      if (mounted && _sameUser) {
        setState(
          () => _aiError =
              e.details is Map && (e.details as Map)['error'] is String
              ? (e.details as Map)['error'] as String
              : 'Gemini временно недоступен.',
        );
      }
    } catch (_) {
      if (mounted && _sameUser) {
        setState(() => _aiError = 'Не удалось выполнить AI-категоризацию.');
      }
    } finally {
      if (mounted && _sameUser && _aiBusy) setState(() => _aiBusy = false);
    }
  }

  void _onSessionChanged() {
    if (_sameUser || _closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).removeRoute(route);
    });
  }

  @override
  void dispose() {
    _navigation.removeListener(_onSessionChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _refresh() {
    final selected = _selected;
    if (selected != null) {
      ref.invalidate(
        notificationMatchCandidatesProvider((widget.owner, selected.id)),
      );
    }
    ref.invalidate(pendingNotificationsProvider(widget.owner));
    ref.invalidate(notificationCategorySuggestionsProvider(widget.owner));
    ref.invalidate(matchedNotificationsProvider(widget.owner));
  }

  Future<void> _pullToRefresh() async {
    if (!_sameUser || _busy) return;
    final selected = _selected;
    if (selected != null) {
      await waitForRefresh([
        ref.refresh(
          notificationMatchCandidatesProvider((
            widget.owner,
            selected.id,
          )).future,
        ),
      ]);
    } else if (_showMatched) {
      await waitForRefresh([
        ref.refresh(matchedNotificationsProvider(widget.owner).future),
      ]);
    } else {
      await waitForRefresh([
        ref.refresh(pendingNotificationsProvider(widget.owner).future),
        ref.refresh(
          notificationCategorySuggestionsProvider(widget.owner).future,
        ),
      ]);
    }
  }

  Future<bool> _change(
    Future<void> Function() save,
    String errorMessage,
  ) async {
    if (!_sameUser || _busy) return false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await save();
      if (!mounted || !_sameUser) return false;
      _select(null);
      _refresh();
      return true;
    } on PostgrestException catch (error) {
      if (!mounted || !_sameUser) return false;
      if (error.code == '22023' || error.code == '42501') {
        _refresh();
        setState(() => _error = 'Данные изменились. Проверьте список ещё раз.');
      } else {
        setState(() => _error = errorMessage);
      }
    } catch (_) {
      if (mounted && _sameUser) setState(() => _error = errorMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    return false;
  }

  Future<void> _dismiss(PendingNotification item) async {
    String? token;
    final success = await _change(() async {
      token = await ref
          .read(transactionsRepositoryProvider)
          .dismissNotification(item.id);
    }, 'Не удалось скрыть уведомление.');
    if (!success || !mounted || token == null) return;
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Уведомление скрыто'),
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: 'Отменить',
            onPressed: () => _undoDismiss(item, token!),
          ),
        ),
      );
  }

  Future<void> _undoDismiss(PendingNotification item, String token) async {
    if (!_sameUser) return;
    try {
      await ref
          .read(transactionsRepositoryProvider)
          .restoreNotification(item.id, token);
      if (mounted && _sameUser) _refresh();
    } catch (_) {
      if (mounted && _sameUser) {
        setState(() => _error = 'Не удалось восстановить уведомление.');
      }
    }
  }

  Future<void> _setMatch(
    PendingNotification item,
    NotificationMatch? match,
  ) async {
    final changed = await _change(
      () => ref
          .read(notificationMatchesRepositoryProvider)
          .setMatch(item.id, match),
      'Не удалось сохранить связь. Попробуйте ещё раз.',
    );
    if (changed && mounted && _sameUser) ref.invalidate(radarInsightsProvider);
  }

  Future<void> _editMatched(String id) async {
    if (_busy || !_sameUser) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final TransactionEntry? transaction;
    try {
      transaction = await ref
          .read(transactionsRepositoryProvider)
          .loadTransaction(id);
    } catch (_) {
      if (mounted && _sameUser) {
        setState(
          () => _error = 'Не удалось открыть операцию. Попробуйте ещё раз.',
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || !_sameUser || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (transaction == null) {
      _refresh();
      setState(() => _error = 'Операция больше недоступна.');
      return;
    }
    final saved = await showAdaptiveAction<bool>(
      context: context,
      builder: (_) => TransactionForm(transaction: transaction),
    );
    if (saved == true && mounted && _sameUser) _refresh();
  }

  Future<void> _create(PendingNotification item) async {
    if (_busy || !_sameUser) return;
    final result = await showAdaptiveAction<NotificationCreateResult>(
      context: context,
      builder: (_) =>
          NotificationTransactionForm(notification: item, owner: widget.owner),
    );
    if (!mounted || !_sameUser) return;
    if (result == NotificationCreateResult.created) {
      _refresh();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Операция создана.')));
    } else if (result == NotificationCreateResult.findMatches) {
      _select(item);
    }
  }

  void _select(PendingNotification? item) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _selected = item;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final theme = Theme.of(context);
    final mobile = MediaQuery.sizeOf(context).width < 560;
    final content = Column(
      children: [
        if (_aiBusy || _aiError != null || _aiMessage != null)
          ListTile(
            dense: true,
            title: Text(
              _aiBusy
                  ? 'Gemini распознаёт категории…'
                  : _aiError ?? _aiMessage!,
            ),
            trailing: !_aiBusy
                ? TextButton(
                    onPressed: _categorizeWithAi,
                    child: const Text('Повторить'),
                  )
                : null,
          ),
        if (!widget.asPage)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                if (selected != null)
                  IconButton(
                    tooltip: 'К уведомлениям',
                    onPressed: _busy ? null : () => _select(null),
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: Text(
                    selected == null
                        ? 'Предварительные уведомления'
                        : 'Связать с операцией',
                    style: theme.textTheme.titleLarge,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Обновить уведомления',
                  onPressed: _busy ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: selected != null
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${selected.merchant} · ${selected.amountLabel}\n'
                    'Выберите существующую операцию за близкую дату.',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              : SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Новые')),
                      ButtonSegment(value: true, label: Text('Связанные')),
                    ],
                    selected: {_showMatched},
                    onSelectionChanged: _busy
                        ? null
                        : (value) {
                            if (_scroll.hasClients) _scroll.jumpTo(0);
                            setState(() {
                              _showMatched = value.single;
                              _error = null;
                            });
                          },
                  ),
                ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (_busy && _showMatched)
          const LinearProgressIndicator(minHeight: 2)
        else
          const Divider(height: 1),
        Expanded(
          child: MobileRefresh(
            onRefresh: _pullToRefresh,
            child: CustomScrollView(
              physics: isNativeMobile
                  ? const AlwaysScrollableScrollPhysics()
                  : null,
              controller: _scroll,
              slivers: [
                if (_sameUser)
                  selected == null ? _notifications() : _candidates(selected),
              ],
            ),
          ),
        ),
      ],
    );
    if (widget.asPage) {
      return PopScope(
        canPop: !_busy && selected == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_busy && selected != null) _select(null);
        },
        child: ScaffoldMessenger(
          key: _messenger,
          child: Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: selected == null ? 'Назад' : 'К уведомлениям',
                onPressed: _busy
                    ? null
                    : () {
                        if (selected != null) {
                          _select(null);
                        } else {
                          Navigator.of(context).pop();
                        }
                      },
                icon: const Icon(Icons.arrow_back),
              ),
              title: Text(
                selected == null ? 'Уведомления' : 'Связать с операцией',
              ),
            ),
            body: SafeArea(top: false, child: content),
          ),
        ),
      );
    }
    if (mobile) {
      return Dialog.fullscreen(
        child: ScaffoldMessenger(
          key: _messenger,
          child: Scaffold(body: SafeArea(child: content)),
        ),
      );
    }
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 620,
        height: kIsWeb
            ? math.min(960, MediaQuery.sizeOf(context).height * .9)
            : math.min(640, MediaQuery.sizeOf(context).height * .8),
        child: ScaffoldMessenger(
          key: _messenger,
          child: Scaffold(body: content),
        ),
      ),
    );
  }

  Widget _notifications() {
    final list = _showMatched
        ? ref.watch(matchedNotificationsProvider(widget.owner))
        : ref.watch(pendingNotificationsProvider(widget.owner));
    return list.when(
      skipLoadingOnRefresh: _showMatched,
      loading: () => const _DialogState(child: SkeletonList(card: false)),
      error: (_, _) => _retry(),
      data: (items) => items.isEmpty
          ? _DialogState(
              child: Text(
                _showMatched
                    ? 'Связанных уведомлений нет'
                    : 'Новых уведомлений нет',
              ),
            )
          : _list(
              items.length,
              (context, index) => _notificationTile(items[index]),
              separators: false,
            ),
    );
  }

  Widget _notificationTile(PendingNotification item) {
    final theme = Theme.of(context);
    final category = _showMatched
        ? null
        : ref
              .watch(notificationCategorySuggestionsProvider(widget.owner))
              .asData
              ?.value[item.id];
    final kind = switch (item.kind) {
      'pre_purchase' => 'Холд',
      'pre_purchase_completion' => 'Завершение холда',
      'credit' => 'Зачисление или перевод',
      'card_transfer' => 'Перевод с карты',
      'cash_withdrawal' => 'Снятие наличных',
      'own_transfer' => 'Перевод собственных средств',
      'own_accounts' => 'Перевод между своими счетами',
      'account_debit' =>
        item.source == 'raiffeisen' ? 'Списание со счёта' : 'Списание с карты',
      'account_credit' => 'Зачисление на карту',
      _ => 'Покупка',
    };
    final source = switch (item.source) {
      'wallet' => 'Google Wallet',
      'ameria' => 'My Ameria',
      'acba' => 'acba digital',
      'alfa' => 'Альфа-Банк',
      'sber' => 'Сбербанк',
      'raiffeisen' => 'Райффайзенбанк',
      _ => item.source,
    };
    final date = DateTime.tryParse(item.occurredAt)?.toLocal();
    final when = date == null
        ? item.occurredAt
        : '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year} · '
              '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final amount = item.amountLabel;
    final bankName = switch (item.source) {
      'acba' => 'ACBA Bank',
      'ameria' => 'Ameria Bank',
      'alfa' => 'Альфа-Банк',
      'sber' => 'Сбербанк',
      'raiffeisen' => 'Райффайзенбанк',
      'wallet' => _walletBank(item),
      _ => null,
    };
    Widget action(
      String tooltip,
      String label,
      IconData icon,
      VoidCallback? onPressed,
    ) => Tooltip(
      message: tooltip,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
    final transactionId = item.matchedTransactionId;
    final VoidCallback? edit = _busy || transactionId == null
        ? null
        : () => _editMatched(transactionId);
    final card = Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _showMatched
            ? edit
            : _busy
            ? null
            : () => _select(item),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (bankName != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 2, right: 8),
                      child: BankIcon(bankName: bankName, size: 20),
                    ),
                  ],
                  Expanded(
                    child: TranslatedOperationTitle(
                      key: ValueKey(item.id),
                      original: item.merchant,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '$kind · $source${item.cardLast4?.isNotEmpty != true ? '' : ' · ••${item.cardLast4}'}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (category != null)
                Text(
                  '${category.categoryName} · ${category.sourceLabel}',
                  style: theme.textTheme.bodySmall,
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(amount, style: theme.textTheme.titleSmall),
                  Text(
                    when,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (item.rateLabel case final label?)
                Text(label, style: theme.textTheme.bodySmall),
              if (item.matchedDate != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Операция: ${item.matchedDate} · ${item.matchedDescription ?? 'Операция'}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 4),
              Wrap(
                spacing: 2,
                children: _showMatched
                    ? [
                        action(
                          'Изменить операцию',
                          'Изменить',
                          Icons.edit_outlined,
                          edit,
                        ),
                        action(
                          'Разорвать связь',
                          'Отвязать',
                          Icons.link_off_rounded,
                          _busy ? null : () => _setMatch(item, null),
                        ),
                      ]
                    : [
                        action(
                          'Создать операцию',
                          'Создать',
                          Icons.add_rounded,
                          _busy ? null : () => _create(item),
                        ),
                        action(
                          'Подобрать операцию',
                          'Связать',
                          Icons.link_rounded,
                          _busy ? null : () => _select(item),
                        ),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: _showMatched
          ? card
          : Semantics(
              customSemanticsActions: _busy
                  ? null
                  : {
                      const CustomSemanticsAction(
                        label: 'Скрыть уведомление',
                      ): () =>
                          _dismiss(item),
                    },
              child: Dismissible(
                key: ValueKey('notification-${item.id}'),
                direction: _busy
                    ? DismissDirection.none
                    : DismissDirection.endToStart,
                dismissThresholds: const {DismissDirection.endToStart: 0.6},
                confirmDismiss: (_) async {
                  await _dismiss(item);
                  return false;
                },
                background: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.visibility_off_outlined,
                            color: theme.colorScheme.onErrorContainer,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Скрыть',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onErrorContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                child: card,
              ),
            ),
    );
  }

  String? _walletBank(PendingNotification item) {
    final last4 = item.cardLast4;
    if (last4 == null || last4.isEmpty) return null;
    final accounts = ref.watch(accountsProvider).asData?.value;
    if (accounts == null) return null;
    final matching = accounts
        .where(
          (account) =>
              account.type == 'card' && account.statementLast4 == last4,
        )
        .toList();
    if (matching.isEmpty ||
        matching.any((account) => account.bankName == null)) {
      return null;
    }
    final banks = matching.map((account) => account.bankName!).toSet();
    const supported = {
      'ACBA Bank',
      'Ameria Bank',
      'Альфа-Банк',
      'Сбербанк',
      'Райффайзенбанк',
    };
    return banks.length == 1 && supported.contains(banks.single)
        ? banks.single
        : null;
  }

  Widget _candidates(PendingNotification item) {
    final key = (widget.owner, item.id);
    return ref
        .watch(notificationMatchCandidatesProvider(key))
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const _DialogState(child: SkeletonList(card: false)),
          error: (_, _) => _retry(),
          data: (matches) => matches.isEmpty
              ? const _DialogState(
                  child: Text(
                    'Подходящих операций пока нет. Можно создать операцию из уведомления или импортировать выписку.',
                    textAlign: TextAlign.center,
                  ),
                )
              : _list(matches.length, (_, index) {
                  final match = matches[index];
                  final amount =
                      '${Money.formatStored(match.amount)} ${match.currency}';
                  final debit = match.currency == match.accountCurrency
                      ? ''
                      : ' · по счёту ${Money.formatStored(match.accountAmount)} ${match.accountCurrency}';
                  return ListTile(
                    title: Text(match.description ?? 'Операция'),
                    subtitle: Text(
                      '${match.date} · ${match.accountName}\n$amount$debit'
                      '${match.exactAmount ? '\nСовпадает сумма' : ''}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Связать с этой операцией',
                      onPressed: _busy ? null : () => _setMatch(item, match),
                      icon: const Icon(Icons.link),
                    ),
                  );
                }),
        );
  }

  Widget _retry() => _DialogState(
    child: TextButton(
      onPressed: _refresh,
      child: const Text('Не удалось загрузить. Повторить'),
    ),
  );

  Widget _list(
    int count,
    IndexedWidgetBuilder builder, {
    bool separators = true,
  }) => SliverList.separated(
    itemCount: count,
    separatorBuilder: (_, _) => separators
        ? const Divider(height: 1, indent: 16, endIndent: 16)
        : const SizedBox.shrink(),
    itemBuilder: builder,
  );
}

class _DialogState extends StatelessWidget {
  const _DialogState({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Center(child: child),
    ),
  );
}
