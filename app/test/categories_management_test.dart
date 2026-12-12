import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/app_theme.dart';
import 'package:cash_radar/features/settings/categories_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:cash_radar/shared/category_badge.dart';
import 'package:cash_radar/shared/category_colors.dart';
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

  test(
    'colors survive sorting, renaming, and adding an earlier alphabetic name',
    () {
      final items = List.generate(
        180,
        (index) => TransactionCategory(
          id: 'id$index',
          name: 'Категория ${index ~/ 2}',
          kind: index.isEven ? 'expense' : 'income',
          createdAt: DateTime.utc(2026, 1, 1, 0, 0, index ~/ 3),
        ),
      );
      final colors = CategoryColors(items);
      final used = <int>{};
      for (final item in items) {
        final color = colors.accent(item.name, item.kind, id: item.id);
        expect(used.add(color.toARGB32()), isTrue);
        expect(
          colors.accent('  ${item.name.toUpperCase()} ', item.kind),
          color,
        );
      }
      expect(used.contains(colors.next.toARGB32()), isFalse);
      final renamed = TransactionCategory(
        id: items.first.id,
        kind: items.first.kind,
        name: 'Ягоды',
        createdAt: items.first.createdAt,
      );
      final added = TransactionCategory(
        id: 'new',
        kind: 'income',
        name: 'Аванс',
        createdAt: DateTime.utc(2026, 2),
      );
      final updated = CategoryColors([
        added,
        ...items.skip(1).toList().reversed,
        renamed,
      ]);
      expect(updated.accent(added.name, added.kind), colors.next);
      for (final item in items) {
        expect(
          updated.accent(item.name, item.kind, id: item.id),
          colors.accent(item.name, item.kind),
        );
      }
      expect(
        updated.accent('Ягоды', 'expense'),
        colors.accent('Категория 0', 'expense'),
      );
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'category badges and next preview have distinct backgrounds in $brightness',
      (tester) async {
        final items = List.generate(
          48,
          (i) => TransactionCategory(
            id: '$i',
            name: 'Категория $i',
            kind: 'expense',
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              transactionCategoriesProvider.overrideWith((_) async => items),
            ],
            child: MaterialApp(
              theme: buildAppTheme(brightness),
              home: Scaffold(
                body: Wrap(
                  children: [
                    for (final item in items)
                      CategoryBadge.icon(item.name, kind: item.kind),
                    const CategoryBadge.icon(
                      'Новая',
                      kind: 'income',
                      previewNew: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final badges = find.descendant(
          of: find.byType(CategoryBadge),
          matching: find.byType(DecoratedBox),
        );
        final colors = tester
            .widgetList<DecoratedBox>(badges)
            .map((box) => (box.decoration as BoxDecoration).color!.toARGB32())
            .toSet();
        expect(colors, hasLength(items.length + 1));
      },
    );
  }

  testWidgets('dragging the header once dismisses a scrolled list', (
    tester,
  ) async {
    final store = MemoryCategories();
    for (var i = 0; i < 30; i++) {
      store.categories.add(
        TransactionCategory(id: 'e$i', name: 'Расход $i', kind: 'expense'),
      );
    }
    await openCategories(tester, store, const Size(390, 810));
    final list = find.descendant(
      of: find.byType(CategoriesDialog),
      matching: find.byType(ListView),
    );
    await tester.drag(list, const Offset(0, -520));
    await tester.pumpAndSettle();
    expect(find.text('Продукты').hitTestable(), findsNothing);
    await tester.drag(list, const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(find.byType(CategoriesDialog), findsOneWidget);
    await tester.drag(
      find.text('Категории').hitTestable(),
      const Offset(0, 125),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CategoriesDialog), findsNothing);
    expect(find.text('Правила категорий'), findsOneWidget);
  });

  testWidgets(
    'a short pull snaps back and a single swipe at the top closes the list',
    (tester) async {
      await openCategories(tester, MemoryCategories(), const Size(390, 810));
      final list = find.descendant(
        of: find.byType(CategoriesDialog),
        matching: find.byType(ListView),
      );
      final top = tester.getTopLeft(list);
      await tester.drag(list, const Offset(0, 42));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(list), top);
      await tester.fling(list, const Offset(0, 120), 900);
      await tester.pumpAndSettle();
      expect(find.byType(CategoriesDialog), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'one swipe with the keyboard open closes only the category editor',
    (tester) async {
      final store = MemoryCategories();
      await openCategories(tester, store, const Size(390, 810));
      await tester.tap(find.text('Добавить категорию'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 330);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.fling(
        find.byKey(const ValueKey('action-sheet-handle')).last,
        const Offset(0, 190),
        1000,
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Новая категория'), findsNothing);
      expect(find.byType(CategoriesDialog), findsOneWidget);
      expect(store.categories, hasLength(2));
    },
  );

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
