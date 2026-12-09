import '../../shared/loading_skeleton.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth_navigation.dart';
import '../../shared/mobile_refresh.dart';
import '../../shared/adaptive_dialog.dart';
import '../accounts/money.dart';
import 'notification_matches_repository.dart';
import 'notification_transaction_form.dart';
import 'transactions_repository.dart';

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
  PendingNotification? _selected;
  String? _error;
  final _scroll = ScrollController();

  bool get _sameUser =>
      _navigation.hasSession && _navigation.userId == widget.owner;

  @override
  void initState() {
    super.initState();
    _navigation = ref.read(authNavigationProvider);
    _navigation.addListener(_onSessionChanged);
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
      ]);
    }
  }

  Future<void> _change(
    Future<void> Function() save,
    String errorMessage,
  ) async {
    if (!_sameUser || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await save();
      if (!mounted || !_sameUser) return;
      _select(null);
      _refresh();
    } on PostgrestException catch (error) {
      if (!mounted || !_sameUser) return;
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
  }

  Future<void> _dismiss(PendingNotification item) => _change(
    () => ref.read(transactionsRepositoryProvider).dismissNotification(item.id),
    'Не удалось скрыть уведомление.',
  );

  Future<void> _setMatch(PendingNotification item, NotificationMatch? match) =>
      _change(
        () => ref
            .read(notificationMatchesRepositoryProvider)
            .setMatch(item.id, match),
        'Не удалось сохранить связь. Попробуйте ещё раз.',
      );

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
                    '${selected.merchant} · ${Money.formatStored(selected.amount)} ${selected.currency}\n'
                    'Выберите существующую операцию за близкую дату.',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              : SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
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
      );
    }
    if (mobile) {
      return Dialog.fullscreen(child: SafeArea(child: content));
    }
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 620,
        height: math.min(640, MediaQuery.sizeOf(context).height * .8),
        child: content,
      ),
    );
  }

  Widget _notifications() {
    final list = _showMatched
        ? ref.watch(matchedNotificationsProvider(widget.owner))
        : ref.watch(pendingNotificationsProvider(widget.owner));
    return list.when(
      skipLoadingOnRefresh: false,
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
            ),
    );
  }

  Widget _notificationTile(PendingNotification item) {
    final kind = switch (item.kind) {
      'pre_purchase' => 'Холд',
      'pre_purchase_completion' => 'Завершение холда',
      'credit' => 'Зачисление или перевод',
      'card_transfer' => 'Перевод с карты',
      'own_transfer' => 'Перевод собственных средств',
      'own_accounts' => 'Перевод между своими счетами',
      'account_debit' => item.source == 'raiffeisen' ? 'Списание со счёта' : 'Списание с карты',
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
    final amount = '${Money.formatStored(item.amount)} ${item.currency}';
    return ListTile(
      title: Text(item.merchant),
      subtitle: Text(
        '$kind · $source${item.cardLast4?.isNotEmpty != true ? '' : ' · ••${item.cardLast4}'}\n'
        '$when${item.timeSource == 'notification' ? ' · время уведомления' : ''}\n'
        '$amount'
        '${item.matchedDate == null ? '' : '\nОперация: ${item.matchedDate} · ${item.matchedDescription ?? 'Операция'}'}',
      ),
      onTap: _busy || _showMatched ? null : () => _select(item),
      trailing: _showMatched
          ? IconButton(
              tooltip: 'Разорвать связь',
              onPressed: _busy ? null : () => _setMatch(item, null),
              icon: const Icon(Icons.link_off),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Создать операцию',
                  onPressed: _busy ? null : () => _create(item),
                  icon: const Icon(Icons.add_circle_outline),
                ),
                IconButton(
                  tooltip: 'Подобрать операцию',
                  onPressed: _busy ? null : () => _select(item),
                  icon: const Icon(Icons.link),
                ),
                IconButton(
                  tooltip: 'Скрыть уведомление',
                  onPressed: _busy ? null : () => _dismiss(item),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
    );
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

  Widget _list(int count, IndexedWidgetBuilder builder) => SliverList.separated(
    itemCount: count,
    separatorBuilder: (_, _) =>
        const Divider(height: 1, indent: 16, endIndent: 16),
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
