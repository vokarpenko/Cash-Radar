import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/features/settings/categories_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/main.dart';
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
  testWidgets('creates and renames a category and rejects duplicate names', (
    tester,
  ) async {
    final auth = FakeAuth()..active = true;
    final store = MemoryCategories();
    addTearDown(auth.controller.close);
    tester.view.physicalSize = const Size(1200, 1000);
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
    await tester.tap(find.text('Категории и правила'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Категории'));
    await tester.pumpAndSettle();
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
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Изменить Прочие расходы',
            ),
          )
          .onPressed,
      isNull,
    );
  });
}
