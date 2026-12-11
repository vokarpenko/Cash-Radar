import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/features/transfers/transfers_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_auth.dart';
import 'transaction_management_test.dart'
    show MemoryTransactions, TransactionTestAccounts;

class _Transfers implements TransfersRepository {
  @override
  SupabaseClient get client => throw UnimplementedError();
  final calls = <String>[];
  bool fail = false;

  @override
  Future<void> unlink(String id) async {
    calls.add(id);
    if (fail) throw Exception('network');
  }
}

const _debit = TransactionEntry(
  id: 'debit',
  accountId: 'from',
  accountName: 'Счёт отправителя',
  accountActive: true,
  categoryId: 'category',
  categoryName: 'Перевод собственных средств',
  type: 'expense',
  date: '2026-11-01',
  amount: '100',
  currency: 'AMD',
  accountAmount: '100',
  accountCurrency: 'AMD',
  description: 'Синтетическое списание',
  transferGroupId: 'group-1',
);
const _credit = TransactionEntry(
  id: 'credit',
  accountId: 'to',
  accountName: 'Счёт получателя',
  accountActive: true,
  categoryId: 'category',
  categoryName: 'Перевод собственных средств',
  type: 'income',
  date: '2026-11-02',
  amount: '100',
  currency: 'AMD',
  accountAmount: '100',
  accountCurrency: 'AMD',
  description: 'Синтетическое зачисление',
  transferGroupId: 'group-1',
);

void main() {
  Future<void> open(
    WidgetTester tester,
    FakeAuth auth,
    MemoryTransactions transactions,
    _Transfers transfers,
    Size size,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsRepositoryProvider.overrideWithValue(
            TransactionTestAccounts(),
          ),
          transactionsRepositoryProvider.overrideWithValue(transactions),
          transfersRepositoryProvider.overrideWithValue(transfers),
        ],
        child: CashRadarApp(auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/transactions');
    await tester.pumpAndSettle();
  }

  for (final size in [const Size(360, 800), const Size(1400, 1000)]) {
    testWidgets('no transfer screen, existing links can be undone at $size', (
      tester,
    ) async {
      final auth = FakeAuth()..active = true;
      addTearDown(auth.controller.close);
      final transactions = MemoryTransactions()
        ..entries.addAll([_debit, _credit]);
      final transfers = _Transfers();
      await open(tester, auth, transactions, transfers, size);
      expect(find.byTooltip('Переводы'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Переводы'), findsNothing);
      await tester.tap(find.text('Синтетическое списание'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Зачисление: Счёт получателя'),
        findsOneWidget,
      );
      expect(find.text('Изменить'), findsNothing);
      await tester.tap(find.text('Разъединить'));
      await tester.pumpAndSettle();
      expect(transfers.calls, isEmpty);
      expect(find.textContaining('могут изменить аналитику'), findsOneWidget);
      await tester.tap(find.text('Разъединить'));
      await tester.pumpAndSettle();
      expect(transfers.calls, ['group-1']);
      expect(transactions.entries, hasLength(2));
    });
  }

  testWidgets(
    'user change closes unlink confirmation without changing the transfer',
    (tester) async {
      final auth = FakeAuth()..active = true;
      addTearDown(auth.controller.close);
      final transfers = _Transfers();
      final transactions = MemoryTransactions()
        ..entries.addAll([_debit, _credit]);
      await open(tester, auth, transactions, transfers, const Size(1400, 1000));
      await tester.tap(find.text('Синтетическое списание'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Разъединить'));
      await tester.pumpAndSettle();
      expect(find.text('Разъединить перевод?'), findsOneWidget);
      auth.changeUser('other-user');
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Разъединить перевод?'), findsNothing);
      expect(transfers.calls, isEmpty);
    },
  );

  testWidgets('unlink failure is shown and does not remove operations', (
    tester,
  ) async {
    final auth = FakeAuth()..active = true;
    addTearDown(auth.controller.close);
    final transfers = _Transfers()..fail = true;
    final transactions = MemoryTransactions()
      ..entries.addAll([_debit, _credit]);
    await open(tester, auth, transactions, transfers, const Size(1400, 1000));
    await tester.tap(find.text('Синтетическое списание'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Разъединить'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Разъединить'));
    await tester.pump();
    expect(find.textContaining('Не удалось разъединить'), findsOneWidget);
    expect(transactions.entries, hasLength(2));
  });
}
