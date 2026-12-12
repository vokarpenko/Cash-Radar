import 'package:flutter/material.dart';

import '../accounts/accounts_repository.dart';
import 'import_repository.dart';

String statementFormat(ImportBatch batch) {
  if (batch.format.contains('_xlsx_')) return 'XLSX';
  if (batch.format.contains('_pdf_')) return 'PDF';
  if (batch.format.contains('_csv_')) return 'CSV';
  return batch.filename.split('.').last.toUpperCase();
}

const importStatusLabels = {
  'ready': 'К проверке',
  'completed': 'Импортирован',
  'invalid': 'Ошибки в файле',
  'cancelled': 'Отменён',
  'superseded': 'Подготовлен повторно',
};

class ImportFilters {
  const ImportFilters({
    this.account = '',
    this.status = '',
    this.format = '',
    this.dates,
  });
  final String account, status, format;
  final DateTimeRange? dates;

  int get count =>
      [account, status, format].where((s) => s.isNotEmpty).length +
      (dates == null ? 0 : 1);

  bool matches(ImportBatch batch, AccountSummary? summary, String query) {
    if (account.isNotEmpty && account != batch.accountId) return false;
    if (status.isNotEmpty && status != batch.status) return false;
    if (format.isNotEmpty && format != statementFormat(batch)) return false;
    if (dates case final range?) {
      final created = DateTime.tryParse(batch.createdAt)?.toLocal();
      if (created == null) return false;
      final day = DateUtils.dateOnly(created);
      if (day.isBefore(range.start) || day.isAfter(range.end)) return false;
    }
    return query.isEmpty ||
        [
          batch.filename,
          summary?.name,
          summary?.bankName,
        ].whereType<String>().any((v) => v.toLowerCase().contains(query));
  }
}

class ImportFilterForm extends StatefulWidget {
  const ImportFilterForm({
    super.key,
    required this.initial,
    required this.accounts,
  });
  final ImportFilters initial;
  final List<AccountSummary> accounts;
  @override
  State<ImportFilterForm> createState() => _ImportFilterFormState();
}

class _ImportFilterFormState extends State<ImportFilterForm> {
  late String account = widget.initial.account,
      status = widget.initial.status,
      format = widget.initial.format;
  late DateTimeRange? dates = widget.initial.dates;

  Future<void> _selectDates() async {
    final range = await showDateRangePicker(
      context: context,
      helpText: 'Дата загрузки',
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: dates,
    );
    if (mounted && range != null) {
      setState(
        () => dates = DateTimeRange(
          start: DateUtils.dateOnly(range.start),
          end: DateUtils.dateOnly(range.end),
        ),
      );
    }
  }

  Widget _field(
    String label,
    String current,
    Map<String, String> options,
    ValueChanged<String> change,
  ) => DropdownButtonFormField<String>(
    initialValue: current,
    isExpanded: true,
    menuMaxHeight: 320,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final option in options.entries)
        DropdownMenuItem(
          value: option.key,
          child: Text(option.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (value) => change(value ?? ''),
  );

  @override
  Widget build(BuildContext context) {
    final date = MaterialLocalizations.of(context).formatCompactDate;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _field('Счёт', account, {
          '': 'Все счета',
          if (account.isNotEmpty) account: 'Счёт недоступен',
          for (final item in widget.accounts)
            item.id:
                '${item.name} · ${item.currency}${item.isActive ? '' : ' · Архив'}',
        }, (v) => account = v),
        _field('Статус', status, {
          '': 'Все статусы',
          ...importStatusLabels,
        }, (v) => status = v),
        _field('Формат', format, {
          '': 'Все форматы',
          for (final f in ['PDF', 'XLSX', 'CSV']) f: f,
        }, (v) => format = v),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _selectDates,
                icon: const Icon(Icons.date_range_outlined),
                label: Text(
                  dates == null
                      ? 'Дата загрузки'
                      : '${date(dates!.start)} – ${date(dates!.end)}',
                ),
              ),
            ),
            if (dates != null)
              IconButton(
                tooltip: 'Сбросить период',
                onPressed: () => setState(() => dates = null),
                icon: const Icon(Icons.close),
              ),
          ],
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            ImportFilters(
              account: account,
              status: status,
              format: format,
              dates: dates,
            ),
          ),
          child: const Text('Применить'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, const ImportFilters()),
          child: const Text('Сбросить фильтры'),
        ),
      ],
    );
  }
}
