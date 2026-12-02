import '../../shared/mobile_refresh.dart';
import '../../shared/loading_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth_navigation.dart';
import '../../shared/adaptive_dialog.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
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
      builder: (_) =>
          _CategoryEditor(categories: categories, category: category),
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
      ref.invalidate(transactionCategoriesProvider);
      ref.invalidate(transactionsProvider);
      ref.invalidate(monthlyAnalyticsProvider);
      ref.invalidate(periodReportProvider);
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
    return AlertDialog(
      title: const Text('Категории'),
      content: SizedBox(
        width: 620,
        child: categories.when(
          loading: () => const SkeletonList(card: false),
          error: (_, _) => TextButton(
            onPressed: () => ref.invalidate(transactionCategoriesProvider),
            child: const Text('Не удалось загрузить. Повторить'),
          ),
          data: (items) => MobileRefresh(
            onRefresh: () => waitForRefresh([
              ref.refresh(transactionCategoriesProvider.future),
            ]),
            child: SingleChildScrollView(
              controller: ActionSheetScroll.maybeOf(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Создавайте категории для операций и бюджетов. При переименовании изменится название и у существующих операций.',
                  ),
                  const SizedBox(height: 16),
                  for (final kind in ['expense', 'income']) ...[
                    Text(
                      kind == 'expense' ? 'Расходы' : 'Доходы',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final category in items.where((c) => c.kind == kind))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(category.name),
                        subtitle: category.isInternalTransfer
                            ? const Text(
                                'Не учитывается в доходах, расходах и бюджетах',
                              )
                            : _isRequired(category)
                            ? const Text('Системная категория для импорта')
                            : null,
                        trailing: IconButton(
                          tooltip: 'Изменить ${category.name}',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: _busy || _isRequired(category)
                              ? null
                              : () => _edit(items, category),
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _edit(items),
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить категорию'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Закрыть'),
        ),
      ],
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
  const _CategoryEditor({required this.categories, this.category});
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
    _kind = widget.category?.kind ?? 'expense';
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
            decoration: const InputDecoration(labelText: 'Название'),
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
          if (widget.category != null) ...[
            const SizedBox(height: 12),
            const Text(
              'Название некоторых стандартных категорий используется при автоматической категоризации.',
            ),
          ],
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
