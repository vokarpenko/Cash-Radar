import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/features/settings/categories_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:cash_radar/shared/category_badge.dart';
import 'package:cash_radar/features/settings/categories_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'support/fake_auth.dart';

class MemoryCategories implements CategoriesRepository {
  final List<TransactionCategory> categories = [
    const TransactionCategory(
      id: 'other',
      name: 'Прочие расходы',
      kind: 'expense',
    ),
    const TransactionCategory(id: 'food', name: 'Продукты', kind: 'expense'),
  ];

  @override
  Future<void> create(String name, String kind) async {
    categories.add(TransactionCategory(id: 'new', name: name, kind: kind));
  }

  @override
  Future<void> rename(String id, String name) async {
    final i = categories.indexWhere((item) => item.id == id);
    final old = categories[i];
    categories[i] = TransactionCategory(id: old.id, name: name, kind: old.kind);
  }
}

void main() {
  Future<void> openCategories(
    WidgetTester tester,
    MemoryCategories store,
    Size size,
  ) async {
    final auth = FakeAuth()..active = true;
    addTearDown(auth.controller.close);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          categoriesRepositoryProvider.overrideWithValue(store),
          baseCurrencyProvider.overrideWithBuild((_, _) async => 'AMD'),
          transactionCategoriesProvider.overrideWith(
            (ref) async => List.of(store.categories),
          ),
        ],
        child: CashRadarApp(auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/settings');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Категории и правила'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Категории и правила'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Категории'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'mobile keeps add visible and previews the saved income category',
    (tester) async {
      final store = MemoryCategories();
      for (var i = 0; i < 40; i++) {
        store.categories.add(
          TransactionCategory(id: 'e$i', name: 'Расход $i', kind: 'expense'),
        );
      }
      await openCategories(tester, store, const Size(384, 832));
      final add = find.text('Добавить категорию');
      expect(add.hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.shopping_basket_outlined), findsOneWidget);
      final list = find.descendant(
        of: find.byType(CategoriesDialog),
        matching: find.byType(ListView),
      );
      // Expand the sheet before scrolling the categories inside it.
      await tester.drag(list, const Offset(0, -350));
      await tester.pumpAndSettle();
      final before = tester.getCenter(add);
      await tester.drag(list, const Offset(0, -450));
      await tester.pumpAndSettle();
      expect(tester.getCenter(add), before);
      expect(find.text('Продукты').hitTestable(), findsNothing);
      expect(add.hitTestable(), findsOneWidget);
      expect(find.text('Доходы').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Доходы'));
      await tester.pumpAndSettle();
      expect(find.text('Категорий пока нет'), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.text('Доход'), findsOneWidget);
      final field = find.widgetWithText(TextFormField, 'Название');
      tester.view.viewInsets = const FakeViewPadding(bottom: 310);
      addTearDown(tester.view.resetViewInsets);
      await tester.enterText(field, 'Топливо');
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.local_gas_station_outlined), findsOneWidget);
      await tester.enterText(field, '  Зарплата  ');
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.local_gas_station_outlined), findsNothing);
      expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
      Color? badgeColor() {
        final badge = find.byWidgetPredicate(
          (widget) => widget is CategoryBadge && widget.name == 'Зарплата',
        );
        final background = tester.widget<DecoratedBox>(
          find.descendant(of: badge, matching: find.byType(DecoratedBox)),
        );
        return (background.decoration as BoxDecoration).color;
      }

      final preview = badgeColor();
      expect(preview, isNotNull);
      expect(find.text('Сохранить').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Сохранить'));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(store.categories.last.kind, 'income');
      expect(store.categories.last.name, 'Зарплата');
      expect(find.text('Зарплата').hitTestable(), findsOneWidget);
      expect(badgeColor(), preview);
      expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
    },
  );

  testWidgets('large text leaves categories usable on a narrow screen', (
    tester,
  ) async {
    await openCategories(tester, MemoryCategories(), const Size(320, 596));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Добавить категорию').hitTestable(), findsOneWidget);
    expect(find.text('Доходы').hitTestable(), findsOneWidget);
  });

  testWidgets('compact sheet keeps the add action in the header', (
    tester,
  ) async {
    await openCategories(tester, MemoryCategories(), const Size(360, 460));
    final add = find.byTooltip('Добавить категорию');
    expect(add.hitTestable(), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('Новая категория'), findsOneWidget);
  });

  testWidgets('creates and renames a category and rejects duplicate names', (
    tester,
  ) async {
    final store = MemoryCategories();
    await openCategories(tester, store, const Size(1200, 1000));
    await tester.tap(find.text('Добавить категорию'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Название'),
      'Продукты',
    );
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Такая категория уже есть'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Название'),
      'Питомец',
    );
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Питомец'), findsOneWidget);
    expect(store.categories.last.kind, 'expense');
    await tester.tap(find.byTooltip('Изменить Питомец'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Название'),
      'Животные',
    );
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Животные'), findsOneWidget);
    expect(store.categories.last.id, 'new');
    expect(
      tester
          .widget<IconButton>(
            find.descendant(
              of: find.widgetWithText(ListTile, 'Прочие расходы'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );
  });
}
