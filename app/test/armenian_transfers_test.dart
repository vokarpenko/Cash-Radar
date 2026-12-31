import 'dart:async';

import 'package:cash_radar/app/auth_navigation.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/transactions/notification_matches_repository.dart';
import 'package:cash_radar/features/transactions/notification_transaction_form.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/features/transfers/armenian_transfers.dart';
import 'package:cash_radar/features/transfers/pending_transfer_cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_auth.dart';
import 'transaction_management_test.dart'
    show MemoryNotificationMatches, TransactionTestAccounts;

class _Accounts extends TransactionTestAccounts {
  @override
  Future<List<AccountSummary>> loadAccounts() async => const [
    AccountSummary(
      id: 'src',
      name: 'Райф',
      type: 'bank',
      currency: 'RUB',
      bankCode: 'raiffeisen_ru',
    ),
    AccountSummary(
      id: 'dst',
      name: 'Драмы',
      type: 'bank',
      currency: 'AMD',
      bankCode: 'ameria_am',
      bankName: 'Ameria Bank',
    ),
    AccountSummary(
      id: 'other',
      name: 'Скрытый',
      type: 'bank',
      currency: 'USD',
      bankCode: 'acba_am',
    ),
  ];
}

class _Repo extends ArmenianTransfers {
  final pendingQuote = Completer<TransferQuote>();
  PendingTransfer? item;
  String? saved;
  @override
  Future<List<PendingTransfer>> pending() async => [?item];
  @override
  Future<TransferQuote> quote(String bank) => pendingQuote.future;
  @override
  Future<String> start(
    String event,
    String source,
    String target,
    String bank,
    TransferQuote? quote,
    bool allowDuplicate,
  ) async {
    item = PendingTransfer(
      id: 'debit',
      target: target,
      name: 'Драмы',
      bank: bank,
      sent: '2026-01-01',
      rubles: '50000',
      quote: quote,
    );
    return 'debit';
  }

  @override
  Future<void> finish(
    String id,
    String amount,
    String date, {
    String? existing,
    bool allowDuplicate = false,
  }) async {
    saved = amount;
    item = null;
  }
}

void main() {
  test('currency multiplication rounds half up without floating point', () {
    expect(TransferQuote('4.125', DateTime.utc(2026)).estimate('1'), '4.13');
  });
  Future<void> open(WidgetTester tester, _Repo repo) async {
    final auth = FakeAuth()..active = true;
    addTearDown(auth.controller.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(auth),
          accountsRepositoryProvider.overrideWithValue(_Accounts()),
          transactionCategoriesProvider.overrideWith((ref) async => []),
          notificationMatchesRepositoryProvider.overrideWithValue(
            MemoryNotificationMatches(),
          ),
          armenianTransfersProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ListView(
                children: [
                  TextButton(
                    onPressed: () => showDialog<NotificationCreateResult>(
                      context: context,
                      builder: (_) => const NotificationTransactionForm(
                        owner: 'test-user',
                        notification: PendingNotification(
                          id: 'event',
                          source: 'raiffeisen',
                          kind: 'account_debit',
                          amount: '50000',
                          currency: 'RUB',
                          merchant: 'Перевод со счёта',
                          cardLast4: '1234',
                          occurredAt: '2026-01-01T10:00:00Z',
                          timeSource: 'notification',
                        ),
                      ),
                    ),
                    child: const Text('Пуш'),
                  ),
                  const PendingTransferCards('test-user'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Raiffeisen to Ameria prefills saved estimate and accepts a correction',
    (tester) async {
      final repo = _Repo()
        ..pendingQuote.complete(TransferQuote('4.21', DateTime.utc(2026)));
      await open(tester, repo);
      Future<void> tap(String label) async {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await tap('Пуш');
      await tap('Перевод за границу');
      await tap('Счёт зачисления');
      expect(find.textContaining('Скрытый'), findsNothing);
      await tap('Драмы · Ameria Bank');
      await tap('Отметить в пути');
      expect(repo.item?.bank, 'ameria_am');
      await tap('Деньги пришли');
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).controller!.text, '210500.00');
      await tester.enterText(field, '0');
      await tap('Подтвердить');
      expect(repo.saved, isNull);
      await tester.enterText(field, '210 890,15');
      await tap('Подтвердить');
      expect(repo.saved, '210890.15');
      expect(find.text('Деньги пришли'), findsNothing);
    },
  );
  testWidgets('delayed ACBA rate never overwrites a manual amount', (
    tester,
  ) async {
    final repo = _Repo()
      ..item = const PendingTransfer(
        id: 'debit',
        target: 'acba',
        name: 'ACBA',
        bank: 'acba_am',
        sent: '2026-01-01',
        rubles: '100',
      );
    await open(tester, repo);
    await tester.tap(find.text('Деньги пришли'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    await tester.enterText(field, '429');
    repo.pendingQuote.complete(TransferQuote('4.2', DateTime.utc(2026)));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, '429');
    await tester.tap(find.text('Подтвердить'));
    await tester.pumpAndSettle();
    expect(repo.saved, '429');
  });
}
