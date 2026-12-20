import 'package:flutter/material.dart';

import '../../app/main_scroll_area.dart';
import '../../shared/category_badge.dart';
import '../../shared/mobile_refresh.dart';
import '../transactions/transactions_repository.dart';

enum _Filter {
  all('Все'),
  expense('Расходы'),
  income('Доходы'),
  on('Включённые'),
  off('Выключенные');

  const _Filter(this.label);
  final String label;
}

typedef RuleSearch = ({String text, String kind, bool? enabled});

class RulesList<T> extends StatefulWidget {
  const RulesList({
    required this.items,
    required this.description,
    required this.empty,
    required this.search,
    required this.tile,
    required this.refresh,
    this.addLabel,
    this.onAdd,
    super.key,
  });
  final List<T> items;
  final String description, empty;
  final RuleSearch Function(T) search;
  final Widget Function(T) tile;
  final Future<void> Function() refresh;
  final String? addLabel;
  final VoidCallback? onAdd;

  @override
  State<RulesList<T>> createState() => _RulesListState<T>();
}

class _RulesListState<T> extends State<RulesList<T>> {
  final _query = TextEditingController();
  _Filter _filter = _Filter.all;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _change(_Filter filter) {
    setState(() => _filter = filter);
    final scroll = MainScrollArea.controllerOf(context);
    if (scroll != null && scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.text.trim().toLowerCase();
    final theme = Theme.of(context);
    final all = widget.items;
    final hasStatus =
        all.isNotEmpty && widget.search(all.first).enabled != null;
    final filtered = query.isNotEmpty || _filter != _Filter.all;
    final results = !filtered
        ? all
        : all.where((item) {
            final row = widget.search(item);
            return row.text.toLowerCase().contains(query) &&
                switch (_filter) {
                  _Filter.all => true,
                  _Filter.expense => row.kind == 'expense',
                  _Filter.income => row.kind == 'income',
                  _Filter.on => row.enabled == true,
                  _Filter.off => row.enabled == false,
                };
          }).toList();

    final controls = LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 550;
        return Row(
          children: [
            Expanded(
              child: TextField(
                controller: _query,
                onChanged: (_) => _change(_filter),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: theme.colorScheme.surface,
                  hintText: narrow ? 'Поиск' : 'Название или категория',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить поиск',
                          onPressed: () {
                            _query.clear();
                            _change(_filter);
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
            PopupMenuButton<_Filter>(
              tooltip: 'Фильтр',
              position: PopupMenuPosition.under,
              offset: const Offset(0, 6),
              elevation: 3,
              color: theme.colorScheme.surface,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              constraints: const BoxConstraints(minWidth: 200, maxWidth: 280),
              icon: Badge(
                isLabelVisible: _filter != _Filter.all,
                child: const Icon(Icons.tune_rounded),
              ),
              onSelected: _change,
              itemBuilder: (_) => [
                for (final option in _Filter.values)
                  if (hasStatus ||
                      (option != _Filter.on && option != _Filter.off))
                    PopupMenuItem(
                      value: option,
                      height: 48,
                      child: Row(
                        children: [
                          Expanded(child: Text(option.label)),
                          if (_filter == option)
                            Icon(
                              Icons.check_rounded,
                              size: 20,
                              color: theme.colorScheme.primary,
                            ),
                        ],
                      ),
                    ),
              ],
            ),
            if (widget.addLabel case final label?)
              if (narrow)
                IconButton.filled(
                  tooltip: label,
                  onPressed: widget.onAdd,
                  style: IconButton.styleFrom(
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    minimumSize: const Size.square(48),
                  ),
                  icon: const Icon(Icons.add_rounded),
                )
              else
                FilledButton.icon(
                  onPressed: widget.onAdd,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(label),
                ),
          ],
        );
      },
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final pin = constraints.maxHeight > 240;
        return Column(
          children: [
            if (pin) controls,
            Expanded(
              child: MobileRefresh(
                onRefresh: widget.refresh,
                child: CustomScrollView(
                  controller: MainScrollArea.controllerOf(context),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    if (!pin) SliverToBoxAdapter(child: controls),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!filtered)
                              Text(
                                widget.description,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            if (all.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                [
                                  if (_filter != _Filter.all) _filter.label,
                                  filtered
                                      ? 'Найдено ${results.length} из ${all.length}'
                                      : 'Всего: ${all.length}',
                                ].join(' · '),
                                style: theme.textTheme.labelLarge,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (results.isEmpty)
                      SliverToBoxAdapter(
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(22),
                            child: Column(
                              children: [
                                Text(
                                  filtered ? 'Совпадений нет' : widget.empty,
                                  textAlign: TextAlign.center,
                                ),
                                if (filtered)
                                  TextButton(
                                    onPressed: () {
                                      _query.clear();
                                      _change(_Filter.all);
                                    },
                                    child: const Text('Сбросить фильтры'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      SliverList.builder(
                        itemCount: results.length,
                        itemBuilder: (_, index) => widget.tile(results[index]),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class RuleCard extends StatelessWidget {
  const RuleCard({
    required this.title,
    required this.kind,
    required this.busy,
    this.category,
    this.detail,
    this.enabled,
    this.onChanged,
    this.actions = const {},
    this.footer,
    super.key,
  });

  final String title, kind;
  final TransactionCategory? category;
  final String? detail;
  final bool busy;
  final bool? enabled;
  final ValueChanged<bool>? onChanged;
  final Map<String, VoidCallback> actions;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                if (enabled != null)
                  Switch(value: enabled!, onChanged: busy ? null : onChanged),
                if (actions.isNotEmpty)
                  PopupMenuButton<String>(
                    enabled: !busy,
                    tooltip: 'Действия: $title',
                    icon: const Icon(Icons.more_horiz_rounded),
                    onSelected: (key) => actions[key]?.call(),
                    itemBuilder: (_) => [
                      for (final label in actions.keys)
                        PopupMenuItem(value: label, child: Text(label)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (category case final cat?)
                  CategoryBadge(cat.name, kind: cat.kind, categoryId: cat.id),
                Text(
                  kind == 'income' ? 'Доход' : 'Расход',
                  style: theme.textTheme.bodySmall,
                ),
                if (enabled == false)
                  Text('Выключено', style: theme.textTheme.bodySmall),
              ],
            ),
            if (detail != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(detail!, style: theme.textTheme.bodyMedium),
              ),
            if (footer != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: footer),
          ],
        ),
      ),
    );
  }
}
