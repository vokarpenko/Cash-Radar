import '../../shared/loading_skeleton.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth_navigation.dart';
import '../../shared/adaptive_dialog.dart';
import '../accounts/money.dart';
import 'notification_matches_repository.dart';
import 'transactions_repository.dart';

class PendingNotificationsDialog extends ConsumerStatefulWidget {
  const PendingNotificationsDialog({required this.owner, super.key});
  final String owner;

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
      setState(() => _selected = null);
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

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final theme = Theme.of(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 620,
        height: math.min(640, MediaQuery.sizeOf(context).height * .8),
        child: CustomScrollView(
          controller: ActionSheetScroll.maybeOf(context),
          physics: ActionSheetScroll.maybeOf(context) == null
              ? null
              : const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (selected != null)
                      IconButton(
                        tooltip: 'К уведомлениям',
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _selected = null;
                                _error = null;
                              }),
                        icon: const Icon(Icons.arrow_back),
                      ),
                    Text(
                      selected == null
                          ? 'Предварительные уведомления'
                          : 'Связать с выпиской',
                      style: theme.textTheme.titleLarge,
                    ),
                    IconButton(
                      tooltip: 'Обновить уведомления',
                      onPressed: _busy ? null : _refresh,
                      icon: const Icon(Icons.refresh),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: selected != null
                    ? Text(
                        '${selected.merchant} · ${Money.formatStored(selected.amount)} ${selected.currency}\n'
                        'Выберите операцию из выписки за близкую дату.',
                      )
                    : SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Новые')),
                          ButtonSegment(value: true, label: Text('Связанные')),
                        ],
                        selected: {_showMatched},
                        onSelectionChanged: _busy
                            ? null
                            : (value) => setState(() {
                                _showMatched = value.single;
                                _error = null;
                              }),
                      ),
              ),
            ),
            if (_error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: Divider(height: 1)),
            if (_sameUser)
              selected == null ? _notifications() : _candidates(selected),
          ],
        ),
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
      _ => 'Покупка',
    };
    final source = switch (item.source) {
      'wallet' => 'Google Wallet',
      'ameria' => 'My Ameria',
      'acba' => 'acba digital',
      'alfa' => 'Альфа-Банк',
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
        '${item.matchedDate == null ? '' : '\nВыписка: ${item.matchedDate} · ${item.matchedDescription ?? 'Операция'}'}',
      ),
      onTap: _busy || _showMatched
          ? null
          : () => setState(() {
              _selected = item;
              _error = null;
            }),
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
                  tooltip: 'Подобрать операцию из выписки',
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _selected = item;
                          _error = null;
                        }),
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
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Подходящих операций в выписках ещё нет. Импортируйте выписку и обновите список.',
                      textAlign: TextAlign.center,
                    ),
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
                    title: Text(match.description ?? 'Операция из выписки'),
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
