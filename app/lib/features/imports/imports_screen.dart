import '../../app/app_navigation.dart';
import '../../app/main_scroll_area.dart';
import '../../shared/mobile_refresh.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/category_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/auth_navigation.dart';
import '../../app/ledger_updates.dart';
import '../accounts/accounts_repository.dart';
import '../accounts/money.dart';
import '../categorization/ai_panel.dart';
import '../transactions/transactions_repository.dart';
import 'import_history.dart';
import 'import_repository.dart';

class ImportsScreen extends ConsumerStatefulWidget {
  const ImportsScreen({super.key, this.batchId});
  final String? batchId;

  @override
  ConsumerState<ImportsScreen> createState() => _ImportsScreenState();
}

class _ImportsScreenState extends ConsumerState<ImportsScreen> {
  late final AuthNavigation _navigation;
  String? _userId;
  static const _rowsPerPage = 20;
  final _previewAnchor = GlobalKey();
  final _rowsAnchor = GlobalKey();
  int _previewPage = 0;
  StatementOutcome? _filter;
  // A deliberate "All rows" selection also has a null filter.
  bool _filterChosen = false;
  final _actionsAnchor = GlobalKey();
  final _editedCategories = <String, String>{};
  bool _busy = false;
  int _sessionVersion = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _navigation = ref.read(authNavigationProvider);
    _userId = _navigation.userId;
    _navigation.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (_userId == _navigation.userId) return;
    _userId = _navigation.userId;
    _sessionVersion++;
    setState(() {
      _editedCategories.clear();
      _previewPage = 0;
      _filter = null;
      _filterChosen = false;
      _error = null;
      _busy = false;
    });
  }

  @override
  void dispose() {
    _navigation.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _scrollTo(GlobalKey anchor) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = anchor.currentContext;
      if (mounted && target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 180),
        );
      }
    });
  }

  void _openStatement(String id) {
    ref.invalidate(importDetailProvider(id));
    final location = '/imports/${Uri.encodeComponent(id)}';
    context.go(location);
  }

  Future<void> _repeatImport(ImportBatch batch) async {
    final owner = _navigation.userId;
    final version = _sessionVersion;
    if (owner == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Подготовить выписку повторно?'),
        content: const Text(
          'Создадим новый предпросмотр из сохранённой выписки. Существующие операции останутся на месте, возможные совпадения нужно будет проверить перед подтверждением.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Подготовить повторно'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _sessionVersion != version ||
        _navigation.userId != owner) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await ref.read(importsRepositoryProvider).repeat(batch.id);
      if (!mounted ||
          _sessionVersion != version ||
          _navigation.userId != owner) {
        return;
      }
      ref.invalidate(importBatchesProvider);
      _openStatement(id);
    } catch (_) {
      if (mounted &&
          _sessionVersion == version &&
          _navigation.userId == owner) {
        setState(
          () => _error =
              'Не удалось подготовить повторный импорт. Проверьте счёт и попробуйте снова.',
        );
      }
    } finally {
      if (mounted && _sessionVersion == version) setState(() => _busy = false);
    }
  }

  Future<void> _chooseCategory(ImportRow row) async {
    final owner = _navigation.userId;
    final version = _sessionVersion;
    if (row.id == null || owner == null || _busy) return;
    final category = await showDialog<TransactionCategory>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выберите категорию'),
        content: SizedBox(
          width: 400,
          child: Consumer(
            builder: (context, ref, _) {
              return ref
                  .watch(transactionCategoriesProvider)
                  .when(
                    loading: () => const SkeletonList(card: false),
                    error: (_, _) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Не удалось загрузить категории.'),
                        TextButton(
                          onPressed: () =>
                              ref.invalidate(transactionCategoriesProvider),
                          child: const Text('Повторить'),
                        ),
                      ],
                    ),
                    data: (categories) {
                      final matching = categories
                          .where((c) => c.kind == row.type)
                          .toList();
                      if (matching.isEmpty) {
                        return const Text('Нет доступных категорий.');
                      }
                      return SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final category in matching)
                              ListTile(
                                title: Text(category.name),
                                onTap: () => Navigator.pop(context, category),
                              ),
                          ],
                        ),
                      );
                    },
                  );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
        ],
      ),
    );
    if (category == null ||
        !mounted ||
        version != _sessionVersion ||
        owner != _navigation.userId) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(importsRepositoryProvider)
          .setItemCategory(row.id!, category.id);
      if (mounted &&
          version == _sessionVersion &&
          owner == _navigation.userId) {
        setState(() => _editedCategories[row.id!] = category.name);
      }
    } catch (_) {
      if (mounted &&
          version == _sessionVersion &&
          owner == _navigation.userId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось сохранить категорию. Попробуйте ещё раз.',
            ),
          ),
        );
      }
    } finally {
      if (mounted && version == _sessionVersion) setState(() => _busy = false);
    }
  }

  Future<void> _resolve(
    ImportRow row,
    String decision,
    String batchId, {
    required bool guided,
  }) async {
    final version = _sessionVersion;
    final owner = _navigation.userId;
    if (row.id == null || owner == null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(importsRepositoryProvider)
          .resolveDuplicate(row.id!, decision);
      if (mounted &&
          version == _sessionVersion &&
          owner == _navigation.userId) {
        if (guided) {
          setState(() {
            _filterChosen = true;
            _filter = StatementOutcome.review;
            _previewPage = 0;
          });
        }
        final provider = importDetailProvider(batchId);
        ref.invalidate(provider);
        if (guided) {
          // Wait for the new rows, keeping the existing preview during the request.
          try {
            await ref.read(provider.future);
          } catch (_) {
            return; // The detail error widget offers a retry.
          }
          if (mounted &&
              version == _sessionVersion &&
              _filter == StatementOutcome.review) {
            _scrollTo(_rowsAnchor);
          }
        }
      }
    } catch (_) {
      if (mounted &&
          version == _sessionVersion &&
          owner == _navigation.userId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось сохранить решение. Обновите предпросмотр.',
            ),
          ),
        );
        ref.invalidate(importDetailProvider(batchId));
      }
    } finally {
      if (mounted && version == _sessionVersion) setState(() => _busy = false);
    }
  }

  Future<void> _apply(
    ImportBatch batch, {
    required bool cancel,
    int skipped = 0,
    int existing = 0,
    int fees = 0,
  }) async {
    final owner = _navigation.userId;
    final version = _sessionVersion;
    if (owner == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(cancel ? 'Отменить подготовку?' : 'Подтвердить импорт?'),
        content: Text(
          cancel
              ? 'Подготовленные строки будут удалены. Оригинал останется в закрытом хранилище.'
              : 'Будет добавлено операций: ${batch.rowCount - skipped - existing + fees}, из них комиссий: $fees. Уже есть в операциях: $existing. Пропущено строк: $skipped.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Назад'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(cancel ? 'Отменить подготовку' : 'Подтвердить'),
          ),
        ],
      ),
    );
    if (!mounted ||
        approved != true ||
        _sessionVersion != version ||
        _navigation.userId != owner) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(importsRepositoryProvider);
      if (cancel) {
        await repo.cancel(batch.id);
      } else {
        await repo.confirm(batch.id);
      }
      if (!mounted ||
          _sessionVersion != version ||
          _navigation.userId != owner) {
        return;
      }
      ref.invalidate(importBatchesProvider);
      ref.invalidate(importDetailProvider(batch.id));
      if (!cancel) {
        invalidateLedger(ref);
        setState(() {
          _filter = null;
          _filterChosen = false;
          _previewPage = 0;
          _editedCategories.clear();
        });
      }
      _scrollTo(_previewAnchor);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cancel ? 'Подготовка отменена.' : 'Импорт подтверждён.',
          ),
        ),
      );
    } on ImportProblem catch (e) {
      if (mounted &&
          _sessionVersion == version &&
          _navigation.userId == owner) {
        setState(() => _error = e.message);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
        ref.invalidate(importBatchesProvider);
        ref.invalidate(importDetailProvider(batch.id));
      }
    } catch (_) {
      if (mounted &&
          _sessionVersion == version &&
          _navigation.userId == owner) {
        setState(
          () => _error =
              'Не удалось изменить импорт. Проверьте состояние счёта и попробуйте снова.',
        );
        ref.invalidate(importBatchesProvider);
        ref.invalidate(importDetailProvider(batch.id));
      }
    } finally {
      if (mounted && _sessionVersion == version) setState(() => _busy = false);
    }
  }

  String _status(String status) => switch (status) {
    'ready' => 'Готов к подтверждению',
    'invalid' => 'Ошибки в файле',
    'completed' => 'Импортирован',
    'superseded' => 'Импортирован · подготовлен повторно',
    'cancelled' => 'Отменён',
    _ => 'Неизвестный статус',
  };

  @override
  Widget build(BuildContext context) {
    final batchId = widget.batchId;
    if (batchId != null) {
      return SelectionArea(
        child: MobileRefresh(
          onRefresh: () async {
            if (_busy) return;
            await waitForRefresh([
              ref.refresh(accountsProvider.future),
              ref.refresh(importDetailProvider(batchId).future),
            ]);
          },
          child: SingleChildScrollView(
            controller: MainScrollArea.controllerOf(context),
            padding: const EdgeInsets.only(bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (MediaQuery.sizeOf(context).width >= desktopBreakpoint)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Назад',
                          onPressed: () => context.go('/imports'),
                          icon: const Icon(Icons.arrow_back),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Сверка выписки',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                SizedBox(key: _previewAnchor),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                _detail(batchId),
              ],
            ),
          ),
        ),
      );
    }
    return ImportHistory(
      key: ValueKey(_userId),
      userId: _userId ?? '',
      openStatement: _openStatement,
    );
  }

  void _changePreviewPage(int page) {
    setState(() => _previewPage = page);
    _scrollTo(_rowsAnchor);
  }

  Widget _previewPager(int page, int pageCount) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      IconButton(
        tooltip: 'Предыдущая страница выписки',
        onPressed: page > 0 ? () => _changePreviewPage(page - 1) : null,
        icon: const Icon(Icons.chevron_left),
      ),
      Text('${page + 1} из $pageCount'),
      IconButton(
        tooltip: 'Следующая страница выписки',
        onPressed: page + 1 < pageCount
            ? () => _changePreviewPage(page + 1)
            : null,
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );

  Widget _detail(String id) {
    final detail = ref.watch(importDetailProvider(id));
    final accounts = ref.watch(accountsProvider);
    final detailBusy = _busy || detail.isLoading;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: detail.when(
          skipLoadingOnRefresh: true,
          skipLoadingOnReload: false,
          loading: () => const SkeletonList(count: 2, card: false),
          error: (e, s) => TextButton(
            onPressed: () => ref.invalidate(importDetailProvider(id)),
            child: const Text('Не удалось загрузить сверку. Повторить'),
          ),
          data: (data) {
            final batch = data.batch;
            final account = accounts.asData?.value
                .where((a) => a.id == batch.accountId)
                .firstOrNull;
            final accountAvailable =
                account != null &&
                account.isActive &&
                account.currency == batch.accountCurrency;
            final groups = <StatementOutcome, List<ImportRow>>{};
            for (final row in data.rows) {
              final outcome = data.outcome(row);
              if (outcome != null) (groups[outcome] ??= []).add(row);
            }
            final canConfirm =
                accountAvailable &&
                !groups.containsKey(StatementOutcome.review);
            final pending = groups[StatementOutcome.review]?.length ?? 0;
            final filter = switch (batch.status) {
              'ready' when !_filterChosen && pending > 0 =>
                StatementOutcome.review,
              'ready' => _filter,
              _ when batch.confirmed && data.matches != null => _filter,
              _ => null,
            };
            void resolve(ImportRow row, String decision) {
              _resolve(
                row,
                decision,
                batch.id,
                guided:
                    filter == StatementOutcome.review && data.rows.length > 1,
              );
            }

            final rows = filter == null
                ? data.rows
                : groups[filter] ?? const <ImportRow>[];
            final pageCount = rows.isEmpty
                ? 1
                : (rows.length + _rowsPerPage - 1) ~/ _rowsPerPage;
            final page = _previewPage.clamp(0, pageCount - 1);
            final firstRow = page * _rowsPerPage;
            final visibleRows = rows.skip(firstRow).take(_rowsPerPage).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    batch.confirmed ? 'Итоги импорта' : 'Предпросмотр выписки',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  batch.filename,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ImportTag(
                      label: _status(batch.status),
                      icon: Icons.fact_check_outlined,
                    ),
                    _ImportTag(
                      label: account == null
                          ? 'Счёт недоступен'
                          : '${account.name} · ${batch.accountCurrency}',
                      icon: Icons.account_balance_wallet_outlined,
                    ),
                    if (batch.periodStart != null && batch.periodEnd != null)
                      _ImportTag(
                        label: '${batch.periodStart} — ${batch.periodEnd}',
                        icon: Icons.date_range_outlined,
                      ),
                    _ImportTag(
                      label: switch (batch.format) {
                        'ameria_xlsx_v1' => 'Ameria XLSX',
                        'ameria_account_xlsx_v1' => 'Ameria · счёт XLSX',
                        'acba_xlsx_v1' => 'ACBA XLSX',
                        'acba_account_xlsx_v1' => 'ACBA · счёт XLSX',
                        'alfa_xlsx_v1' => 'Альфа-Банк XLSX',
                        'alfa_pdf_v1' => 'Альфа-Банк PDF',
                        'sber_pdf_v1' => 'Сбербанк PDF',
                        'raiffeisen_csv_v1' => 'Райффайзенбанк CSV',
                        _ => 'CashRadar CSV',
                      },
                      icon: Icons.description_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (batch.status == 'ready' && !accountAvailable)
                  const Text(
                    'Подтверждение недоступно: счёт архивирован, недоступен или его валюта изменилась.',
                  ),
                if (batch.status == 'ready' && data.rows.length > 1)
                  if (pending > 0)
                    TextButton.icon(
                      icon: const Icon(Icons.fact_check_outlined),
                      onPressed: detailBusy
                          ? null
                          : () {
                              setState(() {
                                _filterChosen = true;
                                _filter = StatementOutcome.review;
                                _previewPage = 0;
                              });
                              _scrollTo(_rowsAnchor);
                            },
                      label: Text(
                        'Проверить совпадения · $pending из ${data.rows.length}',
                      ),
                    )
                  else if (canConfirm)
                    TextButton.icon(
                      icon: const Icon(Icons.arrow_downward_rounded),
                      onPressed: detailBusy
                          ? null
                          : () => _scrollTo(_actionsAnchor),
                      label: const Text('К подтверждению'),
                    ),
                if (batch.confirmed)
                  Text(
                    'Добавлено операций с учётом комиссий: ${batch.importedCount}',
                  ),
                if (batch.confirmed && data.matches == null)
                  const Text(
                    'Сведения о совпадениях появятся после обновления сервера.',
                  ),
                if (batch.status == 'invalid')
                  Text(
                    'Строк: ${batch.rowCount} · Ошибок: ${batch.errorCount}',
                  ),
                if (batch.format == 'raiffeisen_csv_v1' &&
                    batch.status == 'ready' &&
                    groups[StatementOutcome.skipped]?.isNotEmpty == true)
                  const Text(
                    'Дубли за тот же день с той же суммой и разницей до 6 часов включительно пропускаются автоматически. В разделе «Пропущены» можно вернуть строку в импорт.',
                  ),
                if (batch.format == 'alfa_xlsx_v1')
                  const Text(
                    'Показана сумма по счёту. Сумма и валюта покупки в этой выписке отдельно не указаны.',
                  ),
                if (batch.status == 'invalid')
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Исправьте файл или настройки счёта и загрузите его снова. Частичный импорт не выполняется.',
                    ),
                  ),
                for (final issue in batch.errors)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Строка ${issue.row}: ${issue.message}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (batch.errorCount > batch.errors.length)
                  Text(
                    'Показаны первые ${batch.errors.length} ошибок из ${batch.errorCount}.',
                  ),
                if ((batch.status == 'ready' || batch.status == 'completed') &&
                    (batch.format == 'ameria_xlsx_v1' ||
                        batch.format == 'acba_xlsx_v1' ||
                        batch.format == 'raiffeisen_csv_v1'))
                  AiImportPanel(
                    key: ValueKey(batch.id),
                    batchId: batch.id,
                    completed: batch.status == 'completed',
                    preselect: batch.format != 'raiffeisen_csv_v1',
                  ),
                if (data.rows.isNotEmpty) ...[
                  SizedBox(key: _rowsAnchor, height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final group in [null, ...StatementOutcome.values])
                        if (group == null ||
                            groups.containsKey(group) ||
                            group == filter)
                          ChoiceChip(
                            label: Text(
                              '${_filterLabel(group)} (${group == null ? data.rows.length : groups[group]?.length ?? 0})',
                            ),
                            selected: filter == group,
                            onSelected: (selected) => setState(() {
                              _filterChosen = true;
                              _filter = selected ? group : null;
                              _previewPage = 0;
                            }),
                          ),
                    ],
                  ),
                  if (pageCount > 1) ...[
                    Text(
                      'Строки ${firstRow + 1}–${firstRow + visibleRows.length} из ${rows.length}',
                    ),
                    _previewPager(page, pageCount),
                  ],
                  if (rows.isEmpty)
                    Text(
                      filter == StatementOutcome.review
                          ? 'Все совпадения проверены.'
                          : 'В этой группе нет строк.',
                    ),
                  const SizedBox(height: 8),
                ],
                for (final row in visibleRows)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: data.outcome(row) == StatementOutcome.review
                            ? Theme.of(
                                context,
                              ).colorScheme.error.withValues(alpha: 0.45)
                            : Theme.of(context).colorScheme.outlineVariant
                                  .withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${row.type == 'income' ? '+' : '−'}${Money.formatStored(row.amount)} ${row.currency}',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: row.type == 'income'
                                        ? Theme.of(context).colorScheme.primary
                                        : Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                  ),
                            ),
                            if (batch.status == 'ready' && row.id != null)
                              Semantics(
                                button: true,
                                label:
                                    'Изменить категорию: ${_editedCategories[row.id] ?? row.category}',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: detailBusy
                                      ? null
                                      : () => _chooseCategory(row),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: CategoryBadge(
                                          _editedCategories[row.id] ??
                                              row.category,
                                          kind: row.type,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.edit_outlined,
                                        size: 15,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            else
                              CategoryBadge(row.category, kind: row.type),
                            Text(
                              row.date,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          row.description?.isNotEmpty == true
                              ? row.description!
                              : (row.type == 'income' ? 'Доход' : 'Расход'),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Строка ${row.rowNumber}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                        if (batch.confirmed && data.matches != null)
                          _StatementResult(
                            row: row,
                            match: data.matches![row.id],
                          ),
                        if (row.currency != batch.accountCurrency)
                          Text(
                            'По счёту: ${Money.formatStored(row.accountAmount)} ${batch.accountCurrency}',
                          ),
                        if (row.postingDate != null)
                          Text(
                            'Дата проводки: ${row.postingDate} · код: ${row.bankOperationCode ?? '—'}${row.mcc == null ? '' : ' · MCC: ${row.mcc}'}',
                          ),
                        if (row.categorizationSource != null ||
                            _editedCategories.containsKey(row.id))
                          Text(
                            'Категория: ${switch (_editedCategories.containsKey(row.id) ? 'manual' : row.categorizationSource) {
                              'rule' => 'автоматически по вашему правилу · запрос к Gemini не нужен',
                              'alias' => 'алиас',
                              'mcc' => 'MCC',
                              'bank' => 'по категории Альфа-Банка',
                              'delivery' => 'автоматически: сервис доставки еды',
                              'history' => 'предыдущее исправление',
                              'ai' => 'автоматически по сохранённому AI-правилу · запрос к Gemini не нужен',
                              'fallback' => 'по умолчанию',
                              _ => 'вручную',
                            }}',
                          ),

                        if (batch.status == 'ready' &&
                            (row.hasCandidates ||
                                row.duplicateDecision != null)) ...[
                          Text(_previewDecision(row)),
                          for (final candidate in row.candidates)
                            Text(
                              candidate.type == 'notification'
                                  ? 'В уведомлениях: ${candidate.date} · ${candidate.description ?? ''}'
                                  : candidate.type == 'file'
                                  ? 'В этом файле: строка ${candidate.rowNumber} · ${candidate.date} · ${candidate.description ?? ''}'
                                  : 'В операциях: ${candidate.date} · ${candidate.description ?? ''} · ${candidate.source == 'manual'
                                        ? 'вручную'
                                        : candidate.source == 'notification'
                                        ? 'из уведомления'
                                        : 'выписка'}',
                            ),
                          if ((row.candidateCount ?? 0) > row.candidates.length)
                            Text(
                              'Показано ${row.candidates.length} из ${row.candidateCount} возможных совпадений.',
                            ),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (row.hasCandidates) ...[
                                TextButton(
                                  onPressed: detailBusy
                                      ? null
                                      : () => resolve(row, 'skip'),
                                  child: const Text('Пропустить строку'),
                                ),
                                TextButton(
                                  onPressed: detailBusy
                                      ? null
                                      : () => resolve(row, 'keep'),
                                  child: const Text('Импортировать строку'),
                                ),
                              ] else
                                TextButton(
                                  onPressed: detailBusy
                                      ? null
                                      : () => resolve(row, 'clear'),
                                  child: const Text('Сбросить решение'),
                                ),
                            ],
                          ),
                        ],
                        if (row.commissionAmount != null &&
                            row.duplicateDecision != 'skip')
                          Text(
                            'Комиссия: −${Money.formatStored(row.commissionAmount!)} ${batch.accountCurrency} · отдельная операция',
                          ),
                      ],
                    ),
                  ),
                if (pageCount > 1) _previewPager(page, pageCount),
                if (batch.status == 'ready' && accountAvailable && !canConfirm)
                  const Text(
                    'Для подтверждения проверьте решения по возможным совпадениям.',
                  ),
                SizedBox(key: _actionsAnchor, height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (batch.status == 'completed')
                      OutlinedButton.icon(
                        onPressed: detailBusy
                            ? null
                            : () => _repeatImport(batch),
                        icon: const Icon(Icons.replay),
                        label: const Text('Подготовить повторно'),
                      ),
                    if (batch.status == 'ready')
                      FilledButton(
                        onPressed: detailBusy || !canConfirm
                            ? null
                            : () => _apply(
                                batch,
                                cancel: false,
                                skipped:
                                    groups[StatementOutcome.skipped]?.length ??
                                    0,
                                existing: data.rows
                                    .where(
                                      (row) =>
                                          row.automaticNotificationMatch ==
                                          'transaction',
                                    )
                                    .length,
                                fees: data.rows
                                    .where(
                                      (row) =>
                                          row.duplicateDecision != 'skip' &&
                                          row.commissionAmount != null,
                                    )
                                    .length,
                              ),
                        child: const Text('Подтвердить импорт'),
                      ),
                    if (batch.status == 'ready' || batch.status == 'invalid')
                      TextButton(
                        onPressed: detailBusy
                            ? null
                            : () => _apply(batch, cancel: true),
                        child: const Text('Отменить подготовку'),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ImportTag extends StatelessWidget {
  const _ImportTag({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: colors.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(label, style: Theme.of(context).textTheme.labelMedium),
          ),
        ],
      ),
    );
  }
}

String _previewDecision(ImportRow row) {
  if (row.needsReview) return 'Возможное совпадение — проверьте строку';
  return switch (row.automaticNotificationMatch) {
    'transaction' => 'Операция из уведомления уже есть. Дубль не появится.',
    'notification' => 'Новая операция свяжется с уведомлением.',
    _ =>
      row.duplicateDecision == 'skip'
          ? 'Решение: пропустить'
          : 'Решение: импортировать',
  };
}

String _filterLabel(StatementOutcome? group) => switch (group) {
  null => 'Все строки',
  StatementOutcome.review => 'Требуют проверки',
  StatementOutcome.matched => 'Совпали с уведомлениями',
  StatementOutcome.added => 'Новые',
  StatementOutcome.skipped => 'Пропущены',
};

class _StatementResult extends StatelessWidget {
  const _StatementResult({required this.row, required this.match});

  final ImportRow row;
  final StatementMatch? match;

  @override
  Widget build(BuildContext context) {
    final label = switch (match?.type) {
      'transaction' => 'Совпадение с существующей операцией из уведомления',
      'notification' => 'Добавлена операция и связана с уведомлением',
      _ when row.duplicateDecision == 'skip' => 'Дубль пропущен',
      _ when row.duplicateDecision == 'keep' => 'Добавлена по вашему решению',
      _ => 'Добавлена новая операция',
    };
    final description = match?.description;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          if (description != null && description.isNotEmpty)
            Text(
              match?.type == 'transaction'
                  ? 'В операции: $description'
                  : 'В уведомлении: $description',
            ),
        ],
      ),
    );
  }
}
