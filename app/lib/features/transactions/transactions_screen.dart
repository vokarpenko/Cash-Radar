import '../../app/main_scroll_area.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/adaptive_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth_navigation.dart';
import '../../app/ledger_updates.dart';
import '../../app/tab_storage.dart';
import '../../shared/category_badge.dart';
import '../../shared/section_state.dart';
import '../../shared/mobile_refresh.dart';
import '../accounts/money.dart';
import '../accounts/accounts_repository.dart';
import '../accounts/bank_icon.dart';
import 'transaction_form.dart';
import 'category_groups.dart';
import 'pending_notifications_dialog.dart';
import 'notification_matches_repository.dart';
import '../transfers/transfers_repository.dart';
import 'transactions_repository.dart';
import 'armenian_translation.dart';

enum _TransactionAction { edit, delete, unlink }

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key, this.initialFilters = const {}});
  final Map<String, String> initialFilters;
  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionFilters {
  String search = '', type = '', account = '', category = '', currency = '';
  DateTimeRange? dates;

  _TransactionFilters();

  _TransactionFilters.fromRoute(Map<String, String> filters) {
    type = filters['type'] ?? '';
    account = filters['account'] ?? '';
    category = filters['category'] ?? '';
    final start = DateTime.tryParse(filters['from'] ?? '');
    final end = DateTime.tryParse(filters['to'] ?? '');
    if (start != null && end != null && !start.isAfter(end)) {
      dates = DateTimeRange(start: start, end: end);
    }
  }

  int get activeCount => [
    type.isNotEmpty,
    account.isNotEmpty,
    category.isNotEmpty,
    currency.isNotEmpty,
    dates != null,
  ].where((active) => active).length;

  bool get hasFilters => activeCount > 0 || search.trim().isNotEmpty;

  void clear() {
    search = type = account = category = currency = '';
    dates = null;
  }
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  late final _TransactionFilters _filters;
  late final TextEditingController _search;
  final _searchScroll = ScrollController(keepScrollOffset: false);
  final Set<String> _busy = {};
  late final AuthNavigation _navigation;
  String? _userId;
  ModalRoute<_TransactionAction>? _detailsRoute;
  ModalRoute<bool>? _confirmationRoute;

  @override
  void initState() {
    super.initState();
    _filters = widget.initialFilters.isEmpty
        ? tabControls(context, _TransactionFilters.new)
        : _TransactionFilters.fromRoute(widget.initialFilters);
    _search = TextEditingController(text: _filters.search);
    _navigation = ref.read(authNavigationProvider);
    _userId = _navigation.userId;
    _navigation.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (_userId == _navigation.userId) return;
    _userId = _navigation.userId;
    final details = _detailsRoute;
    final unlink = _confirmationRoute;
    _confirmationRoute = null;
    if (details != null) {
      _detailsRoute = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (details.isActive) details.navigator?.removeRoute(details);
      });
    }
    if (unlink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (unlink.isActive) unlink.navigator?.removeRoute(unlink);
      });
    }
    _resetFilters();
  }

  void _resetFilters() {
    _search.clear();
    setState(_filters.clear);
  }

  @override
  void dispose() {
    _navigation.removeListener(_onSessionChanged);
    _search.dispose();
    _searchScroll.dispose();
    super.dispose();
  }

  Future<void> _edit([TransactionEntry? item]) async {
    await showAdaptiveAction<bool>(
      context: context,
      builder: (_) => TransactionForm(
        transaction: item,
        initialAccountId: item == null && _filters.account.isNotEmpty
            ? _filters.account
            : null,
      ),
    );
  }

  Future<void> _delete(TransactionEntry item) async {
    final owner = ref.read(authNavigationProvider).userId;
    ModalRoute<bool>? route;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        route = _confirmationRoute = ModalRoute.of<bool>(dialogContext);
        return AlertDialog(
          title: const Text('Удалить операцию?'),
          content: const Text(
            'Операция будет удалена, а остаток счёта пересчитан. Отменить удаление нельзя.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Удалить'),
            ),
          ],
        );
      },
    );
    if (_confirmationRoute == route) _confirmationRoute = null;
    if (!mounted ||
        confirmed != true ||
        owner == null ||
        ref.read(authNavigationProvider).userId != owner) {
      return;
    }
    setState(() => _busy.add(item.id));
    try {
      await ref.read(transactionsRepositoryProvider).deleteTransaction(item.id);
      if (mounted && _userId == owner) {
        invalidateLedger(ref);
        ref.invalidate(pendingNotificationsProvider(owner));
        ref.invalidate(matchedNotificationsProvider(owner));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось удалить операцию. Повторите попытку.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  Future<void> _unlink(TransactionEntry item, String groupId) async {
    final owner = _userId;
    if (owner == null || _busy.contains(item.id)) return;
    ModalRoute<bool>? route;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        route = _confirmationRoute = ModalRoute.of<bool>(dialogContext);
        return AlertDialog(
          title: const Text('Разъединить перевод?'),
          content: const Text(
            'Операции и остатки сохранятся. Прежние категории будут восстановлены и могут изменить аналитику.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Разъединить'),
            ),
          ],
        );
      },
    );
    if (_confirmationRoute == route) _confirmationRoute = null;
    if (!mounted ||
        confirmed != true ||
        _userId != owner ||
        !_navigation.hasSession) {
      return;
    }
    setState(() => _busy.add(item.id));
    try {
      await ref.read(transfersRepositoryProvider).unlink(groupId);
      if (mounted && _userId == owner) invalidateLedger(ref);
    } catch (_) {
      if (mounted && _userId == owner) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось разъединить перевод. Повторите попытку.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  void _openNotifications() {
    final owner = _userId;
    if (owner == null) return;
    openPendingNotifications(context, ref, owner);
  }

  Future<void> _selectDates() async {
    final owner = _navigation.userId;
    final now = DateTime.now();
    final currentMonth = DateTime(now.year, now.month);
    final months = <DateTime>{};
    for (final entry
        in ref.read(transactionsProvider).asData?.value ??
            const <TransactionEntry>[]) {
      final date = DateTime.tryParse(entry.date);
      if (date == null) continue;
      final month = DateTime(date.year, date.month);
      if (!month.isAfter(currentMonth)) months.add(month);
    }
    final available = months.toList()..sort((a, b) => b.compareTo(a));
    final result = await showDialog<DateTimeRange>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Период операций'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: available.isEmpty
                ? const Text('Нет месяцев с операциями.')
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final month in available)
                        ChoiceChip(
                          label: Text(
                            MaterialLocalizations.of(
                              dialogContext,
                            ).formatMonthYear(month),
                          ),
                          selected:
                              _filters.dates?.start == month &&
                              _filters.dates?.end ==
                                  DateTime(month.year, month.month + 1, 0),
                          onSelected: (_) => Navigator.of(dialogContext).pop(
                            DateTimeRange(
                              start: month,
                              end: DateTime(month.year, month.month + 1, 0),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Отмена'),
          ),
          TextButton.icon(
            onPressed: () async {
              final custom = await showDateRangePicker(
                context: dialogContext,
                firstDate: DateTime(1900),
                lastDate: DateTime(2100, 12, 31),
                initialDateRange: _filters.dates,
              );
              if (dialogContext.mounted && custom != null) {
                Navigator.of(dialogContext).pop(custom);
              }
            },
            icon: const Icon(Icons.date_range),
            label: const Text('Другой период'),
          ),
        ],
      ),
    );
    if (mounted && _navigation.userId == owner && result != null) {
      setState(() => _filters.dates = result);
    }
  }

  String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Widget _filter(
    String label,
    String value,
    Map<String, String> choices,
    ValueChanged<String> onChanged, {
    double width = 200,
    VoidCallback? refreshSheet,
  }) {
    final selected = choices.containsKey(value) ? value : '';
    final scheme = Theme.of(context).colorScheme;
    final options = <String, String>{'': 'Все', ...choices};
    final active = selected.isNotEmpty;
    final border = BorderRadius.circular(14);
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Material(
            color: active ? scheme.primaryContainer : scheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: border,
              side: BorderSide(
                color: active ? scheme.primaryContainer : scheme.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: PopupMenuButton<String>(
              key: ValueKey('transaction-filter-$label'),
              tooltip: '',
              position: PopupMenuPosition.under,
              offset: const Offset(0, 6),
              elevation: 3,
              color: scheme.surface,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              constraints: const BoxConstraints(
                minWidth: 200,
                maxWidth: 300,
                maxHeight: 320,
              ),
              borderRadius: border,
              onSelected: (v) {
                setState(() => onChanged(v));
                refreshSheet?.call();
              },
              itemBuilder: (context) => [
                for (final entry in options.entries)
                  PopupMenuItem<String>(
                    value: entry.key,
                    height: 48,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.value,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (entry.key == selected)
                          Icon(
                            Icons.check_rounded,
                            size: 20,
                            color: scheme.primary,
                          ),
                      ],
                    ),
                  ),
              ],
              child: Semantics(
                label: '$label: ${options[selected]}',
                child: SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            options[selected]!,
                            style: TextStyle(
                              color: active
                                  ? scheme.onPrimaryContainer
                                  : scheme.onSurface,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: active
                              ? scheme.onPrimaryContainer
                              : scheme.onSurface,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final translations = ref.watch(armenianTranslationProvider);
    translations.configure(_userId);
    final transactions = ref.watch(transactionsProvider);
    final pending = ref.watch(pendingNotificationsProvider(_userId ?? ''));
    final allDescriptions = [
      ...?transactions.asData?.value.map((item) => item.description),
      ...?pending.asData?.value.map((item) => item.merchant),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) translations.addTexts(allDescriptions);
    });
    // Keep a routed account selected even if it has no entries yet.
    final accounts = <String, String>{
      if (_filters.account.isNotEmpty &&
          _filters.account == widget.initialFilters['account'])
        _filters.account:
            ref
                .watch(accountsProvider)
                .value
                ?.where((a) => a.id == _filters.account)
                .firstOrNull
                ?.name ??
            widget.initialFilters['accountName'] ??
            'Выбранный счёт',
      for (final t in transactions.asData?.value ?? const <TransactionEntry>[])
        t.accountId: t.accountName,
    };
    final pendingCount = pending.asData?.value.length ?? 0;
    final notificationLabel = pendingCount == 0 ? '' : ' ($pendingCount)';
    return MobileRefresh(
      onRefresh: () => waitForRefresh([
        ref.refresh(transactionsProvider.future),
        if (_userId != null)
          ref.refresh(pendingNotificationsProvider(_userId!).future),
      ]),
      child: CustomScrollView(
        key: transactions.asData != null && widget.initialFilters.isEmpty
            ? const PageStorageKey('transactions')
            : null,
        controller: MainScrollArea.controllerOf(context),
        slivers: [
          SliverToBoxAdapter(
            child: Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Операции',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _filters.category == categoryReviewFilter
                          ? 'Уточнить категории'
                          : accounts[_filters.account] ?? 'Все операции',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ],
                ),
                if (MediaQuery.sizeOf(context).width < 500)
                  IconButton(
                    tooltip: 'Предварительные уведомления$notificationLabel',
                    onPressed: _openNotifications,
                    icon: Badge.count(
                      count: pendingCount,
                      isLabelVisible: pendingCount > 0,
                      child: const Icon(Icons.notifications_none_outlined),
                    ),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: _openNotifications,
                    icon: const Icon(Icons.notifications_none_outlined),
                    label: Text('Уведомления$notificationLabel'),
                  ),
                if (MediaQuery.sizeOf(context).width < 500)
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.primaryContainer,
                      foregroundColor: Theme.of(
                        context,
                      ).colorScheme.onPrimaryContainer,
                    ),
                    tooltip: 'Добавить операцию',
                    onPressed: () => _edit(),
                    icon: const Icon(Icons.add),
                  )
                else
                  FilledButton.icon(
                    onPressed: () => _edit(),
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить операцию'),
                  ),
              ],
            ),
          ),
          SliverToBoxAdapter(
            child: AnimatedBuilder(
              animation: translations,
              builder: (context, _) {
                if (translations.enabled) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) translations.addTexts(allDescriptions);
                  });
                }
                return translations.failed && translations.enabled
                    ? TextButton.icon(
                        onPressed: translations.retry,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Не удалось перевести. Повторить'),
                      )
                    : const SizedBox.shrink();
              },
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ...transactions.when<List<Widget>>(
            skipLoadingOnRefresh: true,
            skipLoadingOnReload: false,
            loading: () => const [SliverToBoxAdapter(child: SkeletonList())],
            error: (e, s) => [
              SliverToBoxAdapter(
                child: SectionState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Не удалось загрузить операции',
                  message:
                      'Проверьте подключение к интернету и попробуйте ещё раз.',
                  action: OutlinedButton(
                    onPressed: () => ref.invalidate(transactionsProvider),
                    child: const Text('Повторить'),
                  ),
                ),
              ),
            ],
            data: (items) {
              final categories = <String, String>{
                if (_filters.category == categoryReviewFilter)
                  categoryReviewFilter: 'Уточнить категории',
                if (_filters.category.isNotEmpty &&
                    _filters.category == widget.initialFilters['category'] &&
                    widget.initialFilters['categoryName'] != null)
                  _filters.category: widget.initialFilters['categoryName']!,
                for (final t in items) t.categoryId: t.categoryName,
              };
              final currencies = <String, String>{
                for (final t in items) t.currency: t.currency,
              };
              final selectedAccount = accounts.containsKey(_filters.account)
                  ? _filters.account
                  : '';
              final selectedCategory = categories.containsKey(_filters.category)
                  ? _filters.category
                  : '';
              final selectedCurrency = currencies.containsKey(_filters.currency)
                  ? _filters.currency
                  : '';
              final query = _search.text.trim().toLowerCase();
              final from = _filters.dates == null
                  ? null
                  : _day(_filters.dates!.start);
              final to = _filters.dates == null
                  ? null
                  : _day(_filters.dates!.end);
              final hasFilters = _filters.hasFilters;
              final filtered = items
                  .where(
                    (t) =>
                        (_filters.type.isEmpty ||
                            (_filters.type == 'transfer'
                                ? t.isTransfer
                                : !t.isTransfer && t.type == _filters.type)) &&
                        (selectedAccount.isEmpty ||
                            t.accountId == selectedAccount) &&
                        (selectedCategory.isEmpty ||
                            (selectedCategory == categoryReviewFilter
                                ? t.needsCategoryReview
                                : t.categoryId == selectedCategory)) &&
                        (selectedCurrency.isEmpty ||
                            t.currency == selectedCurrency) &&
                        (from == null ||
                            (t.date.compareTo(from) >= 0 &&
                                t.date.compareTo(to!) <= 0)) &&
                        (query.isEmpty ||
                            '${t.merchantName ?? ''} ${t.description ?? ''} ${t.accountName} ${t.categoryName}'
                                .toLowerCase()
                                .contains(query)),
                  )
                  .toList();
              final groups = categoryGroups(filtered);
              final mobile = MediaQuery.sizeOf(context).width < 560;
              final activeCount = _filters.activeCount;
              final header = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _search,
                          scrollController: _searchScroll,
                          onChanged: (value) =>
                              setState(() => _filters.search = value),
                          decoration: InputDecoration(
                            hintText: mobile
                                ? 'Поиск операций'
                                : 'Поиск по операциям, счетам и категориям',
                            prefixIcon: const Icon(Icons.search),
                            filled: true,
                            fillColor: Theme.of(context).colorScheme.surface,
                          ),
                        ),
                      ),
                      if (mobile) ...[
                        const SizedBox(width: 10),
                        Padding(
                          padding: const EdgeInsets.only(top: 6, right: 8),
                          child: Badge(
                            isLabelVisible: activeCount > 0,
                            label: Text('$activeCount'),
                            child: IconButton.outlined(
                              tooltip: 'Показать фильтры',
                              onPressed: () => _openFilters(
                                accounts,
                                categories,
                                currencies,
                              ),
                              icon: const Icon(Icons.tune_rounded),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (!mobile) ...[
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 16,
                      children: [
                        _filter('Тип', _filters.type, {
                          'income': 'Доход',
                          'expense': 'Расход',
                          'transfer': 'Перевод',
                        }, (v) => _filters.type = v),
                        _filter(
                          'Счёт',
                          _filters.account,
                          accounts,
                          (v) => _filters.account = v,
                        ),
                        _filter(
                          'Категория',
                          _filters.category,
                          categories,
                          (v) => _filters.category = v,
                        ),
                        _filter(
                          'Валюта',
                          _filters.currency,
                          currencies,
                          (v) => _filters.currency = v,
                        ),
                        TextButton.icon(
                          style: _filters.dates == null
                              ? null
                              : TextButton.styleFrom(
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.primaryContainer,
                                  foregroundColor: Theme.of(
                                    context,
                                  ).colorScheme.onPrimaryContainer,
                                ),
                          onPressed: _selectDates,
                          icon: const Icon(Icons.date_range),
                          label: Text(
                            _filters.dates == null
                                ? 'Период'
                                : '${_day(_filters.dates!.start)} — ${_day(_filters.dates!.end)}',
                          ),
                        ),
                        if (_filters.dates != null)
                          TextButton(
                            onPressed: () =>
                                setState(() => _filters.dates = null),
                            child: const Text('Сбросить период'),
                          ),
                        TextButton(
                          style: !hasFilters
                              ? null
                              : TextButton.styleFrom(
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.primaryContainer,
                                  foregroundColor: Theme.of(
                                    context,
                                  ).colorScheme.onPrimaryContainer,
                                ),
                          onPressed: _resetFilters,
                          child: const Text('Сбросить фильтры'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text(
                    'История операций · ${filtered.length}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  if (groups.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            showCategoryGroups(context, ref, groups),
                        icon: const Icon(Icons.layers_outlined),
                        label: Text('Уточнить по продавцам · ${groups.length}'),
                      ),
                    ),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: SectionState(
                        icon: Icons.receipt_long_outlined,
                        title: items.isEmpty
                            ? 'Пока нет операций'
                            : 'Операции не найдены',
                        message: items.isEmpty
                            ? 'Добавьте первый доход или расход.'
                            : 'Измените параметры фильтра.',
                      ),
                    ),
                ],
              );
              return [
                SliverToBoxAdapter(child: header),
                SliverList.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) => _card(filtered[index]),
                ),
              ];
            },
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MainScrollArea.bottomSpacing(context)),
          ),
        ],
      ),
    );
  }

  void _openFilters(
    Map<String, String> accounts,
    Map<String, String> categories,
    Map<String, String> currencies,
  ) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          void refresh() {
            if (sheetContext.mounted) setSheetState(() {});
          }

          final scheme = Theme.of(sheetContext).colorScheme;
          final hasFilters = _filters.hasFilters;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * .85,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = (constraints.maxWidth - 12) / 2;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Фильтры',
                                style: Theme.of(
                                  sheetContext,
                                ).textTheme.titleLarge,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Закрыть',
                              onPressed: () => Navigator.pop(sheetContext),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 12,
                          runSpacing: 16,
                          children: [
                            _filter(
                              'Тип',
                              _filters.type,
                              {
                                'income': 'Доход',
                                'expense': 'Расход',
                                'transfer': 'Перевод',
                              },
                              (v) => _filters.type = v,
                              width: width,
                              refreshSheet: refresh,
                            ),
                            _filter(
                              'Счёт',
                              _filters.account,
                              accounts,
                              (v) => _filters.account = v,
                              width: width,
                              refreshSheet: refresh,
                            ),
                            _filter(
                              'Категория',
                              _filters.category,
                              categories,
                              (v) => _filters.category = v,
                              width: width,
                              refreshSheet: refresh,
                            ),
                            _filter(
                              'Валюта',
                              _filters.currency,
                              currencies,
                              (v) => _filters.currency = v,
                              width: width,
                              refreshSheet: refresh,
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'Период',
                          style: Theme.of(sheetContext).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          style: _filters.dates == null
                              ? null
                              : OutlinedButton.styleFrom(
                                  backgroundColor: scheme.primaryContainer,
                                  foregroundColor: scheme.onPrimaryContainer,
                                  side: BorderSide(
                                    color: scheme.primaryContainer,
                                  ),
                                ),
                          onPressed: () async {
                            await _selectDates();
                            refresh();
                          },
                          icon: const Icon(Icons.date_range),
                          label: Text(
                            _filters.dates == null
                                ? 'Выбрать период'
                                : '${_day(_filters.dates!.start)} — ${_day(_filters.dates!.end)}',
                          ),
                        ),
                        if (_filters.dates != null)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () {
                                setState(() => _filters.dates = null);
                                refresh();
                              },
                              child: const Text('Сбросить период'),
                            ),
                          ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          child: const Text('Показать операции'),
                        ),
                        const SizedBox(height: 4),
                        TextButton(
                          style: hasFilters
                              ? TextButton.styleFrom(
                                  backgroundColor: scheme.primaryContainer,
                                  foregroundColor: scheme.onPrimaryContainer,
                                )
                              : null,
                          onPressed: hasFilters
                              ? () {
                                  _resetFilters();
                                  refresh();
                                }
                              : null,
                          child: const Text('Сбросить фильтры'),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  String _description(TransactionEntry item) {
    if (item.description?.isNotEmpty == true) return item.description!;
    if (item.isTransfer) return 'Внутренний перевод';
    return item.type == 'income' ? 'Доход' : 'Расход';
  }

  String _amountLabel(TransactionEntry item, String amount, String currency) {
    final sign = item.type == 'income' ? '+' : '−';
    return '$sign${Money.formatStored(amount)} $currency';
  }

  Widget _card(TransactionEntry item) {
    final theme = Theme.of(context);
    final amount = Text(
      _amountLabel(item, item.amount, item.currency),
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => _showDetails(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final textScale =
                        MediaQuery.textScalerOf(context).scale(16) / 16;
                    final inlineAmount =
                        constraints.maxWidth >= 460 * textScale;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TranslatedOperationTitle(
                                key: ValueKey(item.id),
                                original: _description(item),
                                maxLines: 2,
                                style: theme.textTheme.titleMedium,
                                trailingWhenUntranslated: Icon(
                                  Icons.chevron_right_rounded,
                                  size: 20,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              if (!inlineAmount) ...[
                                const SizedBox(height: 2),
                                amount,
                              ],
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 10,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  CategoryBadge(
                                    item.categoryName,
                                    kind: item.type,
                                    categoryId: item.categoryId,
                                  ),
                                  Tooltip(
                                    message: item.accountName,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: constraints.maxWidth < 220
                                            ? constraints.maxWidth
                                            : 220,
                                      ),
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: theme
                                              .colorScheme
                                              .surfaceContainerHighest,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Consumer(
                                                builder: (context, ref, _) {
                                                  final accounts =
                                                      ref
                                                          .watch(
                                                            accountsProvider,
                                                          )
                                                          .asData
                                                          ?.value ??
                                                      const <AccountSummary>[];
                                                  final account = accounts
                                                      .where(
                                                        (a) =>
                                                            a.id ==
                                                            item.accountId,
                                                      )
                                                      .firstOrNull;
                                                  return BankIcon(
                                                    bankName: account?.bankName,
                                                    isBank: isBankAccountType(
                                                      account?.type,
                                                    ),
                                                    size: 14,
                                                  );
                                                },
                                              ),
                                              const SizedBox(width: 5),
                                              Flexible(
                                                child: Text(
                                                  '${item.accountName}${item.accountActive ? '' : ' · архив'}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme
                                                      .labelMedium
                                                      ?.copyWith(
                                                        color: theme
                                                            .colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    item.date,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (inlineAmount) ...[
                          const SizedBox(width: 16),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth * .40,
                            ),
                            child: amount,
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showDetails(TransactionEntry item) async {
    final owner = _userId;
    if (owner == null) return;
    final canEdit = !_busy.contains(item.id) && item.canEdit;
    final groupId = item.transferGroupId ?? item.transferFeeGroupId;
    final related = groupId == null
        ? <TransactionEntry>[]
        : (ref.read(transactionsProvider).asData?.value ?? <TransactionEntry>[])
              .where(
                (other) =>
                    other.id != item.id && other.transferGroupId == groupId,
              )
              .toList();

    ModalRoute<_TransactionAction>? route;
    final action = await showAdaptiveAction<_TransactionAction>(
      context: context,
      initialSize: .52,
      builder: (dialogContext) {
        route = _detailsRoute = ModalRoute.of<_TransactionAction>(
          dialogContext,
        );
        final theme = Theme.of(dialogContext);
        return AdaptiveFormDialog(
          title: Row(
            children: [
              const Expanded(child: Text('Детали операции')),
              IconButton(
                tooltip: 'Закрыть',
                onPressed: () => Navigator.pop(dialogContext),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          width: 460,
          pinActionsToBottom: true,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              TranslatedOperationTitle(
                original: _description(item),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                _amountLabel(item, item.amount, item.currency),
                style: theme.textTheme.titleLarge,
              ),
              if (item.currency != item.accountCurrency)
                Text(
                  'По счёту: ${_amountLabel(item, item.accountAmount, item.accountCurrency)}',
                ),
              const SizedBox(height: 12),
              CategoryBadge(
                item.categoryName,
                kind: item.type,
                categoryId: item.categoryId,
              ),
              const SizedBox(height: 8),
              Text(
                '${item.date} · ${item.accountName}${item.accountActive ? '' : ' · архив'}',
              ),
              if (item.postingDate != null)
                Text(
                  'Дата проводки: ${item.postingDate} · код: ${item.bankOperationCode ?? '—'}',
                ),
              if (!item.originalAmountKnown)
                const Text(
                  'Сумма по счёту; сумма и валюта покупки в выписке не указаны.',
                ),
              if (item.isTransfer)
                const Text('Внутренний перевод · не доход и не расход'),
              if (item.transferFeeGroupId != null)
                const Text('Комиссия перевода · расход'),
              for (final other in related) ...[
                const SizedBox(height: 8),
                Text(
                  '${other.type == 'income' ? 'Зачисление' : 'Списание'}: ${other.accountName} · ${Money.formatStored(other.accountAmount)} ${other.accountCurrency} · ${other.date}',
                ),
              ],
            ],
          ),
          actions: [
            Builder(
              builder: (context) {
                final width = (MediaQuery.sizeOf(context).width - 48).clamp(
                  0.0,
                  412.0,
                );
                final columns =
                    width >= 300 * MediaQuery.textScalerOf(context).scale(1)
                    ? 2
                    : 1;
                final buttonWidth = columns == 1 ? width : (width - 12) / 2;
                return SizedBox(
                  width: width,
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      if (canEdit) ...[
                        SizedBox(
                          width: buttonWidth,
                          child: FilledButton.tonalIcon(
                            onPressed: () => Navigator.pop(
                              dialogContext,
                              _TransactionAction.edit,
                            ),
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            label: const Text('Изменить'),
                          ),
                        ),
                        SizedBox(
                          width: buttonWidth,
                          child: OutlinedButton.icon(
                            onPressed: () => Navigator.pop(
                              dialogContext,
                              _TransactionAction.delete,
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: theme.colorScheme.error,
                            ),
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: const Text('Удалить'),
                          ),
                        ),
                      ],
                      if (groupId != null && !_busy.contains(item.id))
                        SizedBox(
                          width: canEdit ? buttonWidth : width,
                          child: OutlinedButton.icon(
                            onPressed: () => Navigator.pop(
                              dialogContext,
                              _TransactionAction.unlink,
                            ),
                            icon: const Icon(Icons.link_off, size: 18),
                            label: const Text('Разъединить'),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        );
      },
    );
    if (_detailsRoute == route) _detailsRoute = null;
    if (!mounted || _userId != owner) return;
    switch (action) {
      case _TransactionAction.edit:
        await _edit(item);
      case _TransactionAction.delete:
        await _delete(item);
      case _TransactionAction.unlink:
        if (groupId != null) await _unlink(item, groupId);
      case null:
        break;
    }
  }
}
