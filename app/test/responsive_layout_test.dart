import 'dart:async';

import 'package:cash_radar/features/transfers/armenian_transfers.dart';
import 'package:cash_radar/features/dashboard/expense_chart.dart';
import 'package:cash_radar/features/dashboard/radar_attention_data.dart';
import 'package:cash_radar/features/dashboard/radar_data.dart';
import 'package:cash_radar/features/dashboard/radar_insights_provider.dart';
import 'package:cash_radar/features/dashboard/radar_insights.dart';
import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/desktop_sidebar.dart';
import 'package:cash_radar/app/floating_nav_bar.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/accounts/accounts_screen.dart';
import 'package:cash_radar/features/analytics/analytics_screen.dart';
import 'package:cash_radar/features/dashboard/dashboard_screen.dart';
import 'package:cash_radar/features/imports/imports_screen.dart';
import 'package:cash_radar/features/transactions/transactions_screen.dart';
import 'package:cash_radar/features/analytics/analytics_repository.dart';
import 'package:cash_radar/features/analytics/period_report.dart';
import 'package:cash_radar/features/imports/import_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/features/transactions/notification_matches_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'analytics_test.dart'
    show MemoryAnalytics, MemoryCurrency, MemoryPeriodReport;
import 'import_management_test.dart' show ImportAccounts, MemoryImports;
import 'support/fake_auth.dart';
import 'transaction_management_test.dart'
    show MemoryNotificationMatches, MemoryTransactions;

class _LongAccounts extends ImportAccounts {
  @override
  Future<List<AccountSummary>> loadAccounts() async => [
    AccountSummary(
      id: 'long',
      name: List.filled(7, 'Основной банковский счёт').join(' '),
      type: 'cash',
      currency: 'AMD',
    ),
  ];
}

class _ManyAccounts extends ImportAccounts {
  @override
  Future<List<AccountSummary>> loadAccounts() async => List.generate(
    20,
    (index) => AccountSummary(
      id: '$index',
      name: 'Счёт $index',
      type: 'cash',
      currency: 'AMD',
    ),
  );
}

void main() {
  for (final width in [360.0, 390.0]) {
    testWidgets('Radar balances stay in place after loading at $width', (
      tester,
    ) async {
      final auth = FakeAuth()..active = true;
      addTearDown(auth.controller.close);
      tester.view.physicalSize = Size(width, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final request = Completer<RadarData>();
      final attention = Completer<RadarAttentionData>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pendingTransfersProvider(
              'test-user',
            ).overrideWith((ref) async => []),
            accountsRepositoryProvider.overrideWithValue(_ManyAccounts()),
            currencyRepositoryProvider.overrideWithValue(MemoryCurrency()),
            radarInsightsLoaderProvider.overrideWithValue(
              (_) async => const [
                RadarInsight(
                  InsightKind.budget,
                  'Еда',
                  'Потрачено 90% бюджета на месяц.',
                  [],
                ),
                RadarInsight(
                  InsightKind.small,
                  'Мелкие расходы',
                  'С начала месяца 12 операций.',
                  [],
                ),
              ],
            ),
            radarLoaderProvider.overrideWithValue((_, _) => request.future),
            radarAttentionLoaderProvider.overrideWithValue(
              (_, _) => attention.future,
            ),
          ],
          child: CashRadarApp(auth: auth),
        ),
      );
      await tester.pumpAndSettle();
      // Scroll past the chart to measure balances below the calendar.
      await tester.drag(
        find.byType(ExpenseChartSkeleton),
        const Offset(0, -510),
      );
      await tester.pumpAndSettle();
      final skeleton = tester.getRect(find.byType(ExpenseChartSkeleton));
      final balances = tester.getTopLeft(find.text('На счетах'));
      attention.complete(
        const RadarAttentionData(
          notifications: 12,
          categories: 2,
          statements: [],
        ),
      );
      request.complete(
        RadarData.fromEvents(
          DateTime.utc(2026, 12, 25),
          'AMD',
          [
            for (final month in [11, 12])
              {
                'transaction_date': '2026-$month-01',
                'transaction_type': 'expense',
                'category_id': 'a',
                'category_name': 'Еда',
                'currency': 'AMD',
                'amount': month == 11 ? '199000.00' : '153679.38',
              },
          ],
          rates: width == 360
              ? ExchangeRates(values: {'AMD': '1'}, asOf: DateTime.utc(2026))
              : null,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);
      expect(tester.getRect(find.byType(ExpenseChart)), skeleton);
      expect(tester.getTopLeft(find.text('На счетах')), balances);
      final card = find.ancestor(
        of: find.text('На счетах'),
        matching: find.byType(Card),
      );
      expect(card, findsOneWidget);
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(find.text('На счетах'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountsScreen), findsOneWidget);
    });
  }

  testWidgets(
    'wide tabs restore independent offsets after cached data expires',
    (tester) async {
      final auth = FakeAuth()..active = true;
      addTearDown(auth.controller.close);
      tester.view.physicalSize = const Size(1600, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountsRepositoryProvider.overrideWithValue(_ManyAccounts()),
            analyticsRepositoryProvider.overrideWithValue(MemoryAnalytics()),
            periodReportRepositoryProvider.overrideWithValue(
              MemoryPeriodReport(),
            ),
            currencyRepositoryProvider.overrideWithValue(MemoryCurrency()),
            transactionsRepositoryProvider.overrideWithValue(
              MemoryTransactions(),
            ),
          ],
          child: CashRadarApp(auth: auth),
        ),
      );
      await tester.pumpAndSettle();
      Future<ScrollPosition> open(String label, Type screen) async {
        final destination = find.descendant(
          of: find.byType(DesktopSidebar),
          matching: find.text(label),
        );
        await Scrollable.ensureVisible(
          tester.element(destination),
          alignment: .5,
        );
        await tester.pumpAndSettle();
        await tester.tap(destination);
        await tester.pumpAndSettle();
        return tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(screen),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
      }

      final tabs = [
        ('Обзор', DashboardScreen, 100.0),
        ('Аналитика', AnalyticsScreen, 720.0),
        ('Счета', AccountsScreen, 480.0),
        ('Операции', TransactionsScreen, 90.0),
      ];
      for (final (label, screen, offset) in tabs) {
        final position = await open(label, screen);
        position.jumpTo(offset);
        await tester.pumpAndSettle();
        expect(position.pixels, closeTo(offset, 0.1), reason: label);
      }
      await tester.pump(const Duration(minutes: 11));
      await tester.pumpAndSettle();
      for (final (label, screen, offset) in tabs) {
        final position = await open(label, screen);
        expect(position.pixels, closeTo(offset, 0.1), reason: label);
      }
    },
  );

  for (final (path, screen) in [
    ('dashboard', DashboardScreen),
    ('accounts', AccountsScreen),
    ('analytics', AnalyticsScreen),
    ('transactions', TransactionsScreen),
    ('imports', ImportsScreen),
  ]) {
    testWidgets(
      '$path scrolls from either margin and only once in the center',
      (tester) async {
        final auth = FakeAuth()..active = true;
        addTearDown(auth.controller.close);
        tester.view.physicalSize = const Size(2000, 300);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountsRepositoryProvider.overrideWithValue(_ManyAccounts()),
              analyticsRepositoryProvider.overrideWithValue(MemoryAnalytics()),
              periodReportRepositoryProvider.overrideWithValue(
                MemoryPeriodReport(),
              ),
              currencyRepositoryProvider.overrideWithValue(MemoryCurrency()),
              importsRepositoryProvider.overrideWithValue(
                MemoryImports()..prepared = true,
              ),
              transactionsRepositoryProvider.overrideWithValue(
                MemoryTransactions(),
              ),
            ],
            child: CashRadarApp(auth: auth),
          ),
        );
        await tester.pumpAndSettle();
        GoRouter.of(tester.element(find.byType(AppShell))).go('/$path');
        await tester.pumpAndSettle();
        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(screen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
        for (final x in [300.0, 1900.0, 1000.0]) {
          scrollable.position.jumpTo(0);
          await tester.pump();
          tester.binding.handlePointerEvent(
            PointerScrollEvent(
              position: Offset(x, 150),
              scrollDelta: const Offset(0, 80),
              kind: PointerDeviceKind.mouse,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            scrollable.position.pixels,
            closeTo(80, 0.01),
            reason: '$path at $x',
          );
        }
      },
    );
  }
  for (final (path, screen) in [
    ('dashboard', DashboardScreen),
    ('accounts', AccountsScreen),
    ('analytics', AnalyticsScreen),
    ('imports', ImportsScreen),
  ]) {
    testWidgets('$path reaches the navigation bar and retains bottom spacing', (
      tester,
    ) async {
      final auth = FakeAuth()..active = true;
      addTearDown(auth.controller.close);
      tester.view.physicalSize = const Size(390, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            radarInsightsLoaderProvider.overrideWithValue(
              (_) async => const [],
            ),
            radarLoaderProvider.overrideWithValue(
              (_, currency) async =>
                  RadarData.fromEvents(DateTime.utc(2026, 12, 20), currency, [
                    for (final month in [11, 12])
                      {
                        'transaction_date': '2026-$month-01',
                        'transaction_type': 'expense',
                        'category_id': 'a',
                        'category_name': 'Еда',
                        'currency': currency,
                        'amount': '100.00',
                      },
                  ]),
            ),
            accountsRepositoryProvider.overrideWithValue(_ManyAccounts()),
            analyticsRepositoryProvider.overrideWithValue(MemoryAnalytics()),
            periodReportRepositoryProvider.overrideWithValue(
              MemoryPeriodReport(),
            ),
            currencyRepositoryProvider.overrideWithValue(MemoryCurrency()),
            importsRepositoryProvider.overrideWithValue(
              MemoryImports()..history = List.filled(8, MemoryImports().batch),
            ),
            transactionsRepositoryProvider.overrideWithValue(
              MemoryTransactions(),
            ),
          ],
          child: CashRadarApp(auth: auth),
        ),
      );
      await tester.pumpAndSettle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/$path');
      await tester.pumpAndSettle();
      final list = find
          .descendant(
            of: find.byType(screen),
            matching: find.byWidgetPredicate((widget) => widget is ScrollView),
          )
          .first;
      final bar = find.byType(FloatingNavBar);
      expect(tester.getBottomLeft(list).dy, tester.getBottomLeft(bar).dy);
      final scrollable = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      if (tester.widget<ScrollView>(list) case final ListView view) {
        expect(view.padding, const EdgeInsets.only(bottom: 98));
      } else {
        final view = tester.widget<CustomScrollView>(list);
        final spacer = view.slivers.last as SliverToBoxAdapter;
        expect((spacer.child! as SizedBox).height, 98);
      }
    });
  }
  testWidgets('accounts scroll when the mouse is beside the centered list', (
    tester,
  ) async {
    final auth = FakeAuth()..active = true;
    addTearDown(auth.controller.close);
    tester.view.physicalSize = const Size(2000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsRepositoryProvider.overrideWithValue(_ManyAccounts()),
        ],
        child: CashRadarApp(auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/accounts');
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(AccountsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    for (final x in [300.0, 1900.0]) {
      final before = scrollable.position.pixels;
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: Offset(x, 350),
          scrollDelta: const Offset(0, 200),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(before));
    }
  });

  testWidgets('an open dialog blocks scrolling the underlying page', (
    tester,
  ) async {
    final auth = FakeAuth()..active = true;
    addTearDown(auth.controller.close);
    tester.view.physicalSize = const Size(2000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsRepositoryProvider.overrideWithValue(_ManyAccounts()),
        ],
        child: CashRadarApp(auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/accounts');
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(AccountsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('Добавить счёт'));
    await tester.pumpAndSettle();
    expect(find.text('Новый счёт'), findsOneWidget);
    tester.binding.handlePointerEvent(
      const PointerScrollEvent(
        position: Offset(1900, 350),
        scrollDelta: Offset(0, 200),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, 0);
  });
  for (final (size, factor) in [
    (const Size(768, 580), 1.0),
    (const Size(880, 340), 1.0),
    (const Size(740, 370), 2.0),
    (const Size(320, 620), 2.0),
  ]) {
    for (final path in [
      'dashboard',
      'accounts',
      'transactions',
      'analytics',
      'imports',
      'settings',
    ]) {
      testWidgets('$path at ${size.width} × ${size.height} (text $factor)', (
        tester,
      ) async {
        final auth = FakeAuth()..active = true;
        addTearDown(auth.controller.close);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = factor;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              notificationMatchesRepositoryProvider.overrideWithValue(
                MemoryNotificationMatches(),
              ),
              accountsRepositoryProvider.overrideWithValue(_LongAccounts()),
              analyticsRepositoryProvider.overrideWithValue(MemoryAnalytics()),
              periodReportRepositoryProvider.overrideWithValue(
                MemoryPeriodReport(),
              ),
              currencyRepositoryProvider.overrideWithValue(MemoryCurrency()),
              importsRepositoryProvider.overrideWithValue(
                MemoryImports()..prepared = true,
              ),
              transactionsRepositoryProvider.overrideWithValue(
                MemoryTransactions(),
              ),
            ],
            child: CashRadarApp(auth: auth),
          ),
        );
        await tester.pumpAndSettle();
        GoRouter.of(tester.element(find.byType(AppShell))).go('/$path');
        await tester.pumpAndSettle();
        if (factor == 2.0 && path == 'accounts') {
          final action = find.text('Добавить счёт');
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(find.text('Новый счёт'), findsOneWidget);
          final name = find.widgetWithText(TextFormField, 'Название');
          await tester.ensureVisible(name);
          await tester.showKeyboard(name);
          tester.view.viewInsets = const FakeViewPadding(bottom: 250);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
        }
        if (factor == 2.0 && path == 'transactions') {
          final action = size.width < 500
              ? find.byTooltip('Предварительные уведомления')
              : find.text('Уведомления');
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(find.text('Уведомления'), findsOneWidget);
        }
        if (factor == 2.0 && path == 'analytics') {
          final action = size.width < 560
              ? find.byTooltip('Установить бюджет')
              : find.text('Установить бюджет');
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(find.text('Установить бюджет'), findsWidgets);
        }
      });
    }
  }
}
