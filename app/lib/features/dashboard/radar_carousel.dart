import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../shared/category_badge.dart';
import '../../shared/loading_skeleton.dart';
import '../analytics/analytics_format.dart';
import 'radar_insights.dart';
import 'radar_insights_provider.dart';

class RadarCarousel extends ConsumerWidget {
  const RadarCarousel({
    required this.owner,
    required this.today,
    required this.currency,
    super.key,
  });
  final String owner;
  final DateTime today;
  final String? currency;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final code = currency;
    final query = code == null
        ? null
        : radarInsightsProvider((owner, today, code));
    final state = query == null
        ? const AsyncLoading<List<RadarInsight>>()
        : ref.watch(query);
    final scaler = MediaQuery.textScalerOf(context);
    final height = 48 + scaler.scale(16) * 1.5 + scaler.scale(14) * 4.5;
    return state.when(
      loading: () => _Panel(
        height: height,
        child: const Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    SkeletonLine(width: 30, height: 30),
                    SizedBox(width: 12),
                    Expanded(child: SkeletonLine(height: 16)),
                  ],
                ),
                SizedBox(height: 14),
                SkeletonLine(),
                SizedBox(height: 8),
                SkeletonLine(width: 148),
              ],
            ),
          ),
        ),
      ),
      error: (_, _) => _Panel(
        height: height,
        child: Center(
          child: TextButton.icon(
            onPressed: () => ref.invalidate(query!),
            icon: const Icon(Icons.refresh),
            label: const Text('Загрузить наблюдения ещё раз'),
          ),
        ),
      ),
      data: (items) {
        if (items.isEmpty) {
          return _Panel(
            height: height,
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: Text(
                    'Пока нет заметных изменений в расходах.',
                    style: Theme.of(context).textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          );
        }
        return _Pages(key: ObjectKey(items), items: items, height: height);
      },
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.child,
    required this.height,
    this.all = const [],
    this.count = 0,
    this.index = 0,
  });
  final Widget child;
  final double height;
  final int count, index;
  final List<RadarInsight> all;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'На радаре',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (count > 1) ...[
                  if (MediaQuery.textScalerOf(context).scale(16) <= 17 &&
                      MediaQuery.sizeOf(context).width >= 380)
                    for (var i = 0; i < count; i++)
                      Container(
                        width: i == index ? 16 : 6,
                        height: 6,
                        margin: const EdgeInsets.only(right: 4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          color: i == index
                              ? AppColors.yellow
                              : theme.colorScheme.outlineVariant,
                        ),
                      ),
                  const SizedBox(width: 6),
                  Text(
                    '${index + 1}/$count',
                    style: theme.textTheme.labelMedium,
                  ),
                ],
                if (all.length > 1) ...[
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () =>
                        _showInsightSheet(context, _AllInsights(all)),
                    child: Text('Все (${all.length})'),
                  ),
                ],
              ],
            ),
          ),
        ),
        SizedBox(height: height, width: double.infinity, child: child),
      ],
    );
  }
}

class _Pages extends StatefulWidget {
  const _Pages({super.key, required this.items, required this.height});
  final List<RadarInsight> items;
  final double height;

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> {
  final pages = PageController(keepPage: false);
  late final featured = featuredRadarInsights(widget.items);
  int index = 0;

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Panel(
    height: widget.height,
    all: widget.items,
    count: featured.length,
    index: index,
    child: LayoutBuilder(
      builder: (context, constraints) {
        // Keep the resting card flush with the chart. Only the space
        // between pages should be visible during a swipe.
        const gap = 16.0;
        final width = constraints.maxWidth + gap;
        return ClipRect(
          child: OverflowBox(
            minWidth: width,
            maxWidth: width,
            child: PageView.builder(
              controller: pages,
              itemCount: featured.length,
              onPageChanged: (page) => setState(() => index = page),
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: gap / 2),
                child: _InsightCard(featured[i]),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _InsightEmoji extends StatelessWidget {
  const _InsightEmoji(this.kind);
  final InsightKind kind;

  @override
  Widget build(BuildContext context) {
    final emoji = switch (kind) {
      InsightKind.budget => '🎯',
      InsightKind.recurring => '🔄',
      InsightKind.large => '💸',
      InsightKind.category => '📊',
      InsightKind.frequent => '🛍️',
      InsightKind.average => '🧾',
      InsightKind.small => '🪙',
      InsightKind.weekly => '🏆',
      InsightKind.pause => '🌿',
      InsightKind.delivery => '🍔',
      InsightKind.coffee => '☕',
      InsightKind.favorite => '👑',
      InsightKind.weekday => '📅',
      InsightKind.night => '🌙',
      InsightKind.taxi => '🚕',
      InsightKind.savings => '💰',
      InsightKind.record => '🔥',
      InsightKind.newMerchant => '🆕',
      InsightKind.pace => '📈',
      InsightKind.fees => '💳',
      InsightKind.subscriptions => '🧛',
      InsightKind.busyDay => '⚡',
    };
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 32,
        child: Center(
          child: Text(
            emoji,
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 26, height: 1),
          ),
        ),
      ),
    );
  }
}

class _InsightCard extends StatelessWidget {
  const _InsightCard(this.item, {this.compact = true});
  final bool compact;
  final RadarInsight item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () => _showInsightSheet(context, _InsightDetails(item)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  _InsightEmoji(item.kind),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: compact ? 1 : null,
                      overflow: compact
                          ? TextOverflow.ellipsis
                          : TextOverflow.visible,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 20),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                item.body,
                maxLines: compact ? 3 : null,
                overflow: compact
                    ? TextOverflow.ellipsis
                    : TextOverflow.visible,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InsightDetails extends StatelessWidget {
  const _InsightDetails(this.item);
  final RadarInsight item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = item.operations;
    return _InsightSheet(
      title: 'На радаре',
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        shrinkWrap: true,
        itemCount: 1 + rows.length,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _InsightEmoji(item.kind),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        item.title,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(item.body),
                if (rows.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(
                    'Операции · ${rows.length}',
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ],
            );
          }
          final row = rows[i - 1];
          final time = row.bankTime;
          final clock = item.kind == InsightKind.night && time != null
              ? ' · ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}'
              : '';
          final date =
              '${row.date.day.toString().padLeft(2, '0')}.${row.date.month.toString().padLeft(2, '0')}.${row.date.year}$clock';
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                CategoryBadge.icon(
                  row.category,
                  kind: row.isIncome ? 'income' : 'expense',
                  categoryId: row.categoryId,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            row.merchant.isEmpty ? row.category : row.merchant,
                            style: theme.textTheme.titleSmall,
                          ),
                          Text(
                            '${row.isIncome ? '+' : ''}${analyticsAmount(row.original)} ${row.currency}',
                            style: theme.textTheme.titleSmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        row.merchant.isEmpty ? date : '$date · ${row.category}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

void _showInsightSheet(BuildContext context, Widget content) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    constraints: const BoxConstraints(maxWidth: double.infinity),
    builder: (_) => content,
  );
}

class _AllInsights extends StatelessWidget {
  const _AllInsights(this.items);
  final List<RadarInsight> items;

  @override
  Widget build(BuildContext context) => _InsightSheet(
    title: 'Все наблюдения · ${items.length}',
    child: ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      shrinkWrap: true,
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) => _InsightCard(items[i], compact: false),
    ),
  );
}

class _InsightSheet extends StatelessWidget {
  const _InsightSheet({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 10),
            child: Row(
              children: [
                Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(child: child),
        ],
      ),
    );
  }
}
