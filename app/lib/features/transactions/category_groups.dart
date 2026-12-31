import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth_navigation.dart';
import '../../app/ledger_updates.dart';
import '../../shared/adaptive_dialog.dart';
import '../accounts/money.dart';
import '../categorization/rules_repository.dart';
import 'transactions_repository.dart';

String _name(TransactionEntry e) {
  final merchant = e.merchantName?.trim() ?? '';
  return merchant.isEmpty ? e.description?.trim() ?? '' : merchant;
}

// A statement can describe an own transfer before it is linked or categorized.
final _ownTransfer = RegExp(
  r'(?:^|[^\p{L}\p{N}])(?:перевод\s+(?:собственных\s+средств|между\s+своими\s+счетами)|transfer\s+of\s+own\s+funds)(?![\p{L}\p{N}])',
  caseSensitive: false,
  unicode: true,
);

List<List<TransactionEntry>> categoryGroups(List<TransactionEntry> entries) {
  final groups = <(String, String, String), List<TransactionEntry>>{};
  for (final e in entries) {
    if (!e.needsCategoryReview ||
        !e.canEdit ||
        e.isTransfer ||
        e.updatedAt == null ||
        _ownTransfer.hasMatch(e.merchantName ?? '') ||
        _ownTransfer.hasMatch(e.description ?? '')) {
      continue;
    }
    final name = _name(e).toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (name.length < 3 ||
        !RegExp(r'\p{L}', unicode: true).hasMatch(name) ||
        const {
          'покупка',
          'оплата',
          'перевод',
          'purchase',
          'payment',
          'комиссия',
          'снятие наличных',
        }.contains(name) ||
        name.startsWith('комиссия:')) {
      continue;
    }
    (groups[(e.type, e.categoryId, name)] ??= []).add(e);
  }
  return groups.values.where((g) => g.length > 1).toList();
}

typedef _Choice = ({
  List<TransactionEntry> entries,
  String category,
  bool remember,
});

Future<void> showCategoryGroups(
  BuildContext context,
  WidgetRef ref,
  List<List<TransactionEntry>> groups,
) async {
  final auth = ref.read(authNavigationProvider);
  final owner = auth.userId;
  bool active() =>
      context.mounted &&
      owner != null &&
      auth.userId == owner &&
      auth.hasSession;
  if (!active()) return;
  final choice = await showAdaptiveAction<_Choice>(
    context: context,
    builder: (sheet) => ListenableBuilder(
      listenable: auth,
      builder: (_, _) {
        if (!active()) {
          final route = ModalRoute.of(sheet);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (route?.isActive == true) route!.navigator?.removeRoute(route);
          });
          return const SizedBox.shrink();
        }
        return _GroupForm(groups);
      },
    ),
  );
  if (!context.mounted || choice == null || !active()) return;
  final entries = choice.entries;
  final messenger = ScaffoldMessenger.of(context);
  String message;
  try {
    final changed = await ref
        .read(transactionsRepositoryProvider)
        .categorizeGroup(entries, choice.category);
    if (!active()) return;
    message = 'Категория изменена · $changed из ${entries.length}';
    if (changed != entries.length) {
      message += '. Данные изменились. Проверьте список.';
    } else if (choice.remember) {
      try {
        await ref
            .read(rulesRepositoryProvider)
            .saveRule(
              kind: entries.first.type,
              matchType: 'merchant_exact',
              pattern: _name(entries.first),
              categoryId: choice.category,
              priority: 100,
            );
        if (!active()) return;
        ref.invalidate(rulesProvider);
        message += '. Правило создано.';
      } catch (_) {
        message +=
            '. Проверьте правило в настройках, создание не подтверждено.';
      }
    }
  } catch (_) {
    message = 'Изменения не подтверждены. Проверьте обновлённый список.';
  }
  if (!active()) return;
  invalidateLedger(ref);
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

class _GroupForm extends ConsumerStatefulWidget {
  const _GroupForm(this.groups);
  final List<List<TransactionEntry>> groups;
  @override
  ConsumerState<_GroupForm> createState() => _GroupFormState();
}

class _GroupFormState extends ConsumerState<_GroupForm> {
  int index = 0;
  String? category;
  bool remember = false;
  final excluded = <String>{};
  @override
  Widget build(BuildContext context) {
    final group = widget.groups[index];
    final entries = group.take(30).toList();
    final selected = entries.where((e) => !excluded.contains(e.id)).toList();
    final first = group.first;
    final categories = ref.watch(transactionCategoriesProvider);
    final options = (categories.asData?.value ?? const <TransactionCategory>[])
        .where(
          (c) =>
              c.kind == first.type &&
              !c.isInternalTransfer &&
              c.id != first.categoryId,
        );
    return AdaptiveFormDialog(
      title: const Text('Уточнить по продавцам'),
      width: 500,
      pinActionsToBottom: true,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Keep the floating label inside the scrollable viewport.
          SizedBox(height: MediaQuery.textScalerOf(context).scale(12)),
          DropdownButtonFormField<int>(
            initialValue: index,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Продавец'),
            items: [
              for (final (i, g) in widget.groups.indexed)
                DropdownMenuItem(
                  value: i,
                  child: Text(
                    '${g.first.type == "income" ? "+" : "−"} ${_name(g.first)} · ${g.length}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (i) {
              if (i != null && i != index) {
                setState(() {
                  index = i;
                  excluded.clear();
                  category = null;
                  remember = false;
                });
              }
            },
          ),
          const SizedBox(height: 12),
          if (categories.hasError)
            TextButton(
              onPressed: () => ref.invalidate(transactionCategoriesProvider),
              child: const Text('Повторить загрузку категорий'),
            )
          else if (!categories.hasValue)
            const LinearProgressIndicator()
          else if (options.isEmpty)
            const Text('Нет других категорий этого типа.')
          else
            DropdownButtonFormField<String>(
              key: ValueKey(index),
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Новая категория'),
              items: [
                for (final c in options)
                  DropdownMenuItem(
                    value: c.id,
                    child: Text(c.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => category = v),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: remember,
            title: const Text('Запомнить для новых операций'),
            subtitle: Text('Точное название «${_name(first)}»'),
            onChanged: (v) => setState(() => remember = v),
          ),
          Text(
            group.length > 30
                ? 'Первые 30 из ${group.length}. Остальные можно обработать отдельно.'
                : 'Проверьте выбранные операции',
          ),
          for (final e in entries)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: !excluded.contains(e.id),
              title: Text('${Money.formatStored(e.amount)} ${e.currency}'),
              subtitle: Text('${e.date} · ${e.accountName}'),
              onChanged: (v) => setState(() {
                if (v == true) {
                  excluded.remove(e.id);
                } else {
                  excluded.add(e.id);
                }
              }),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: selected.isEmpty || !options.any((c) => c.id == category)
              ? null
              : () => Navigator.pop(context, (
                  entries: selected,
                  category: category!,
                  remember: remember,
                )),
          child: Text('Применить · ${selected.length}'),
        ),
      ],
    );
  }
}
