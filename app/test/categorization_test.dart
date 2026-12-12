import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/features/categorization/rules_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'support/fake_auth.dart';

class FakeRules implements RulesRepository {
  final List<CategoryRule> rules = [];
  int applied = 0;
  bool acbaOwnTransfers = false;
  bool alfaOwnTransfers = false;
  @override
  Future<RuleData> load() async => RuleData(
    List.of(rules),
    [],
    [],
    acbaOwnTransfers: acbaOwnTransfers,
    alfaOwnTransfers: alfaOwnTransfers,
  );
  @override
  Future<void> setAcbaOwnTransfers(bool enabled) async {
    acbaOwnTransfers = enabled;
  }

  @override
  Future<int> applyAcbaOwnTransfers({required bool preview}) async => 0;
  @override
  Future<void> setAlfaOwnTransfers(bool enabled) async {
    alfaOwnTransfers = enabled;
  }

  @override
  Future<int> applyAlfaOwnTransfers({required bool preview}) async => 0;
  @override
  Future<String> addRule({
    required String kind,
    required String matchType,
    required String pattern,
    required String categoryId,
    required int priority,
  }) async {
    rules.add(
      CategoryRule(
        id: 'r1',
        kind: kind,
        matchType: matchType,
        pattern: pattern,
        categoryId: categoryId,
        priority: priority,
        enabled: true,
      ),
    );
    return 'r1';
  }

  @override
  Future<int> applyRule(String id, {required bool preview}) async {
    if (!preview) applied++;
    return 2;
  }

  @override
  Future<void> updateTransactionWithRule(
    String id,
    TransactionInput input,
    String pattern,
    String matchType,
  ) async {}

  @override
  Future<void> setRuleEnabled(String id, bool enabled) async {}
  @override
  Future<void> deleteRule(String id) async {
    rules.removeWhere((r) => r.id == id);
  }

  @override
  Future<void> addAlias({
    required String kind,
    required String alias,
    required String canonicalName,
    String? categoryId,
  }) async {}
  @override
  Future<void> deleteAlias(String id) async {}
  @override
  Future<void> deleteMemory(String id) async {}
}

void main() {
  testWidgets('creates and removes a prioritized merchant rule', (
    tester,
  ) async {
    final auth = FakeAuth()..active = true, repo = FakeRules();
    addTearDown(auth.controller.close);
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rulesRepositoryProvider.overrideWithValue(repo),
          baseCurrencyProvider.overrideWithBuild((_, _) async => 'AMD'),
          transactionCategoriesProvider.overrideWith(
            (ref) async => [
              const TransactionCategory(
                id: 'food',
                name: 'Рестораны',
                kind: 'expense',
              ),
            ],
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
    await tester.tap(find.text('Правила категорий'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Свои переводы ACBA через мобильный банк'));
    await tester.pumpAndSettle();
    expect(repo.acbaOwnTransfers, isTrue);
    expect(find.text('Применить к прошлым операциям ACBA'), findsOneWidget);
    await tester.ensureVisible(find.text('Свои переводы Альфа-Банка'));
    await tester.tap(find.text('Свои переводы Альфа-Банка'));
    await tester.pumpAndSettle();
    expect(repo.alfaOwnTransfers, isTrue);
    expect(
      find.text('Применить к прошлым операциям Альфа-Банка'),
      findsOneWidget,
    );
    await tester.tap(find.text('Добавить правило'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Название или часть названия'),
      'Synthetic Cafe',
    );
    await tester.tap(
      find.widgetWithText(DropdownButtonFormField<String>, 'Категория'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рестораны').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Применить к существующим операциям'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Категория изменится у 2'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(repo.applied, 0);
    expect(repo.rules.single.pattern, 'Synthetic Cafe');
    expect(repo.rules.single.priority, 100);
    expect(find.text('Synthetic Cafe → Рестораны'), findsOneWidget);
    await tester.tap(find.byTooltip('Применить правило к операциям'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(repo.applied, 1);
    await tester.tap(find.byTooltip('Удалить правило'));
    await tester.pumpAndSettle();
    expect(repo.rules, isEmpty);
    expect(find.text('Правил пока нет.'), findsOneWidget);
  });
}
