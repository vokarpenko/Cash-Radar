import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_navigation.dart';
import '../../app/auth_navigation.dart';
import '../../app/main_scroll_area.dart';
import '../../shared/adaptive_dialog.dart';
import '../../shared/category_badge.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/mobile_refresh.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import '../dashboard/radar_data.dart';
import '../imports/import_repository.dart';
import '../transactions/transactions_repository.dart';
import 'ai_rules_repository.dart';
import 'rule_editor.dart';
import 'rules_list.dart';
import 'rules_navigation.dart';
import 'rules_repository.dart';

class RulesScreen extends ConsumerWidget {
  const RulesScreen({super.key, this.section});
  final RulesSection? section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(authNavigationProvider);
    return ListenableBuilder(
      listenable: nav,
      builder: (_, _) => LayoutBuilder(
        builder: (_, constraints) => _Workspace(
          key: ValueKey(nav.userId),
          section: section,
          split: constraints.maxWidth >= 780,
        ),
      ),
    );
  }
}

class _Workspace extends ConsumerStatefulWidget {
  const _Workspace({
    required super.key,
    required this.section,
    required this.split,
  });
  final bool split;
  final RulesSection? section;
  @override
  ConsumerState<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends ConsumerState<_Workspace> {
  late final _nav = ref.read(authNavigationProvider);
  late final _owner = _nav.userId;
  bool _busy = false;
  bool get _active =>
      mounted && _owner != null && _owner == _nav.userId && _nav.hasSession;

  Future<void> _run(Future<void> Function() action, {bool ai = false}) async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    try {
      await action();
      if (_active) {
        if (ai) {
          ref.invalidate(aiMerchantsProvider);
        } else {
          ref.invalidate(rulesProvider);
        }
        ref.invalidate(importDetailProvider);
      }
    } catch (_) {
      if (mounted && _active) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось сохранить изменения. Проверьте данные и подключение.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  RulesRepository get _repo => ref.read(rulesRepositoryProvider);
  AiRulesRepository get _ai => ref.read(aiRulesRepositoryProvider);

  Future<void> _edit(
    List<TransactionCategory> categories, {
    CategoryRule? rule,
    MerchantAlias? alias,
    AiMerchant? merchant,
  }) async {
    final isAlias = widget.section == RulesSection.aliases;
    final input = await showAdaptiveAction<RuleInput>(
      context: context,
      builder: (_) => RuleEditor(
        alias: isAlias,
        categories: categories,
        rule: rule,
        existingAlias: alias,
        merchant: merchant,
      ),
    );
    if (!_active || input == null) return;
    if (isAlias) {
      await _run(
        () => _repo.saveAlias(
          id: alias?.id,
          kind: input.kind,
          alias: input.pattern,
          canonicalName: input.canonical,
          categoryId: input.categoryId,
        ),
      );
      return;
    }
    String? savedId;
    await _run(() async {
      savedId = await _repo.saveRule(
        id: rule?.id,
        kind: input.kind,
        matchType: input.matchType,
        pattern: input.pattern,
        categoryId: input.categoryId!,
        priority: input.priority,
      );
    });
    if (!mounted || savedId == null || !_active) return;
    if (merchant != null && rule == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Правило сохранено в разделе «Мои правила». Повторная проверка AI остаётся отключённой.',
          ),
        ),
      );
    }
    if (input.applyExisting) await _apply(savedId!);
  }

  Future<void> _confirm(
    String title,
    String detail,
    String action,
    Future<void> Function() change, {
    bool ai = false,
  }) async {
    if (_busy || !_active) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(detail)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (ok == true && _active) await _run(change, ai: ai);
  }

  Future<void> _apply(String id, {String? bank}) async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(rulesRepositoryProvider);
      final count = switch (bank) {
        'acba' => await repo.applyAcbaOwnTransfers(preview: true),
        'alfa' => await repo.applyAlfaOwnTransfers(preview: true),
        _ => await repo.applyRule(id, preview: true),
      };
      if (!mounted || _nav.userId != _owner) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Применить правило?'),
          content: Text(
            'Категория изменится у $count совпадающих операций, включая ранее изменённые вручную. Связанные переводы не изменятся.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: count == 0 ? null : () => Navigator.pop(context, true),
              child: const Text('Применить'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || _nav.userId != _owner) return;
      final changed = switch (bank) {
        'acba' => await repo.applyAcbaOwnTransfers(preview: false),
        'alfa' => await repo.applyAlfaOwnTransfers(preview: false),
        _ => await repo.applyRule(id, preview: false),
      };
      if (!mounted || _nav.userId != _owner) return;
      ref.invalidate(transactionsProvider);
      ref.invalidate(monthlyAnalyticsProvider);
      ref.invalidate(periodReportProvider);
      ref.invalidate(radarDataProvider);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Обновлено операций: $changed')));
    } catch (_) {
      if (mounted && _active) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось применить правило. Попробуйте ещё раз.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) return const SizedBox.shrink();
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final theme = Theme.of(context);
    final split = widget.split;
    final section = widget.section ?? (split ? RulesSection.manual : null);
    final showMenu = split || section == null;
    final menu = showMenu
        ? RulesNavigation(
            selected: section,
            data: ref.watch(rulesProvider).asData?.value,
            controller: split ? null : MainScrollArea.controllerOf(context),
          )
        : null;
    final detail = section == null ? null : _detail(section);
    final title = split || section == null
        ? 'Правила категорий'
        : section.title;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide) ...[
          Row(
            children: [
              IconButton(
                tooltip: split || section == null
                    ? 'Категории и правила'
                    : 'Все разделы',
                onPressed: () => context.go(
                  split || section == null ? '/settings/categories' : rulesPath,
                ),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: theme.textTheme.headlineMedium),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        Expanded(
          child: split
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 264, child: menu),
                    const SizedBox(width: 28),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            section!.title,
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 12),
                          Expanded(child: detail!),
                        ],
                      ),
                    ),
                  ],
                )
              : detail ?? menu!,
        ),
      ],
    );
  }

  Widget _load<T>(
    AsyncValue<T> value,
    VoidCallback retry,
    Widget Function(T) content,
  ) => value.when(
    skipLoadingOnRefresh: true,
    loading: () => const SingleChildScrollView(child: SkeletonList()),
    error: (_, _) => Center(
      child: TextButton.icon(
        onPressed: retry,
        icon: const Icon(Icons.refresh),
        label: const Text('Не удалось загрузить данные. Повторить'),
      ),
    ),
    data: content,
  );

  Widget _detail(RulesSection section) {
    if (section == RulesSection.transfers) {
      return _load(
        ref.watch(rulesProvider),
        () => ref.invalidate(rulesProvider),
        _transfers,
      );
    }
    return _load(
      ref.watch(transactionCategoriesProvider),
      () => ref.invalidate(transactionCategoriesProvider),
      (cats) {
        final categories = {for (final cat in cats) cat.id: cat};
        final aiList = section.aiList;
        if (aiList != null) {
          final provider = aiMerchantsProvider(aiList);
          return _load(
            ref.watch(provider),
            () => ref.invalidate(provider),
            (entries) => _aiList(aiList, entries, categories),
          );
        }
        return _load(
          ref.watch(rulesProvider),
          () => ref.invalidate(rulesProvider),
          (data) => _manual(section, data, categories),
        );
      },
    );
  }

  Future<void> _refresh() => waitForRefresh([
    ref.refresh(rulesProvider.future),
    ref.refresh(transactionCategoriesProvider.future),
  ]);

  Widget _manual(
    RulesSection section,
    RuleData data,
    Map<String, TransactionCategory> cats,
  ) {
    String name(String? id) => cats[id]?.name ?? '';
    if (section == RulesSection.aliases) {
      return RulesList<MerchantAlias>(
        description:
            'Объедините разные написания одного названия. Можно сразу назначить категорию или использовать правила для общего названия.',
        empty: 'Алиасов пока нет.',
        items: data.aliases,
        refresh: _refresh,
        addLabel: 'Добавить алиас',
        onAdd: _busy ? null : () => _edit(cats.values.toList()),
        search: (a) => (
          kind: a.kind,
          text: '${a.alias} ${a.canonicalName} ${name(a.categoryId)}',
          enabled: null,
        ),
        tile: (a) => RuleCard(
          title: '${a.alias} → ${a.canonicalName}',
          kind: a.kind,
          category: cats[a.categoryId],
          busy: _busy,
          actions: {
            'Изменить алиас': () => _edit(cats.values.toList(), alias: a),
            'Удалить алиас': () => _confirm(
              'Удалить алиас?',
              a.alias,
              'Удалить',
              () => _repo.deleteAlias(a.id),
            ),
          },
        ),
      );
    }
    if (section == RulesSection.memories) {
      return RulesList<CategoryMemory>(
        description:
            'CashRadar запомнил ваш выбор категории для этих названий. Можно забыть исправление, чтобы оно больше не влияло на новые выписки.',
        empty: 'Исправлений пока нет.',
        items: data.memories,
        refresh: _refresh,
        search: (m) => (
          kind: m.kind,
          text: '${m.merchant} ${name(m.categoryId)}',
          enabled: null,
        ),
        tile: (m) => RuleCard(
          title: m.merchant,
          kind: m.kind,
          category: cats[m.categoryId],
          busy: _busy,
          actions: {
            'Забыть исправление': () => _confirm(
              'Забыть исправление?',
              m.merchant,
              'Забыть',
              () => _repo.deleteMemory(m.id),
            ),
          },
        ),
      );
    }
    String condition(CategoryRule rule) => switch (rule.matchType) {
      'mcc' => 'Код MCC',
      'merchant_exact' => 'Точное название',
      _ => 'Название содержит',
    };
    return RulesList<CategoryRule>(
      description:
          'При импорте сначала проверяются названия, затем алиасы и коды MCC. Внутри группы выше приоритет у большего числа.',
      empty: 'Правил пока нет.',
      items: data.rules,
      refresh: _refresh,
      addLabel: 'Добавить правило',
      onAdd: _busy ? null : () => _edit(cats.values.toList()),
      search: (r) => (
        kind: r.kind,
        text: '${r.pattern} ${name(r.categoryId)} ${condition(r)}',
        enabled: r.enabled,
      ),
      tile: (r) => RuleCard(
        title: r.pattern,
        kind: r.kind,
        category: cats[r.categoryId],
        busy: _busy,
        detail: '${condition(r)} · Приоритет ${r.priority}',
        enabled: r.enabled,
        onChanged: (v) => _run(() => _repo.setRuleEnabled(r.id, v)),
        actions: {
          'Изменить правило': () => _edit(cats.values.toList(), rule: r),
          if (r.enabled) 'Применить к операциям': () => _apply(r.id),
          'Удалить правило': () => _confirm(
            'Удалить правило?',
            r.pattern,
            'Удалить',
            () => _repo.deleteRule(r.id),
          ),
        },
      ),
    );
  }

  Widget _transfers(RuleData data) {
    Widget bank(
      String title,
      String pattern,
      String label,
      String bank,
      bool enabled,
      Future<void> Function(bool) change,
    ) => Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          SwitchListTile(
            title: Text(title),
            subtitle: Text(pattern),
            value: enabled,
            onChanged: _busy ? null : (v) => _run(() => change(v)),
          ),
          if (enabled)
            TextButton.icon(
              onPressed: _busy ? null : () => _apply('', bank: bank),
              icon: const Icon(Icons.playlist_add_check),
              label: Text('Применить к прошлым операциям $label'),
            ),
        ],
      ),
    );
    return MobileRefresh(
      onRefresh: _refresh,
      child: ListView(
        controller: MainScrollArea.controllerOf(context),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const Text(
            'Выберите, какие операции банк проводит между вашими счетами. Такие переводы исключаются из доходов и расходов.',
          ),
          const SizedBox(height: 16),
          bank(
            'Свои переводы ACBA через мобильный банк',
            '«Փոխանցում հաշվին (մոբայլ բանկինգ …)»',
            'ACBA',
            'acba',
            data.acbaOwnTransfers,
            _repo.setAcbaOwnTransfers,
          ),
          bank(
            'Свои переводы Альфа-Банка',
            '«Внутрибанковский перевод между счетами»',
            'Альфа-Банка',
            'alfa',
            data.alfaOwnTransfers,
            _repo.setAlfaOwnTransfers,
          ),
        ],
      ),
    );
  }

  Future<void> _chooseCategory(
    AiMerchant item,
    Iterable<TransactionCategory> categories,
  ) async {
    final choices = categories.where((c) => c.kind == item.kind).toList();
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Выберите категорию'),
        children: [
          for (final cat in choices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, cat.id),
              child: Row(
                children: [
                  Expanded(
                    child: CategoryBadge(
                      cat.name,
                      kind: cat.kind,
                      categoryId: cat.id,
                    ),
                  ),
                  if (cat.id == item.categoryId)
                    const Icon(Icons.check_rounded),
                ],
              ),
            ),
        ],
      ),
    );
    if (id == null || id == item.categoryId || !_active) return;
    await _run(() => _ai.changeCategory(item.id, id), ai: true);
  }

  Widget _aiList(
    AiList list,
    List<AiMerchant> items,
    Map<String, TransactionCategory> cats,
  ) {
    final exactRules = <(String, String), CategoryRule>{};
    if (list == AiList.skipped) {
      final rules =
          ref.watch(rulesProvider).value?.rules ?? const <CategoryRule>[];
      for (final rule in rules) {
        if (rule.enabled && rule.matchType == 'merchant_exact') {
          exactRules.putIfAbsent((
            rule.kind,
            rule.pattern.trim().toLowerCase(),
          ), () => rule);
        }
      }
    }
    CategoryRule? existingRule(AiMerchant item) =>
        exactRules[(item.kind, item.name.trim().toLowerCase())];
    TransactionCategory? categoryFor(AiMerchant item) =>
        cats[item.categoryId ?? existingRule(item)?.categoryId];
    final (description, empty) = switch (list) {
      AiList.matches => (
        'AI подобрал категории по точному названию. Ваши правила и исправления имеют приоритет. Выключенное соответствие не применяется.',
        'Сохранённых соответствий пока нет.',
      ),
      AiList.suggestions => (
        'Проверьте выбор AI. Принятые предложения попадут в AI-соответствия для следующих импортов.',
        'Все предложения проверены.',
      ),
      AiList.skipped => (
        'AI не смог выбрать категорию и больше не проверяет эти названия. Можно ничего не делать, создать своё правило или разрешить повторную проверку при импорте.',
        'Пропущенных названий нет.',
      ),
    };
    return RulesList<AiMerchant>(
      description: description,
      empty: empty,
      items: items,
      refresh: () => waitForRefresh([
        ref.refresh(aiMerchantsProvider(list).future),
        ref.refresh(transactionCategoriesProvider.future),
      ]),
      search: (item) => (
        kind: item.kind,
        text: "${item.name} ${categoryFor(item)?.name ?? ''}",
        enabled: list == AiList.matches ? item.enabled : null,
      ),
      tile: (item) {
        final category = categoryFor(item);
        final rule = existingRule(item);
        final match = list == AiList.matches;
        final suggestion = list == AiList.suggestions;
        return RuleCard(
          title: item.name,
          kind: item.kind,
          category: category,
          busy: _busy,
          detail: suggestion && item.confidence != null
              ? 'Уверенность AI ${(item.confidence! * 100).round()}%'
              : rule != null
              ? 'Есть своё правило для точного названия'
              : null,
          enabled: match ? item.enabled : null,
          onChanged: (v) => _run(() => _ai.setEnabled(item.id, v), ai: true),
          actions: {
            if (match) ...{
              'Изменить категорию': () => _chooseCategory(item, cats.values),
              'Удалить соответствие': () => _confirm(
                'Удалить соответствие?',
                item.name,
                'Удалить',
                () => _ai.deleteMatch(item.id),
                ai: true,
              ),
            },
          },
          footer: match
              ? null
              : Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (suggestion) ...[
                      FilledButton.tonal(
                        onPressed: _busy || category == null
                            ? null
                            : () => _run(
                                () => _ai.review(item.id, accept: true),
                                ai: true,
                              ),
                        child: const Text('Принять'),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => _ai.review(item.id, accept: false),
                                ai: true,
                              ),
                        child: const Text('Отклонить'),
                      ),
                    ] else ...[
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _edit(
                                cats.values.toList(),
                                merchant: item,
                                rule: rule,
                              ),
                        child: Text(
                          rule == null ? 'Создать правило' : 'Изменить правило',
                        ),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _confirm(
                                'Разрешить повторную проверку?',
                                '«${item.name}» снова сможет попасть в список для проверки при импорте. Сейчас данные не отправляются.',
                                'Разрешить',
                                () => _ai.allowRetry(item.id),
                                ai: true,
                              ),
                        child: const Text('Разрешить повтор'),
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}
