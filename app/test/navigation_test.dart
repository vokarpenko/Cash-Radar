import 'dart:async';

import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/theme_preference.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/auth/auth_screen.dart';
import 'package:cash_radar/features/dashboard/dashboard_screen.dart';
import 'package:cash_radar/main.dart';
import 'package:cash_radar/shared/loading_skeleton.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_auth.dart';

class ControlledAccounts implements AccountsRepository {
  final requests = <Completer<List<AccountSummary>>>[];
  @override
  Future<List<Bank>> loadBanks() async => [
    const Bank(id: 'b1', name: 'Ameria Bank'),
  ];
  @override
  Future<void> createAccount(AccountInput input) async {}
  @override
  Future<void> updateAccount(String id, AccountInput input) async {}
  @override
  Future<void> setActive(String id, bool active) async {}
  @override
  Future<List<AccountSummary>> loadAccounts() {
    final request = Completer<List<AccountSummary>>();
    requests.add(request);
    return request.future;
  }
}

class FakeCurrency implements CurrencyRepository {
  String value = 'AMD';
  @override
  Future<String> loadBaseCurrency() async => value;
  @override
  Future<void> saveBaseCurrency(String currency) async {
    value = currency;
  }
}

class EmptyTransactions implements TransactionsRepository {
  @override
  Future<List<PendingNotification>> loadPendingNotifications(
    String userId,
  ) async => [];
  @override
  Future<String> dismissNotification(String id) async => 'test-token';

  @override
  Future<void> restoreNotification(String id, String token) async {}

  @override
  Future<List<TransactionEntry>> loadTransactions() async => [];
  @override
  Future<List<TransactionCategory>> loadCategories() async => [];
  @override
  Future<void> createTransaction(TransactionInput input) async {}
  @override
  Future<void> updateTransaction(String id, TransactionInput input) async {}
  @override
  Future<void> deleteTransaction(String id) async {}
}

class ControlledTransactions extends EmptyTransactions {
  final requests = <Completer<List<TransactionEntry>>>[];

  @override
  Future<List<TransactionEntry>> loadTransactions() {
    final request = Completer<List<TransactionEntry>>();
    requests.add(request);
    return request.future;
  }
}

void main() {
  final ordinaryPlatform = TargetPlatformVariant({TargetPlatform.linux});
  void testOrdinaryWidget(String description, WidgetTesterCallback body) {
    testWidgets(description, body, variant: ordinaryPlatform);
  }

  late FakeAuth auth;
  late ControlledAccounts accounts;
  setUp(() {
    auth = FakeAuth()..active = true;
    accounts = ControlledAccounts();
  });
  tearDown(() => auth.controller.close());

  Widget app({TransactionsRepository? transactions}) => ProviderScope(
    overrides: [
      accountsRepositoryProvider.overrideWithValue(accounts),
      currencyRepositoryProvider.overrideWithValue(FakeCurrency()),
      transactionsRepositoryProvider.overrideWithValue(
        transactions ?? EmptyTransactions(),
      ),
    ],
    child: CashRadarApp(auth: auth),
  );

  testOrdinaryWidget('startup waits for session before showing the app', (
    tester,
  ) async {
    final initialization = Completer<Widget>();
    await tester.pumpWidget(
      StartupApp(initialize: () => initialization.future),
    );
    await tester.pump();
    expect(find.text('CashRadar'), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
    expect(find.byType(DashboardScreen), findsNothing);
    final logo = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName ==
              'assets/brand/startup_logo.png',
    );
    final center = tester.getCenter(logo);
    expect(center, tester.getCenter(find.byType(Scaffold)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getCenter(logo), center);
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, const Color(0xffffd000));

    initialization.complete(app());
    await tester.pumpAndSettle();
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
  });

  testOrdinaryWidget(
    'startup completes its animation before showing a ready app',
    (tester) async {
      await tester.pumpWidget(StartupApp(initialize: () async => app()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('CashRadar'), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.byType(DashboardScreen), findsOneWidget);
    },
  );

  test('restores the selected theme when the app starts again', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final before = ProviderContainer(
      overrides: [themePreferencesProvider.overrideWithValue(preferences)],
    );
    expect(before.read(appDarkModeProvider), isFalse);
    await before.read(appDarkModeProvider.notifier).toggle();
    before.dispose();
    await preferences.reload();

    final after = ProviderContainer(
      overrides: [themePreferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(after.dispose);
    expect(after.read(appDarkModeProvider), isTrue);
  });

  testOrdinaryWidget('navigates between sections on a wide screen', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(DashboardScreen), findsOneWidget);
    final router = GoRouter.of(tester.element(find.byType(AppShell)));
    router.go('/transactions');
    await tester.pumpAndSettle();
    expect(find.text('История операций · 0'), findsOneWidget);
    router.go('/settings');
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
    router.go('/dashboard');
    await tester.pumpAndSettle();
    expect(find.byType(DashboardScreen), findsOneWidget);
  });

  testOrdinaryWidget(
    'reuses fresh transactions and refreshes stale data in place',
    (tester) async {
      final transactions = ControlledTransactions();
      await tester.pumpWidget(app(transactions: transactions));
      await tester.pumpAndSettle();
      final router = GoRouter.of(tester.element(find.byType(AppShell)));
      final history = find.text('История операций · 0');

      router.go('/transactions');
      await tester.pumpAndSettle();
      transactions.requests.single.complete([]);
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);

      router.go('/accounts');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 1));
      router.go('/transactions');
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);
      expect(transactions.requests, hasLength(1));

      router.go('/accounts');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 1));
      expect(transactions.requests, hasLength(1));
      router.go('/transactions');
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);
      expect(transactions.requests, hasLength(2));

      transactions.requests.last.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);

      router.go('/accounts');
      await tester.pumpAndSettle();
      router.go('/transactions');
      await tester.pumpAndSettle();
      expect(transactions.requests, hasLength(3));
      transactions.requests.last.complete([
        const TransactionEntry(
          id: 'new-transaction',
          accountId: 'wallet',
          accountName: 'Кошелёк',
          accountActive: true,
          categoryId: 'food',
          categoryName: 'Еда',
          type: 'expense',
          date: '2026-01-15',
          amount: '12.00',
          currency: 'AMD',
          accountAmount: '12.00',
          accountCurrency: 'AMD',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('История операций · 1'), findsOneWidget);
    },
  );

  testOrdinaryWidget('protects a direct route and restores it after login', (
    tester,
  ) async {
    auth.active = false;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final router = GoRouter.of(tester.element(find.byType(AuthScreen)));
    router.go('/accounts');
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(AppShell), findsNothing);
    await auth.signIn('person@example.com', 'password123');
    await tester.pump();
    expect(accounts.requests, hasLength(1));
    accounts.requests.single.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Счетов пока нет'), findsOneWidget);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/accounts');
  });

  testOrdinaryWidget('ignores an external redirect after login', (
    tester,
  ) async {
    auth.active = false;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final router = GoRouter.of(tester.element(find.byType(AuthScreen)));
    router.go('/login?from=https%3A%2F%2Fexample.com');
    await tester.pumpAndSettle();
    await auth.signIn('person@example.com', 'password123');
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/dashboard');
  });

  testOrdinaryWidget('shows navigation on a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('Операции'));
    await tester.pumpAndSettle();
    expect(find.text('История операций · 0'), findsOneWidget);
    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    expect(find.text('Импорт'), findsOneWidget);
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.text('Категории и правила'));
    await tester.pumpAndSettle();
    expect(find.text('Правила категорий'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('История операций · 0'), findsOneWidget);
    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Импорт'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(
      GoRouter.of(
        tester.element(find.byType(AppShell)),
      ).routeInformationProvider.value.uri.path,
      '/imports',
    );
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      4,
    );
  });

  testOrdinaryWidget('accounts show loading, error, retry and real values', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/accounts');
    await tester.pump();
    expect(find.byType(SkeletonList), findsOneWidget);
    accounts.requests.single.completeError(Exception('private details'));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось загрузить счета'), findsOneWidget);
    expect(find.textContaining('private details'), findsNothing);
    await tester.tap(find.text('Повторить'));
    await tester.pump();
    expect(accounts.requests, hasLength(2));
    accounts.requests.last.complete([
      const AccountSummary(
        id: '1',
        name: 'Мой кошелёк',
        type: 'cash',
        currency: 'AMD',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Мой кошелёк'), findsOneWidget);
    expect(find.text('0.00 AMD'), findsOneWidget);
  });

  testOrdinaryWidget('accounts show an empty state', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/accounts');
    await tester.pump();
    accounts.requests.single.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Счетов пока нет'), findsOneWidget);
  });

  testOrdinaryWidget(
    'hides previous account data immediately when identity changes',
    (tester) async {
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/accounts');
      await tester.pump();
      accounts.requests.single.complete([
        const AccountSummary(
          id: '1',
          name: 'Личный счёт A',
          type: 'cash',
          currency: 'AMD',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Личный счёт A'), findsOneWidget);
      auth.changeUser('different-user');
      await tester.pump();
      expect(find.text('Личный счёт A'), findsNothing);
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(accounts.requests, hasLength(2));
      accounts.requests.last.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('Счетов пока нет'), findsOneWidget);
    },
  );

  testOrdinaryWidget('clears cached accounts while their tab is closed', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final router = GoRouter.of(tester.element(find.byType(AppShell)));
    accounts.requests.single.complete([
      const AccountSummary(
        id: '1',
        name: 'Личный счёт A',
        type: 'cash',
        currency: 'AMD',
      ),
    ]);
    await tester.pumpAndSettle();
    router.go('/transactions');
    await tester.pumpAndSettle();
    auth.changeUser('different-user');
    await tester.pumpAndSettle();
    expect(accounts.requests, hasLength(1));

    router.go('/accounts');
    await tester.pumpAndSettle();
    expect(find.text('Личный счёт A'), findsNothing);
    expect(find.byType(SkeletonList), findsOneWidget);
    expect(accounts.requests, hasLength(2));
    accounts.requests.last.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Счетов пока нет'), findsOneWidget);
  });
}
