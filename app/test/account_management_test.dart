import 'dart:async';

import 'package:cash_radar/app/app_navigation.dart';
import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/desktop_sidebar.dart';
import 'package:cash_radar/app/floating_nav_bar.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/accounts/accounts_screen.dart';
import 'package:cash_radar/features/imports/import_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:cash_radar/shared/loading_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'import_management_test.dart' show MemoryImports, TestPicker;
import 'support/fake_auth.dart';
import 'transaction_management_test.dart' show MemoryTransactions;

class MemoryAccounts implements AccountsRepository {
  final items = <AccountSummary>[];
  AccountInput? lastInput;
  @override
  Future<List<AccountSummary>> loadAccounts() async => List.of(items);
  @override
  Future<List<Bank>> loadBanks() async => [
    const Bank(id: 'bank-1', name: 'Ameria Bank'),
  ];
  @override
  Future<void> createAccount(AccountInput input) async {
    lastInput = input;
    items.add(
      AccountSummary(
        id: 'account-1',
        name: input.name,
        type: input.type,
        currency: input.currency,
        bankId: input.bankId,
        bankName: input.bankId == null ? null : 'Ameria Bank',
        statementLast4: input.statementLast4,
        initialBalance: input.initialBalance,
        currentBalance: input.initialBalance,
      ),
    );
  }

  @override
  Future<void> updateAccount(String id, AccountInput input) async {
    lastInput = input;
    final index = items.indexWhere((a) => a.id == id);
    items[index] = AccountSummary(
      id: id,
      name: input.name,
      type: input.type,
      currency: input.currency,
      bankId: input.bankId,
      bankName: input.bankId == null ? null : 'Ameria Bank',
      statementLast4: input.statementLast4,
      initialBalance: input.initialBalance,
      currentBalance: input.initialBalance,
      isActive: items[index].isActive,
    );
  }

  @override
  Future<void> setActive(String id, bool active) async {
    final i = items.indexWhere((a) => a.id == id);
    final a = items[i];
    items[i] = AccountSummary(
      id: a.id,
      name: a.name,
      type: a.type,
      currency: a.currency,
      bankId: a.bankId,
      bankName: a.bankName,
      statementLast4: a.statementLast4,
      initialBalance: a.initialBalance,
      currentBalance: a.currentBalance,
      isActive: active,
    );
  }
}

class MemoryCurrency implements CurrencyRepository {
  String value = 'AMD';
  @override
  Future<String> loadBaseCurrency() async => value;
  @override
  Future<void> saveBaseCurrency(String currency) async {
    value = currency;
  }
}

void main() {
  late FakeAuth auth;
  late MemoryAccounts accounts;
  late MemoryCurrency currency;
  setUp(() {
    auth = FakeAuth()..active = true;
    accounts = MemoryAccounts();
    currency = MemoryCurrency();
  });
  tearDown(() => auth.controller.close());

  Future<void> openAccounts(
    WidgetTester tester, {
    Future<List<Bank>>? banks,
    MemoryTransactions? transactions,
    MemoryImports? imports,
  }) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsRepositoryProvider.overrideWithValue(accounts),
          currencyRepositoryProvider.overrideWithValue(currency),
          if (imports != null) ...[
            importsRepositoryProvider.overrideWithValue(imports),
            statementFilePickerProvider.overrideWithValue(TestPicker()),
          ],
          if (transactions != null)
            transactionsRepositoryProvider.overrideWithValue(transactions),
          if (banks != null) banksProvider.overrideWith((ref) => banks),
        ],
        child: CashRadarApp(auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/accounts');
    await tester.pumpAndSettle();
  }

  testWidgets(
    'account shortcuts prefill a new transaction and submit the selected statement account',
    (tester) async {
      accounts.items.addAll(const [
        AccountSummary(
          id: 'wallet',
          name: 'Кошелёк',
          type: 'cash',
          currency: 'RUB',
        ),
        AccountSummary(id: 'a1', name: 'Карта', type: 'card', currency: 'AMD'),
      ]);
      final imports = MemoryImports();
      await openAccounts(
        tester,
        transactions: MemoryTransactions(),
        imports: imports,
      );
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Добавить операцию').first);
      expect(find.byKey(const ValueKey('account-wallet')), findsOneWidget);
      expect(find.byKey(const ValueKey('currency-RUB')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.byTooltip('Загрузить выписку'));
      expect(find.byKey(const ValueKey('import-account-a1')), findsOneWidget);
      await tap(find.text('Выбрать файл'));
      await tap(find.text('Перейти к сверке'));
      expect(imports.submittedAccount, 'a1');
      expect(find.text('Сверка выписки'), findsOneWidget);
      expect(imports.confirms, 0);
      await tap(find.byTooltip('Назад'));
      expect(find.byType(AccountsScreen), findsOneWidget);
    },
  );

  for (final mobile in [true, false]) {
    testWidgets(
      'account opens only its own history and back returns to accounts (mobile $mobile)',
      (tester) async {
        accounts.items.addAll(const [
          AccountSummary(
            id: 'a1',
            name: 'Cash',
            type: 'cash',
            currency: 'AMD',
            currentBalance: '150',
          ),
          AccountSummary(
            id: 'a2',
            name: 'Cash',
            type: 'cash',
            currency: 'AMD',
            currentBalance: '230',
          ),
          AccountSummary(
            id: 'a3',
            name: 'Архив',
            type: 'bank',
            currency: 'AMD',
            isActive: false,
          ),
        ]);
        final transactions = MemoryTransactions();
        for (final account in accounts.items.take(2)) {
          transactions.entries.add(
            transactions.entry(
              account.id,
              TransactionInput(
                accountId: account.id,
                categoryId: 'food',
                type: 'expense',
                date: '2024-01-02',
                amount: '10',
                currency: 'AMD',
                accountAmount: '10',
                accountCurrency: 'AMD',
                description: 'Покупка ${account.id}',
              ),
            ),
          );
        }
        await openAccounts(tester, transactions: transactions);
        if (mobile) {
          tester.view.physicalSize = const Size(390, 844);
          await tester.pumpAndSettle();
        }
        final router = GoRouter.of(tester.element(find.byType(AppShell)));
        AppTab? selectedTab() => mobile
            ? tester
                  .widget<FloatingNavBar>(find.byType(FloatingNavBar))
                  .selected
            : tester
                  .widget<DesktopSidebar>(find.byType(DesktopSidebar))
                  .selected;

        expect(selectedTab(), AppTab.accounts);
        await tester.tap(
          mobile ? find.text('230.00 AMD') : find.text('Cash').last,
        );
        await tester.pumpAndSettle();
        expect(selectedTab(), AppTab.transactions);
        expect(find.text('История операций · 1'), findsOneWidget);
        expect(find.text('Покупка a2'), findsOneWidget);
        expect(find.text('Покупка a1'), findsNothing);
        expect(find.text('Все операции'), findsNothing);
        Future<void> checkNew(String? id, String? currency) async {
          await tester.tap(
            mobile
                ? find.byTooltip('Добавить операцию')
                : find.text('Добавить операцию'),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(ValueKey('account-$id')), findsOneWidget);
          expect(find.byKey(ValueKey('currency-$currency')), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }

        await checkNew('a2', 'AMD');
        router.pop();
        await tester.pumpAndSettle();
        expect(selectedTab(), AppTab.accounts);
        await tester.tap(find.text('Показать архивные'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Архив'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Архив'));
        await tester.pumpAndSettle();
        expect(selectedTab(), AppTab.transactions);
        expect(find.text('Архив'), findsWidgets);
        expect(find.text('История операций · 0'), findsOneWidget);
        await checkNew(null, null);
        expect(find.text('Покупка a1'), findsNothing);
        if (mobile) {
          await tester.tap(find.byTooltip('Счета'));
          await tester.pumpAndSettle();
          expect(selectedTab(), AppTab.accounts);
          expect(find.byType(AccountsScreen), findsOneWidget);
          expect(find.text('История операций · 0'), findsNothing);
        } else {
          await tester.tap(find.text('Сбросить фильтры'));
          await tester.pumpAndSettle();
          expect(find.text('История операций · 2'), findsOneWidget);
          expect(find.text('Все операции'), findsOneWidget);
        }
      },
    );
  }

  testWidgets('accounts remember the archive toggle until the user changes', (
    tester,
  ) async {
    await openAccounts(tester);
    final router = GoRouter.of(tester.element(find.byType(AppShell)));
    await tester.tap(find.text('Показать архивные'));
    await tester.pumpAndSettle();
    router.go('/dashboard');
    await tester.pumpAndSettle();
    router.go('/accounts');
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    auth.changeUser('new-user');
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
  });

  testWidgets('bank selection keeps its size while loading', (tester) async {
    final banks = Completer<List<Bank>>();
    await openAccounts(tester, banks: banks.future);
    await tester.tap(find.text('Добавить счёт'));
    await tester.pumpAndSettle();
    expect(find.byType(SkeletonField), findsOneWidget);
    expect(tester.getSize(find.byType(SkeletonField)).height, 56);
    expect(tester.takeException(), isNull);
    banks.complete([const Bank(id: 'bank-1', name: 'Ameria Bank')]);
    await tester.pumpAndSettle();
    expect(find.byType(SkeletonField), findsNothing);
    expect(find.text('Банк'), findsOneWidget);
  });

  testWidgets('creates a card with a bank and can change its type', (
    tester,
  ) async {
    await openAccounts(tester);
    await tester.tap(find.text('Добавить счёт'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Название'),
      'Карта 1234',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Банковская карта').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ameria Bank').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Последние 4 цифры карты'),
      '0141',
    );
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(accounts.lastInput!.type, 'card');
    expect(accounts.lastInput!.statementLast4, '0141');
    expect(accounts.lastInput!.toJson()['bank_id'], 'bank-1');
    expect(find.text('Карта · Ameria Bank'), findsOneWidget);
    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Банковский счёт').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(accounts.lastInput!.type, 'bank');
    expect(accounts.lastInput!.bankId, 'bank-1');
  });

  testWidgets(
    'creates and edits an exact balance and archives and restores an account',
    (tester) async {
      await openAccounts(tester);
      await tester.tap(find.text('Добавить счёт'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Название'),
        'Ameria',
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ameria Bank').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Начальный баланс'),
        '1,001',
      );
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Начальный баланс'),
            )
            .controller!
            .text,
        '0',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Начальный баланс'),
        '999999999999999999,99',
      );
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(accounts.lastInput!.initialBalance, '999999999999999999.99');
      expect(find.text('999 999 999 999 999 999.99 AMD'), findsOneWidget);
      await tester.tap(find.text('Изменить'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Название'),
        'Новая карта',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Начальный баланс'),
        '-0.01',
      );
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.text('Новая карта'), findsOneWidget);
      expect(find.text('-0.01 AMD'), findsOneWidget);
      await tester.tap(find.text('В архив'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Архивировать'));
      await tester.pumpAndSettle();
      expect(find.text('Новая карта'), findsNothing);
      await tester.tap(find.text('Показать архивные'));
      await tester.pumpAndSettle();
      expect(find.text('Новая карта'), findsOneWidget);
      await tester.tap(find.text('Восстановить'));
      await tester.pumpAndSettle();
      expect(accounts.items.single.isActive, isTrue);
    },
  );

  testWidgets('does not retain an account editing dialog after changing user', (
    tester,
  ) async {
    await openAccounts(tester);
    await tester.tap(find.text('Добавить счёт'));
    await tester.pumpAndSettle();
    expect(find.text('Новый счёт'), findsOneWidget);
    auth.changeUser('another-user');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Новый счёт'), findsNothing);
  });

  testWidgets('edits a stored balance with insignificant trailing zeros', (
    tester,
  ) async {
    accounts.items.add(
      const AccountSummary(
        id: 'legacy',
        name: 'Кошелёк',
        type: 'cash',
        currency: 'AMD',
        initialBalance: '12.3400',
        currentBalance: '12.3400',
      ),
    );
    await openAccounts(tester);
    expect(find.text('12.34 AMD'), findsOneWidget);
    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    expect(find.text('12.34'), findsOneWidget);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(accounts.lastInput!.initialBalance, '12.34');
  });

  testWidgets('long names and balances fit a narrow screen', (tester) async {
    await accounts.createAccount(
      const AccountInput(
        name: 'Счёт с очень длинным названием для проверки ширины экрана',
        type: 'cash',
        currency: 'AMD',
        initialBalance: '999999999999999999.99',
      ),
    );
    await openAccounts(tester);
    tester.view.physicalSize = const Size(390, 800);
    final router = GoRouter.of(tester.element(find.byType(AppShell)));
    router.go('/dashboard');
    await tester.pumpAndSettle();
    expect(find.text('999 999 999 999 999 999.99 AMD'), findsOneWidget);
    router.go('/accounts');
    await tester.pumpAndSettle();
    expect(find.text('999 999 999 999 999 999.99 AMD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saves primary currency in settings', (tester) async {
    await openAccounts(tester);
    GoRouter.of(tester.element(find.byType(AppShell))).go('/settings');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Основные'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AMD'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USD').last);
    await tester.pumpAndSettle();
    expect(currency.value, 'USD');
    expect(find.text('USD'), findsOneWidget);
  });
}
