import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_navigation.dart';
import '../../app/auth_navigation.dart';
import '../../shared/loading_skeleton.dart';
import '../analytics/period_report.dart';
import '../imports/import_repository.dart';
import '../transactions/pending_notifications_dialog.dart';
import '../transactions/transactions_repository.dart';
import 'radar_attention_data.dart';

enum _Action { notifications, categories, statement, retry }

typedef _Selection = (_Action, String?);

class RadarAttention extends ConsumerWidget {
  const RadarAttention({
    super.key,
    required this.owner,
    required this.today,
    required this.state,
  });
  final String owner;
  final DateTime today;
  final AsyncValue<RadarAttentionData> state;

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    RadarAttentionData data, {
    bool waiting = false,
  }) async {
    final session = ref.read(authNavigationProvider);
    final files = data.statements ?? const <ReadyStatement>[];
    final hasCategories = (data.categories ?? 0) > 0;
    final _Selection? selection = waiting
        ? (_Action.notifications, null)
        : !data.incomplete && files.isEmpty && hasCategories
        ? (_Action.categories, null)
        : !data.incomplete && files.length == 1 && !hasCategories
        ? (_Action.statement, files.single.id)
        : await showModalBottomSheet<_Selection>(
            context: context,
            useRootNavigator: true,
            useSafeArea: true,
            isScrollControlled: true,
            constraints: const BoxConstraints(maxWidth: double.infinity),
            showDragHandle: true,
            backgroundColor: Theme.of(context).colorScheme.surface,
            builder: (sheetContext) => ListenableBuilder(
              listenable: session,
              builder: (context, _) {
                if (session.userId != owner || !session.hasSession) {
                  final route = ModalRoute.of(sheetContext);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (route?.isActive == true) {
                      route!.navigator?.removeRoute(route);
                    }
                  });
                  return const SizedBox.shrink();
                }
                return _Tasks(data);
              },
            ),
          );
    if (!context.mounted ||
        selection == null ||
        session.userId != owner ||
        !session.hasSession) {
      return;
    }
    switch (selection.$1) {
      case _Action.notifications:
        await openPendingNotifications(context, ref, owner);
        if (context.mounted) {
          ref.invalidate(radarAttentionProvider((owner, today)));
        }
      case _Action.categories:
        ref.invalidate(transactionsProvider);
        context.openDetail(
          Uri(
            path: '/transactions',
            queryParameters: {
              'from': dateKey(DateTime.utc(today.year, today.month)),
              'to': dateKey(today),
              'category': categoryReviewFilter,
            },
          ).toString(),
        );
      case _Action.statement:
        final id = selection.$2!;
        ref.invalidate(importDetailProvider(id));
        context.openDetail('/imports/${Uri.encodeComponent(id)}');
      case _Action.retry:
        ref.invalidate(radarAttentionProvider((owner, today)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = state.value;
    final count = data?.reviewCount ?? 0;
    final pending = data?.notifications ?? 0;
    final failed = state.hasError || (data?.incomplete ?? false);
    final loading = data == null && !failed;
    final retry = failed && count == 0;
    void refresh() => ref.invalidate(radarAttentionProvider((owner, today)));
    Widget tile(
      String label,
      String value,
      VoidCallback? onTap, {
      bool highlight = false,
    }) => Expanded(
      child: InkWell(
        onTap: onTap,
        child: Ink(
          color: highlight ? scheme.primaryContainer : null,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: highlight
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      value,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: highlight
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface,
                      ),
                    ),
                  ),
                  if (onTap != null)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: highlight
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: loading
            ? const Padding(
                padding: EdgeInsets.all(16),
                child: SkeletonLine(height: 32),
              )
            : IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    tile(
                      'К проверке',
                      retry
                          ? 'Повторить'
                          : count > 0
                          ? '$count${failed ? '+' : ''}'
                          : pending > 0
                          ? 'Задач нет'
                          : 'Всё разобрано',
                      retry
                          ? refresh
                          : count > 0
                          ? () => _open(context, ref, data!)
                          : null,
                      highlight: count > 0,
                    ),
                    const VerticalDivider(width: 1),
                    tile(
                      'Ждут сверки',
                      data?.notifications == null ? 'Нет данных' : '$pending',
                      pending > 0
                          ? () => _open(context, ref, data!, waiting: true)
                          : null,
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Tasks extends StatelessWidget {
  const _Tasks(this.data);
  final RadarAttentionData data;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statements = data.statements ?? const <ReadyStatement>[];
    Widget task(
      IconData icon,
      String title,
      String subtitle,
      _Action action, {
      String? id,
      int? count,
    }) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(title),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (count != null) Text('$count', style: theme.textTheme.titleMedium),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
      onTap: () => Navigator.pop(context, (action, id)),
    );
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Требуют внимания',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                for (final statement in statements)
                  task(
                    Icons.receipt_long_outlined,
                    'Проверить выписку',
                    '${MaterialLocalizations.of(context).formatShortDate(statement.created)} · ${statement.filename}',
                    _Action.statement,
                    id: statement.id,
                  ),
                if ((data.categories ?? 0) > 0)
                  task(
                    Icons.category_outlined,
                    'Уточнить категории',
                    'Операции в «Прочих» за этот месяц',
                    _Action.categories,
                    count: data.categories,
                  ),
                if (data.incomplete)
                  task(
                    Icons.refresh_rounded,
                    'Повторить проверку',
                    'Часть данных не загрузилась',
                    _Action.retry,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
