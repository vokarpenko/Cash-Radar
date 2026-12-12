import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/loading_skeleton.dart';
import '../accounts/accounts_repository.dart';
import 'import_panel.dart';
import 'import_repository.dart';

class GmailSummary extends ConsumerWidget {
  const GmailSummary({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(gmailActivityProvider(userId));
    final activity = state.asData?.value;
    final issue =
        state.hasError ||
        activity?.errorCode != null ||
        (activity?.failed ?? 0) > 0 ||
        (activity?.failedAttachments ?? 0) > 0;
    final last = activity?.lastRun;
    final label = state.hasError
        ? 'Не удалось обновить'
        : state.isLoading
        ? 'Обновление…'
        : last == null
        ? 'Проверок пока нет'
        : _createdAt(last);
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => showImportPanel<void>(
        context,
        title: 'Выписки из Gmail',
        child: _GmailDetails(userId: userId),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Icon(
              issue ? Icons.error_outline : Icons.mail_outline,
              size: 19,
              semanticLabel: issue ? 'Есть ошибки Gmail' : null,
              color: issue
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Gmail · $label',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }
}

class _GmailDetails extends ConsumerWidget {
  const _GmailDetails({required this.userId});
  final String userId;
  String _gmailError(String? code) => switch (code) {
    'authorization_expired' =>
      'Доступ к Gmail истёк. Подключите аккаунт заново.',
    'mailbox_mismatch' =>
      'Подключённая почта не совпадает с настроенным адресом.',
    'unsupported_attachment' =>
      'В письме нет поддерживаемой XLSX-выписки или есть вложение другого формата.',
    'unsupported_encrypted' =>
      'Защищённую выписку можно импортировать вручную.',
    'acba_password_missing' => 'Не настроен пароль выписки ACBA.',
    'acba_password_invalid' => 'Пароль выписки ACBA неверный. Обновите секрет.',
    'ameria_format_unsupported' =>
      'Формат выписки Ameria пока не поддерживается.',
    'acba_format_unsupported' => 'Формат выписки ACBA пока не поддерживается.',
    'statement_currency_mismatch' =>
      'Валюта выписки не совпадает с валютой счёта.',
    'encryption_unsupported' =>
      'Формат защиты файла не поддерживается или файл повреждён.',
    'invalid_attachment_size' => 'Размер вложения недопустим: максимум 1 МиБ.',
    'wrong_account' => 'Выписка уже подготовлена для другого счёта.',
    'statement_account_unmapped' =>
      'Не найден счёт для выписки Ameria. Проверьте тип, валюту и последние четыре цифры в настройках счёта.',
    'statement_account_ambiguous' =>
      'Несколько счетов подходят для выписки Ameria. Уточните последние четыре цифры в настройках счетов.',
    'auto_review_duplicates' =>
      'Автоимпорт Альфа-Банка остановлен: проверьте возможные совпадения в истории импортов.',
    'auto_not_ready' =>
      'Автоимпорт Альфа-Банка остановлен: проверьте выписку и счёт.',
    'auto_ai_pending' =>
      'Категоризация Альфа-Банка продолжается. Проверка повторится автоматически.',
    'auto_ai_unavailable' =>
      'Gemini временно недоступен. Автоимпорт повторится автоматически.',
    'rate_limited' =>
      'Gmail временно ограничил запросы. Проверка повторится позже.',
    'account_unavailable' => 'Проверьте настройки счёта для выписок.',
    'import_failed' =>
      'Не удалось обработать вложение; точная причина не сохранена.',
    _ => 'Не удалось проверить Gmail. Проверьте настройки подключения.',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts =
        ref.watch(accountsProvider).asData?.value ?? const <AccountSummary>[];
    final gmail = ref.watch(gmailActivityProvider(userId));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gmail.when(
          loading: () => const SkeletonLine(width: 180),
          error: (_, _) => const Text('Не удалось загрузить состояние Gmail.'),
          data: (activity) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                activity.lastRun == null
                    ? 'Проверок пока нет.'
                    : 'Последняя проверка: ${_createdAt(activity.lastRun!)}',
              ),
              if (activity.lastRun != null)
                Text(
                  'Писем проверено: ${activity.scanned} · подготовлено файлов: ${activity.prepared} · ошибок: ${activity.failed}',
                ),
              if (activity.errorCode != null)
                Text(_gmailError(activity.errorCode)),
              if (activity.failedAttachments > 0)
                Text(
                  'Записей об ошибках вложений: ${activity.failedAttachments}. В истории могут оставаться предыдущие попытки и письма без банковского ярлыка.',
                ),
              for (final failure in activity.attachmentFailures)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${accounts.where((a) => a.id == failure.accountId).firstOrNull?.name ?? 'Счёт недоступен'}${failure.filename == null ? '' : ' · ${failure.filename}'} · ${failure.count}: ${_gmailError(failure.errorCode)}',
                  ),
                ),
              const Text(
                'Подготовленные выписки доступны в истории. Операции импортируются после подтверждения.',
              ),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: () {
            ref.invalidate(gmailActivityProvider);
            ref.invalidate(importBatchesProvider);
          },
          icon: const Icon(Icons.refresh),
          label: const Text('Обновить'),
        ),
      ],
    );
  }
}

String _createdAt(String value) {
  final date = DateTime.tryParse(value)?.toLocal();
  if (date == null) return value;
  String digits(int n) => n.toString().padLeft(2, '0');
  return '${digits(date.day)}.${digits(date.month)}.${date.year} · ${digits(date.hour)}:${digits(date.minute)}';
}
