import 'dart:async';

import 'package:cash_radar/app/app_navigation.dart';
import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/desktop_sidebar.dart';
import 'package:cash_radar/app/floating_nav_bar.dart';
import 'package:cash_radar/app/theme_preference.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/auth/auth_screen.dart';
import 'package:cash_radar/features/dashboard/dashboard_screen.dart';
import 'package:cash_radar/main.dart';
import 'package:cash_radar/shared/loading_skeleton.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/features/settings/categories_dialog.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  Future<int> categorizeGroup(
    List<TransactionEntry> entries,
    String categoryId,
  ) async => 0;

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
  Future<TransactionEntry?> loadTransaction(String id) async => null;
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

  testOrdinaryWidget('translation language can be changed in mobile settings', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsRepositoryProvider.overrideWithValue(accounts),
          currencyRepositoryProvider.overrideWithValue(FakeCurrency()),
          transactionsRepositoryProvider.overrideWithValue(EmptyTransactions()),
        ],
        child: CashRadarApp(auth: auth, themePreferences: prefs),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Основные'));
    await tester.pumpAndSettle();
    expect(find.text('Перевод армянских описаний'), findsOneWidget);
    await tester.tap(find.text('EN'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.widgetWithText(MenuItemButton, 'Английский'),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Русский').last);
    await tester.pumpAndSettle();
    expect(
      prefs.getString('cashradar.translate_armenian_language.test-user'),
      'ru',
    );
    expect(find.text('RU'), findsOneWidget);
    await tester.tap(find.text('RU'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.widgetWithText(MenuItemButton, 'Русский'),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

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
    final bar = find.byType(DesktopSidebar);
    Finder item(String label) =>
        find.descendant(of: bar, matching: find.text(label));
    Finder row(String label) =>
        find.ancestor(of: item(label), matching: find.byType(InkWell));
    Material background(String label) => tester.widget<Material>(
      find.ancestor(of: row(label), matching: find.byType(Material)).first,
    );
    expect(tester.getRect(bar), const Rect.fromLTWH(0, 0, 240, 600));
    expect(tester.getTopLeft(row('Обзор')), const Offset(16, 88));
    expect(tester.getSize(row('Обзор')).width, 208);
    expect(tester.getBottomLeft(row('Настройки')).dy, 580);
    expect(background('Обзор').color, const Color(0xffffd600));
    expect(background('Счета').color, Colors.transparent);
    expect(
      tester.widget<InkWell>(row('Счета')).hoverColor,
      Colors.black.withValues(alpha: .04),
    );
    final buttons = find.descendant(of: bar, matching: find.byType(InkWell));
    expect(buttons, findsNWidgets(6));
    for (final button in tester.widgetList<InkWell>(buttons)) {
      expect(button.mouseCursor, SystemMouseCursors.click);
    }
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(FloatingNavBar), findsNothing);
    expect(item('CashRadar'), findsOneWidget);
    expect(item('CR'), findsOneWidget);
    expect(item('Настройки'), findsOneWidget);
    expect(item('Тёмная тема'), findsNothing);
    for (final tab in AppTab.values) {
      expect(item(tab.label), findsOneWidget);
    }
    expect(find.byType(DashboardScreen), findsOneWidget);
    await tester.tap(item('Операции'));
    await tester.pumpAndSettle();
    expect(tester.widget<DesktopSidebar>(bar).selected, AppTab.transactions);
    expect(background('Операции').color, const Color(0xffffd600));
    expect(background('Обзор').color, Colors.transparent);
    expect(find.text('История операций · 0'), findsOneWidget);
    await tester.tap(item('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
    expect(tester.widget<DesktopSidebar>(bar).selected, isNull);
    await tester.tap(find.text('Тёмная тема'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(bar)).brightness, Brightness.dark);
    expect(
      tester.widget<InkWell>(row('Счета')).hoverColor,
      Colors.white.withValues(alpha: .06),
    );
    await tester.tap(item('Обзор'));
    await tester.pumpAndSettle();
    expect(find.byType(DashboardScreen), findsOneWidget);
  });

  testOrdinaryWidget(
    'desktop reports history entries and restores settings in both directions',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final history = <RouteInformation>[];
      messenger.setMockMethodCallHandler(SystemChannels.navigation, (
        call,
      ) async {
        if (call.method == 'routeInformationUpdated') {
          final data = call.arguments as Map;
          if (data['replace'] == true && history.isNotEmpty) {
            history.removeLast();
          }
          history.add(
            RouteInformation(
              uri: Uri.parse(data['uri'] as String),
              state: data['state'],
            ),
          );
        }
        return null;
      });
      addTearDown(
        () =>
            messenger.setMockMethodCallHandler(SystemChannels.navigation, null),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final bar = find.byType(DesktopSidebar);
      final sidebar = tester.element(bar);
      final router = GoRouter.of(sidebar);

      Future<void> tap(String title) async {
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(tester.element(bar), same(sidebar));
        expect(find.byType(AppBar), findsNothing);
      }

      await tap('Операции');
      await tap('Настройки');
      expect(find.text('Основная валюта'), findsOneWidget);
      await tap('Категории и правила');
      await tap('Категории');
      expect(find.byType(CategoriesDialog), findsOneWidget);
      expect(history.map((e) => e.uri.path), [
        '/dashboard',
        '/transactions',
        '/settings',
        '/settings/categories',
        '/settings/categories/list',
      ]);
      final entries = history.toList();
      Future<void> restore(int index) async {
        await router.routeInformationProvider.didPushRouteInformation(
          entries[index],
        );
        await tester.pumpAndSettle();
        expect(
          router.routerDelegate.currentConfiguration.uri,
          entries[index].uri,
        );
        expect(tester.element(bar), same(sidebar));
      }

      await restore(3);
      expect(find.byType(CategoriesDialog), findsNothing);
      expect(find.text('Правила категорий'), findsOneWidget);
      await restore(2);
      expect(find.text('Основная валюта'), findsOneWidget);
      await restore(1);
      expect(find.text('История операций · 0'), findsOneWidget);
      await restore(2);
      await restore(3);
      await restore(4);
      expect(find.byType(CategoriesDialog), findsOneWidget);
      expect(history, entries);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/settings/categories',
      );
      for (final item in SettingsSection.values) {
        await tap(item.title);
        expect(router.routeInformationProvider.value.uri.path, item.location);
        expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, item.title))
              .selected,
          isTrue,
        );
      }
    },
  );

  testOrdinaryWidget('a cold settings link survives startup and resizing', (
    tester,
  ) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue =
        '/settings/categories';
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(768, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(StartupApp(initialize: () async => app()));
    await tester.pumpAndSettle();
    expect(find.text('Правила категорий'), findsOneWidget);
    expect(find.byType(DesktopSidebar), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    tester.view.physicalSize = const Size(390, 800);
    await tester.pumpAndSettle();
    expect(find.byType(DesktopSidebar), findsNothing);
    expect(find.byType(FloatingNavBar), findsNothing);
    expect(find.text('Правила категорий'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
  });

  testOrdinaryWidget(
    'a narrow category link opens a sheet over its parent section',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final router = GoRouter.of(tester.element(find.byType(AppShell)));
      await router.routeInformationProvider.didPushRouteInformation(
        RouteInformation(uri: Uri.parse('/settings/categories/list')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(CategoriesDialog), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/settings/categories',
      );
      expect(find.text('Правила категорий'), findsOneWidget);
    },
  );

  testOrdinaryWidget(
    'sign-in preserves the report date and category in the URL',
    (tester) async {
      auth.active = false;
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final router = GoRouter.of(tester.element(find.byType(AuthScreen)));
      final report = Uri(
        path: '/transactions',
        queryParameters: {
          'from': '2026-01-01',
          'to': '2026-01-31',
          'category': 'food',
          'categoryName': 'Еда и кафе',
        },
      );
      router.go(report.toString());
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.queryParameters['from'],
        report.toString(),
      );
      await auth.signIn('person@example.com', 'password123');
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri, report);
      expect(find.text('История операций · 0'), findsOneWidget);
    },
  );

  testOrdinaryWidget('keeps the active tab when resizing across 768 dp', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(767, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Операции'));
    await tester.pumpAndSettle();
    final mobile = find.byType(FloatingNavBar);
    final desktop = find.byType(DesktopSidebar);
    expect(tester.widget<FloatingNavBar>(mobile).selected, AppTab.transactions);
    expect(desktop, findsNothing);
    tester.view.physicalSize = const Size(768, 700);
    await tester.pumpAndSettle();
    expect(mobile, findsNothing);
    expect(
      tester.widget<DesktopSidebar>(desktop).selected,
      AppTab.transactions,
    );
    expect(find.byType(AppBar), findsNothing);
    tester.view.physicalSize = const Size(767, 700);
    await tester.pumpAndSettle();
    expect(desktop, findsNothing);
    expect(tester.widget<FloatingNavBar>(mobile).selected, AppTab.transactions);
    expect(find.byTooltip('Настройки'), findsOneWidget);
  });

  testOrdinaryWidget('sidebar actions stay accessible in a short window', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 320);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final sidebar = find.byType(DesktopSidebar);
    final settings = find.text('Настройки');
    expect(settings.hitTestable(), findsNothing);
    await tester.drag(sidebar, const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(settings.hitTestable(), findsOneWidget);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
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
    expect(find.byType(FloatingNavBar), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.byType(FloatingNavBar), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    final messenger = tester.binding.defaultBinaryMessenger;
    var clicks = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate' &&
          call.arguments == 'HapticFeedbackType.selectionClick') {
        clicks++;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tap(find.byTooltip('Радар'));
    await tester.pumpAndSettle();
    expect(clicks, 1);
    await tester.tap(find.byTooltip('Операции'));
    expect(clicks, 2);
    await tester.pumpAndSettle();
    expect(find.text('История операций · 0'), findsOneWidget);
    expect(find.byTooltip('Импорт'), findsOneWidget);
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
    expect(find.byType(FloatingNavBar), findsNothing);
    await tester.tap(find.text('Основные'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тёмная тема'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Тёмная тема'))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Категории и правила'));
    await tester.pumpAndSettle();
    expect(find.text('Правила категорий'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('Управление приложением и доступом'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('История операций · 0'), findsOneWidget);
    await tester.tap(find.byTooltip('Импорт'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(
      GoRouter.of(
        tester.element(find.byType(AppShell)),
      ).routeInformationProvider.value.uri.path,
      '/imports',
    );
    expect(
      tester.widget<FloatingNavBar>(find.byType(FloatingNavBar)).selected,
      AppTab.imports,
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
