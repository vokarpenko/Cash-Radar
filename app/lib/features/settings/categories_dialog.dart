import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth_navigation.dart';
import '../../shared/adaptive_dialog.dart';
import '../../shared/category_badge.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/mobile_refresh.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import '../dashboard/radar_data.dart';
import '../imports/import_repository.dart';
import '../transactions/transactions_repository.dart';
import 'categories_repository.dart';

class CategoriesDialog extends ConsumerStatefulWidget {
  const CategoriesDialog({super.key});

  @override
  ConsumerState<CategoriesDialog> createState() => _CategoriesDialogState();
}

class _CategoriesDialogState extends ConsumerState<CategoriesDialog> {
  late final AuthNavigation _nav;
  late final String? _owner;
  bool _busy = false;
  String _kind = 'expense';

  @override
  void initState() {
    super.initState();
    _nav = ref.read(authNavigationProvider);
    _owner = _nav.userId;
    _nav.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    if (_nav.userId == _owner && _nav.hasSession) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  void dispose() {
    _nav.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _edit(
    List<TransactionCategory> categories, [
    TransactionCategory? category,
  ]) async {
    if (_busy || _owner == null || _nav.userId != _owner) return;
    final input = await showAdaptiveAction<_CategoryInput>(
      context: context,
      singleStop: true,
      builder: (_) => _CategoryEditor(
        categories: categories,
        category: category,
        initialKind: _kind,
      ),
    );
    if (!mounted || input == null || _nav.userId != _owner) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(categoriesRepositoryProvider);
      if (category == null) {
        await repo.create(input.name, input.kind);
      } else {
        await repo.rename(category.id, input.name);
      }
      if (!mounted || _nav.userId != _owner) return;
      setState(() => _kind = input.kind);
      ref.invalidate(transactionCategoriesProvider);
      ref.invalidate(transactionsProvider);
      ref.invalidate(monthlyAnalyticsProvider);
      ref.invalidate(periodReportProvider);
      ref.invalidate(radarDataProvider);
      ref.invalidate(importDetailProvider);
    } catch (_) {
      if (mounted && _nav.userId == _owner) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось сохранить категорию. Попробуйте ещё раз.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(transactionCategoriesProvider);
    final items = categories.asData?.value;
    final sheet = ActionSheetScroll.maybeOf(context);
    final theme = Theme.of(context);
    final add = _busy || items == null ? null : () => _edit(items);
    return Dialog(
      child: SizedBox(
        width: 540,
        height: sheet == null ? 620 : double.infinity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxHeight < 300 ||
                (sheet != null && MediaQuery.sizeOf(context).height < 500);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(20, compact ? 0 : 8, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Категории',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                      ),
                      if (compact)
                        IconButton.filled(
                          tooltip: 'Добавить категорию',
                          onPressed: add,
                          icon: const Icon(Icons.add),
                        ),
                      const CloseButton(),
                    ],
                  ),
                ),
                if (!compact) _kindSelector(),
                Expanded(
                  child: categories.when(
                    loading: () => const SingleChildScrollView(
                      child: SkeletonList(card: false),
                    ),
                    error: (_, _) => Center(
                      child: TextButton(
                        onPressed: () =>
                            ref.invalidate(transactionCategoriesProvider),
                        child: const Text('Не удалось загрузить. Повторить'),
                      ),
                    ),
                    data: (all) => _list(all, sheet, compact),
                  ),
                ),
                if (!compact)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: FilledButton.icon(
                      onPressed: add,
                      icon: const Icon(Icons.add),
                      label: const Text(
                        'Добавить категорию',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _kindSelector() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
    child: SegmentedButton<String>(
      expandedInsets: EdgeInsets.zero,
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: 'expense', label: Text('Расходы')),
        ButtonSegment(value: 'income', label: Text('Доходы')),
      ],
      selected: {_kind},
      onSelectionChanged: _busy
          ? null
          : (value) => setState(() => _kind = value.single),
    ),
  );

  Widget _list(
    List<TransactionCategory> items,
    ScrollController? controller,
    bool compact,
  ) {
    final visible = items.where((item) => item.kind == _kind).toList();
    final headerCount = compact ? 1 : 0;
    final list = ListView.builder(
      key: ValueKey(_kind),
      controller: controller,
      padding: EdgeInsets.zero,
      itemCount: headerCount + (visible.isEmpty ? 1 : visible.length),
      itemBuilder: (context, index) {
        if (index < headerCount) return _kindSelector();
        if (visible.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(20),
            child: Text('Категорий пока нет', textAlign: TextAlign.center),
          );
        }
        final category = visible[index - headerCount];
        final locked = _isRequired(category);
        final edit = _busy || locked ? null : () => _edit(items, category);
        return ListTile(
          contentPadding: const EdgeInsets.only(left: 20, right: 8),
          leading: CategoryBadge.icon(
            category.name,
            kind: category.kind,
            categoryId: category.id,
          ),
          title: Text(category.name),
          subtitle: category.isInternalTransfer
              ? const Text('Не учитывается в доходах, расходах и бюджетах')
              : locked
              ? const Text('Системная категория для импорта')
              : null,
          onTap: edit,
          trailing: IconButton(
            tooltip: locked
                ? 'Системная категория'
                : 'Изменить ${category.name}',
            icon: Icon(
              locked ? Icons.lock_outline : Icons.edit_outlined,
              size: 20,
            ),
            onPressed: edit,
          ),
        );
      },
    );
    // A downward gesture at the top belongs to the draggable sheet.
    if (controller != null) return list;
    return MobileRefresh(
      onRefresh: () =>
          waitForRefresh([ref.refresh(transactionCategoriesProvider.future)]),
      child: list,
    );
  }
}

bool _isRequired(TransactionCategory c) =>
    (c.kind == 'expense' && c.name == 'Прочие расходы') ||
    (c.kind == 'income' && c.name == 'Прочие доходы');

class _CategoryInput {
  const _CategoryInput(this.name, this.kind);
  final String name, kind;
}

class _CategoryEditor extends StatefulWidget {
  const _CategoryEditor({
    required this.categories,
    required this.initialKind,
    this.category,
  });
  final String initialKind;
  final List<TransactionCategory> categories;
  final TransactionCategory? category;

  @override
  State<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<_CategoryEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late String _kind;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.category?.name ?? '');
    _kind = widget.category?.kind ?? widget.initialKind;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdaptiveFormDialog(
    title: Text(
      widget.category == null ? 'Новая категория' : 'Изменить категорию',
    ),
    width: 440,
    body: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _name,
            autofocus: true,
            maxLength: 120,
            decoration: InputDecoration(
              labelText: 'Название',
              prefixIcon: Padding(
                padding: const EdgeInsets.all(8),
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _name,
                  builder: (context, value, _) => CategoryBadge.icon(
                    value.text.trim(),
                    kind: _kind,
                    categoryId: widget.category?.id,
                    previewNew: widget.category == null,
                  ),
                ),
              ),
            ),
            validator: (value) {
              final name = (value ?? '').trim();
              if (name.isEmpty) return 'Введите название';
              if (widget.categories.any(
                (c) =>
                    c.id != widget.category?.id &&
                    c.kind == _kind &&
                    c.name.trim().toLowerCase() == name.toLowerCase(),
              )) {
                return 'Такая категория уже есть';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Тип'),
            items: const [
              DropdownMenuItem(value: 'expense', child: Text('Расход')),
              DropdownMenuItem(value: 'income', child: Text('Доход')),
            ],
            onChanged: widget.category == null
                ? (value) => setState(() => _kind = value ?? _kind)
                : null,
          ),
          const SizedBox(height: 12),
          Text(
            widget.category == null
                ? 'Цвет уже выбран. Значок подберётся по названию.'
                : 'Название изменится и в существующих операциях. Переименование может повлиять на автоматическую категоризацию.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, _CategoryInput(_name.text.trim(), _kind));
          }
        },
        child: const Text('Сохранить'),
      ),
    ],
  );
}
