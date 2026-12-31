import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth_navigation.dart';
import '../../shared/loading_skeleton.dart';
import '../accounts/accounts_repository.dart';
import '../accounts/bank_icon.dart';
import 'import_panel.dart';
import 'import_repository.dart';

Future<PrepareResult?> showNewImport(
  BuildContext context, {
  String? initialAccountId,
}) {
  return showImportPanel<PrepareResult>(
    context,
    title: 'Новый импорт',
    child: Builder(
      builder: (context) => ImportForm(
        inPanel: true,
        initialAccountId: initialAccountId,
        onPrepared: (result) => Navigator.pop(context, result),
      ),
    ),
  );
}

void showDuplicateNotice(BuildContext context, PrepareResult result) {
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

class ImportForm extends ConsumerStatefulWidget {
  const ImportForm({
    super.key,
    required this.onPrepared,
    this.inPanel = false,
    this.initialAccountId,
  });
  final String? initialAccountId;
  final ValueChanged<PrepareResult> onPrepared;
  final bool inPanel;

  @override
  ConsumerState<ImportForm> createState() => _ImportFormState();
}

class _ImportFormState extends ConsumerState<ImportForm> {
  final _password = TextEditingController();
  late String? _accountId = widget.initialAccountId;
  String? _error;
  SelectedStatement? _file;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String fallback) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ImportProblem ? e.message : fallback);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() => _run(() async {
    final auth = ref.read(authNavigationProvider);
    final owner = auth.userId;
    if (owner == null) return;
    final result = await ref.read(statementFilePickerProvider).pick();
    if (!mounted || result == null || owner != auth.userId) return;
    _password.clear();
    setState(() => _file = result);
  }, 'Не удалось выбрать файл. Повторите попытку.');

  Future<void> _prepare() => _run(() async {
    final auth = ref.read(authNavigationProvider);
    final owner = auth.userId, account = _accountId, file = _file;
    if (owner == null || account == null || file == null) return;
    final result = await ref
        .read(importsRepositoryProvider)
        .prepare(
          account,
          file,
          owner,
          password: file.isEncryptedOffice ? _password.text : null,
        );
    if (!mounted || auth.userId != owner) return;
    _password.clear();
    setState(() => _file = null);
    ref.invalidate(importBatchesProvider);
    if (ModalRoute.of(context)?.isCurrent == true) {
      widget.onPrepared(result);
    }
  }, 'Не удалось подготовить импорт. Проверьте подключение.');

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider);
    final active =
        accounts.asData?.value.where((a) => a.isActive).toList() ?? [];
    final chosen = active.where((a) => a.id == _accountId).firstOrNull;
    final selectFile = OutlinedButton.icon(
      onPressed: _busy ? null : _pick,
      icon: const Icon(Icons.attach_file),
      label: Text(_file == null ? 'Выбрать файл' : 'Заменить файл'),
    );
    final submit = FilledButton(
      onPressed: _busy || chosen == null || _file == null ? null : _prepare,
      child: Text(
        _busy
            ? 'Обработка…'
            : widget.inPanel
            ? 'Перейти к сверке'
            : 'Подготовить импорт',
      ),
    );
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        accounts.when(
          skipLoadingOnRefresh: false,
          skipLoadingOnReload: false,
          loading: () => const SkeletonField(),
          error: (e, s) => TextButton(
            onPressed: () => ref.invalidate(accountsProvider),
            child: const Text('Не удалось загрузить счета. Повторить'),
          ),
          data: (_) => DropdownButtonFormField<String>(
            borderRadius: BorderRadius.circular(16),
            dropdownColor: Theme.of(context).colorScheme.surface,
            menuMaxHeight: 320,
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            key: ValueKey('import-account-${chosen?.id}'),
            initialValue: chosen?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Счёт для импорта'),
            items: [
              for (final a in active)
                DropdownMenuItem(
                  value: a.id,
                  child: BankLabel(
                    label:
                        '${a.name} · ${a.currency}${a.bankName == null ? '' : ' · ${a.bankName}'}',
                    bankName: a.bankName,
                    isBank: isBankAccountType(a.type),
                  ),
                ),
            ],
            onChanged: _busy ? null : (v) => setState(() => _accountId = v),
          ),
        ),
        if (accounts.hasValue && active.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Сначала добавьте активный счёт.'),
          ),
        if (chosen?.bankName == 'Сбербанк' ||
            chosen?.bankName == 'Райффайзенбанк')
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Проверьте счёт. Номер не сверяется автоматически.'),
          ),
        const SizedBox(height: 12),
        if (widget.inPanel)
          Row(
            children: [
              Expanded(child: selectFile),
              const SizedBox(width: 8),
              if (!_busy) const ImportHelpButton(),
            ],
          )
        else
          Wrap(spacing: 12, runSpacing: 8, children: [selectFile, submit]),
        if (_file != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _file!.name,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (_file?.isEncryptedOffice == true) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            maxLength: 255,
            decoration: const InputDecoration(
              labelText: 'Пароль от файла ACBA',
              helperText:
                  'Пароль используется только для этой загрузки и не сохраняется.',
              helperMaxLines: 3,
            ),
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (widget.inPanel) ...[const SizedBox(height: 16), submit],
      ],
    );
    return widget.inPanel ? PopScope(canPop: !_busy, child: content) : content;
  }
}
