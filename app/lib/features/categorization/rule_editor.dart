import 'package:flutter/material.dart';

import '../../shared/adaptive_dialog.dart';
import '../transactions/transactions_repository.dart';
import 'ai_rules_repository.dart';
import 'rules_repository.dart';

class RuleInput {
  const RuleInput({
    required this.kind,
    required this.matchType,
    required this.pattern,
    required this.canonical,
    required this.categoryId,
    required this.priority,
    required this.applyExisting,
  });
  final String kind, matchType, pattern, canonical;
  final String? categoryId;
  final int priority;
  final bool applyExisting;
}

class RuleEditor extends StatefulWidget {
  const RuleEditor({
    super.key,
    required this.alias,
    required this.categories,
    this.rule,
    this.existingAlias,
    this.merchant,
  });
  final CategoryRule? rule;
  final MerchantAlias? existingAlias;
  final AiMerchant? merchant;
  final bool alias;
  final List<TransactionCategory> categories;
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  final _form = GlobalKey<FormState>();
  final _pattern = TextEditingController(),
      _canonical = TextEditingController(),
      _priority = TextEditingController(text: '100');
  String _kind = 'expense', _type = 'merchant_contains';
  String? _category;
  bool _applyExisting = false;
  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final alias = widget.existingAlias;
    final merchant = widget.merchant;
    _kind = rule?.kind ?? alias?.kind ?? merchant?.kind ?? 'expense';
    _type =
        rule?.matchType ??
        (merchant == null ? 'merchant_contains' : 'merchant_exact');
    _pattern.text = rule?.pattern ?? alias?.alias ?? merchant?.name ?? '';
    _canonical.text = alias?.canonicalName ?? '';
    _priority.text = (rule?.priority ?? 100).toString();
    _category = rule?.categoryId ?? alias?.categoryId;
  }

  @override
  void dispose() {
    _pattern.dispose();
    _canonical.dispose();
    _priority.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cats = widget.categories.where((c) => c.kind == _kind).toList();
    return AdaptiveFormDialog(
      title: Text(
        widget.alias
            ? (widget.existingAlias == null ? 'Новый алиас' : 'Изменить алиас')
            : (widget.rule == null ? 'Новое правило' : 'Изменить правило'),
      ),
      width: 420,
      body: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              borderRadius: BorderRadius.circular(16),
              dropdownColor: Theme.of(context).colorScheme.surface,
              menuMaxHeight: 320,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Тип операции'),
              items: const [
                DropdownMenuItem(value: 'expense', child: Text('Расход')),
                DropdownMenuItem(value: 'income', child: Text('Доход')),
              ],
              onChanged: (v) => setState(() {
                _kind = v!;
                _category = null;
              }),
            ),
            const SizedBox(height: 16),
            if (!widget.alias)
              DropdownButtonFormField<String>(
                isExpanded: true,
                borderRadius: BorderRadius.circular(16),
                dropdownColor: Theme.of(context).colorScheme.surface,
                menuMaxHeight: 320,
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Условие'),
                items: const [
                  DropdownMenuItem(
                    value: 'merchant_contains',
                    child: Text('Название содержит'),
                  ),
                  DropdownMenuItem(
                    value: 'merchant_exact',
                    child: Text('Точное название'),
                  ),
                  DropdownMenuItem(value: 'mcc', child: Text('Код MCC')),
                ],
                onChanged: (v) => setState(() => _type = v!),
              ),
            if (!widget.alias) const SizedBox(height: 16),
            TextFormField(
              controller: _pattern,
              maxLength: 120,
              decoration: InputDecoration(
                helperText: (widget.merchant?.name.length ?? 0) > 120
                    ? 'Выберите «Название содержит» и оставьте характерную часть названия.'
                    : null,
                labelText: widget.alias
                    ? 'Исходное название'
                    : _type == 'mcc'
                    ? 'Код MCC'
                    : 'Название или часть названия',
              ),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.length > 120) return 'Сократите название до 120 символов';
                if (!widget.alias && _type == 'mcc') {
                  return RegExp(r'^\d{4}$').hasMatch(t)
                      ? null
                      : 'Введите 4 цифры';
                }
                return t.length >= 3 ? null : 'Минимум 3 символа';
              },
            ),
            const SizedBox(height: 16),
            if (widget.alias)
              TextFormField(
                controller: _canonical,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Общее название'),
                validator: (v) =>
                    (v ?? '').trim().length >= 3 ? null : 'Минимум 3 символа',
              ),
            if (widget.alias) const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              isExpanded: true,
              borderRadius: BorderRadius.circular(16),
              dropdownColor: Theme.of(context).colorScheme.surface,
              menuMaxHeight: 320,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              key: ValueKey('rule-cat-$_kind'),
              initialValue: _category,
              decoration: InputDecoration(
                labelText: widget.alias
                    ? 'Категория (необязательно)'
                    : 'Категория',
              ),
              items: [
                if (widget.alias)
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Без категории'),
                  ),
                for (final c in cats)
                  DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (v) => setState(() => _category = v == '' ? null : v),
              validator: (v) =>
                  !widget.alias && v == null ? 'Выберите категорию' : null,
            ),
            if (!widget.alias) const SizedBox(height: 16),
            if (!widget.alias)
              TextFormField(
                controller: _priority,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Приоритет: от 0 до 10000',
                  helperText:
                      'Среди похожих правил первым сработает правило с большим числом.',
                ),
                validator: (v) {
                  final n = int.tryParse(v ?? '');
                  return n == null || n < 0 || n > 10000
                      ? 'Введите число от 0 до 10000'
                      : null;
                },
              ),
            if (!widget.alias) const SizedBox(height: 16),
            if (!widget.alias && widget.rule?.enabled != false)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: CheckboxListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _applyExisting,
                  title: const Text('Применить к существующим операциям'),
                  subtitle: const Text(
                    'Перед изменением покажем количество совпадений.',
                  ),
                  onChanged: (value) =>
                      setState(() => _applyExisting = value ?? false),
                ),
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
            if (!_form.currentState!.validate()) return;
            Navigator.pop(
              context,
              RuleInput(
                kind: _kind,
                matchType: _type,
                pattern: _pattern.text.trim(),
                canonical: _canonical.text.trim(),
                categoryId: _category,
                priority: int.tryParse(_priority.text) ?? 100,
                applyExisting: _applyExisting,
              ),
            );
          },
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}
