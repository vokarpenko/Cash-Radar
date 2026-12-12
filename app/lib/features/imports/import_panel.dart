import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_navigation.dart';
import '../../app/auth_navigation.dart';

Future<T?> showImportPanel<T>(
  BuildContext context, {
  required String title,
  required Widget child,
}) {
  FocusScope.of(context).unfocus();
  final auth = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(authNavigationProvider);
  final owner = auth.userId;
  final mobile = MediaQuery.sizeOf(context).width < desktopBreakpoint;
  Widget content(BuildContext context) => ListenableBuilder(
    listenable: auth,
    builder: (context, _) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              CloseButton(onPressed: () => Navigator.maybePop(context)),
            ],
          ),
          const SizedBox(height: 16),
          if (auth.userId == owner)
            child
          else
            const Text('Пользователь изменился. Закройте окно.'),
        ],
      ),
    ),
  );
  if (!mobile) {
    return showDialog<T>(
      context: context,
      builder: (context) =>
          Dialog(child: SizedBox(width: 480, child: content(context))),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(top: false, child: content(context)),
    ),
  );
}

class ImportHelpButton extends StatelessWidget {
  const ImportHelpButton({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Форматы и ограничения',
    icon: const Icon(Icons.info_outline),
    onPressed: () => showImportPanel<void>(
      context,
      title: 'Форматы выписок',
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('XLSX · Ameria, ACBA, Альфа-Банк'),
          SizedBox(height: 8),
          Text('PDF · Сбербанк, Альфа-Банк'),
          SizedBox(height: 8),
          Text('CSV · Райффайзенбанк, CashRadar'),
          SizedBox(height: 16),
          Text('До 1 МиБ и 500 операций на файл.'),
          SizedBox(height: 12),
          ExpansionTile(
            title: Text('Формат CSV для CashRadar'),
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Дата — ГГГГ-ММ-ДД, тип — income или expense. Укажите существующую категорию и сумму до двух знаков. Сумму с запятой заключите в кавычки. При другой валюте заполните account_amount.',
              ),
              SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(
                  'date,type,amount,currency,account_amount,category,description\n'
                  '2026-11-11,expense,12.34,AMD,,Продукты,Покупка',
                  style: TextStyle(fontFamily: 'monospace'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
