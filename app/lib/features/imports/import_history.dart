import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_navigation.dart';
import '../../app/main_scroll_area.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/mobile_refresh.dart';
import '../accounts/accounts_repository.dart';
import '../accounts/bank_icon.dart';
import 'gmail_activity.dart';
import 'import_filters.dart';
import 'import_form.dart';
import 'import_panel.dart';
import 'import_repository.dart';

class ImportHistory extends ConsumerStatefulWidget {
  const ImportHistory({
    super.key,
    required this.userId,
    required this.openStatement,
  });
  final String userId;
  final ValueChanged<String> openStatement;
  @override
  ConsumerState<ImportHistory> createState() => _ImportHistoryState();
}

class _ImportHistoryState extends ConsumerState<ImportHistory> {
  final _search = TextEditingController();
  ImportFilters _filters = const ImportFilters();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(String id) {
    FocusScope.of(context).unfocus();
    widget.openStatement(id);
  }

  void _prepared(PrepareResult result) {
    _open(result.id);
    if (result.duplicate) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Этот файл уже подготовлен или импортирован. Открыт существующий импорт.',
          ),
        ),
      );
    }
  }

  Future<void> _newImport() async {
    final result = await showImportPanel<PrepareResult>(
      context,
      title: 'Новый импорт',
      child: Builder(
        builder: (context) => ImportForm(
          inPanel: true,
          onPrepared: (result) => Navigator.pop(context, result),
        ),
      ),
    );
    if (mounted && result != null) _prepared(result);
  }

  Future<void> _filter(List<AccountSummary> accounts) async {
    final result = await showImportPanel<ImportFilters>(
      context,
      title: 'Фильтры',
      child: ImportFilterForm(initial: _filters, accounts: accounts),
    );
    if (mounted && result != null) setState(() => _filters = result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mobile = MediaQuery.sizeOf(context).width < desktopBreakpoint;
    final accounts =
        ref.watch(accountsProvider).asData?.value ?? const <AccountSummary>[];
    final byId = {for (final a in accounts) a.id: a};
    final batches = ref.watch(importBatchesProvider);
    final items = batches.asData?.value;
    final query = _search.text.trim().toLowerCase();
    final searching = query.isNotEmpty || _filters.count > 0;
    final visible = items == null
        ? const <ImportBatch>[]
        : searching
        ? items
              .where((b) => _filters.matches(b, byId[b.accountId], query))
              .toList(growable: false)
        : items;
    return MobileRefresh(
      onRefresh: () => waitForRefresh([
        ref.refresh(accountsProvider.future),
        ref.refresh(importBatchesProvider.future),
        ref.refresh(gmailActivityProvider(widget.userId).future),
      ]),
      child: CustomScrollView(
        key: items == null ? null : const PageStorageKey('imports'),
        controller: MainScrollArea.controllerOf(context),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Импорт',
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
                    const ImportHelpButton(),
                  ],
                ),
                const SizedBox(height: 8),
                if (mobile)
                  FilledButton.icon(
                    onPressed: _newImport,
                    icon: const Icon(Icons.add),
                    label: const Text('Новый импорт'),
                  )
                else
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Новый импорт',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 16),
                          ImportForm(onPrepared: _prepared),
                        ],
                      ),
                    ),
                  ),
                GmailSummary(userId: widget.userId),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        mobile ? 'История' : 'История импортов',
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    if (items != null && items.isNotEmpty)
                      Text(
                        '${visible.length} из ${items.length}',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (searching || items?.isNotEmpty == true) ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: MediaQuery.sizeOf(context).width < 360
                                ? 'Поиск'
                                : 'Файл, счёт или банк',
                            prefixIcon: const Icon(Icons.search),
                            filled: true,
                            fillColor: theme.colorScheme.surface,
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Очистить поиск',
                                    onPressed: () => setState(_search.clear),
                                    icon: const Icon(Icons.close),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Badge(
                          isLabelVisible: _filters.count > 0,
                          label: Text('${_filters.count}'),
                          child: IconButton.outlined(
                            tooltip: 'Показать фильтры',
                            onPressed: () => _filter(accounts),
                            icon: const Icon(Icons.tune_rounded),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
          batches.when(
            skipLoadingOnRefresh: false,
            skipLoadingOnReload: false,
            loading: () => const SliverToBoxAdapter(child: SkeletonList()),
            error: (_, _) => SliverToBoxAdapter(
              child: TextButton(
                onPressed: () => ref.invalidate(importBatchesProvider),
                child: const Text('Не удалось загрузить историю. Повторить'),
              ),
            ),
            data: (_) => visible.isEmpty
                ? SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Column(
                        children: [
                          Text(
                            searching
                                ? 'Выписки не найдены'
                                : 'Импортов пока нет.',
                          ),
                          if (searching)
                            TextButton(
                              onPressed: () => setState(() {
                                _search.clear();
                                _filters = const ImportFilters();
                              }),
                              child: const Text('Сбросить всё'),
                            ),
                        ],
                      ),
                    ),
                  )
                : SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, i) {
                      final batch = visible[i];
                      return _HistoryTile(
                        batch: batch,
                        account: byId[batch.accountId],
                        onTap: () => _open(batch.id),
                      );
                    },
                  ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MainScrollArea.bottomSpacing(context)),
          ),
        ],
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    required this.batch,
    required this.account,
    required this.onTap,
  });
  final ImportBatch batch;
  final AccountSummary? account;
  final VoidCallback onTap;

  String _date(DateTime day, {bool year = false}) {
    const months = [
      'янв',
      'фев',
      'мар',
      'апр',
      'мая',
      'июн',
      'июл',
      'авг',
      'сен',
      'окт',
      'ноя',
      'дек',
    ];
    return '${day.day} ${months[day.month - 1]}${year || day.year != DateTime.now().year ? ' ${day.year}' : ''}';
  }

  String get _period {
    final start = DateTime.tryParse(batch.periodStart ?? '');
    final end = DateTime.tryParse(batch.periodEnd ?? '');
    if (start == null || end == null) return batch.filename;
    final format = statementFormat(batch);
    if (start == end) return '${_date(start)} · $format';
    final first = start.year == end.year && start.month == end.month
        ? '${start.day}'
        : _date(start, year: start.year != end.year);
    return '$first–${_date(end, year: start.year != end.year)} · $format';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final created = DateTime.tryParse(batch.createdAt)?.toLocal();
    final label = importStatusLabels[batch.status] ?? 'Неизвестный статус';
    final (icon, color) = switch (batch.status) {
      'ready' => (
        Icons.schedule,
        dark ? const Color(0xffffd572) : const Color(0xff855500),
      ),
      'completed' => (
        Icons.check_circle_outline,
        dark ? const Color(0xff74dfb8) : const Color(0xff087454),
      ),
      'superseded' => (Icons.history, theme.colorScheme.onSurfaceVariant),
      'invalid' => (Icons.error_outline, theme.colorScheme.error),
      'cancelled' => (
        Icons.cancel_outlined,
        theme.colorScheme.onSurfaceVariant,
      ),
      _ => (Icons.help_outline, theme.colorScheme.onSurfaceVariant),
    };
    final count = batch.confirmed
        ? 'Добавлено: ${batch.importedCount}'
        : batch.errorCount > 0
        ? 'Ошибок: ${batch.errorCount}'
        : 'Строк: ${batch.rowCount}';
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Row(
            children: [
              BankIcon(
                bankName: account?.bankName,
                isBank: account == null || isBankAccountType(account?.type),
                size: 36,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            '${account?.name ?? 'Счёт недоступен'} · ${batch.accountCurrency}',
                            style: theme.textTheme.titleMedium,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (created != null)
                            Text(
                              _date(created),
                              style: small,
                              semanticsLabel: 'Дата загрузки ${_date(created)}',
                            ),
                        ],
                      ),
                    ),
                    Text(
                      _period,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, color: color, size: 16),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                label,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: color,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Text(count, style: small),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
