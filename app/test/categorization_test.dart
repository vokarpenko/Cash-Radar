import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/desktop_sidebar.dart';
import 'package:cash_radar/app/theme_preference.dart';
import 'package:cash_radar/features/categorization/ai_rules_repository.dart';
import 'package:cash_radar/features/categorization/rules_screen.dart';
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
  Future<String> saveRule({
    String? id,
    required String kind,
    required String matchType,
    required String pattern,
    required String categoryId,
    required int priority,
  }) async {
    rules.removeWhere((r) => r.id == id);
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
  Future<void> saveAlias({
    String? id,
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

class FakeAi implements AiRulesRepository {
  final reads = <AiList>[];
  final allowed = <String>[];
  final reviews = <bool>[];
  bool enabled = true;
  String category = 'food';

  @override
  Future<List<AiMerchant>> load(AiList list) async {
    reads.add(list);
    return switch (list) {
      AiList.matches => [
        AiMerchant(
          id: 'm',
          name: 'Coffee House',
          categoryId: category,
          kind: 'expense',
          enabled: enabled,
        ),
      ],
      AiList.suggestions => [
        if (reviews.isEmpty)
          const AiMerchant(
            id: 'p',
            name: 'Cafe',
            categoryId: 'food',
            kind: 'expense',
            confidence: .73,
          ),
      ],
      AiList.skipped => [
        if (allowed.isEmpty)
          const AiMerchant(id: 's', name: 'Incoming ABC', kind: 'income'),
      ],
    };
  }

  @override
  Future<void> allowRetry(String id) async => allowed.add(id);
  @override
  Future<void> review(String id, {required bool accept}) async =>
      reviews.add(accept);
  @override
  Future<void> changeCategory(String id, String categoryId) async =>
      category = categoryId;
  @override
  Future<void> setEnabled(String id, bool value) async => enabled = value;
  @override
  Future<void> deleteMatch(String id) async {}
}

Future<GoRouter> openRules(
  WidgetTester tester,
  FakeRules repo,
  FakeAi ai, {
  String path = '/settings/categories/rules',
  double width = 390,
}) async {
  final auth = FakeAuth()..active = true;
  addTearDown(auth.controller.close);
  tester.view.physicalSize = Size(width, 820);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        rulesRepositoryProvider.overrideWithValue(repo),
        aiRulesRepositoryProvider.overrideWithValue(ai),
        baseCurrencyProvider.overrideWithBuild((_, _) async => 'AMD'),
        transactionCategoriesProvider.overrideWith(
          (ref) async => const [
            TransactionCategory(id: 'food', name: 'Рестораны', kind: 'expense'),
            TransactionCategory(id: 'cafe', name: 'Кофейни', kind: 'expense'),
            TransactionCategory(id: 'salary', name: 'Зарплата', kind: 'income'),
          ],
        ),
      ],
      child: CashRadarApp(auth: auth),
    ),
  );
  await tester.pumpAndSettle();
  final router = GoRouter.of(tester.element(find.byType(AppShell)));
  router.go(path);
  await tester.pumpAndSettle();
  return router;
}

void main() {
  for (final dark in [false, true]) {
    for (final (section, visibleItem, hiddenItem, filter) in [
      ('suggestions', 'Cafe', 'Cafe', 'Доходы'),
      ('matches', 'Coffee House', 'Coffee House', 'Выключенные'),
      ('skipped', 'Incoming ABC', 'Incoming ABC', 'Расходы'),
    ]) {
      testWidgets('filter menu on $section in ${dark ? 'dark' : 'light'} theme', (
        tester,
      ) async {
        await openRules(
          tester,
          FakeRules(),
          FakeAi(),
          path: '/settings/categories/rules/$section',
          width: 320,
        );
        if (dark) {
          await ProviderScope.containerOf(
            tester.element(find.byType(AppShell)),
          ).read(appDarkModeProvider.notifier).toggle();
          await tester.pumpAndSettle();
        }
        expect(find.text(visibleItem), findsOneWidget);
        final button = tester.widget<PopupMenuButton>(
          find.byWidgetPredicate(
            (widget) => widget is PopupMenuButton && widget.tooltip == 'Фильтр',
          ),
        );
        final theme = Theme.of(tester.element(find.byTooltip('Фильтр')));
        expect(button.color, theme.colorScheme.surface);
        expect(button.position, PopupMenuPosition.under);
        expect(
          (button.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(16),
        );
        await tester.tap(find.byTooltip('Фильтр'));
        await tester.pumpAndSettle();
        // Locate the item by its public widget type without referring to the private filter enum.
        final selectedItem = find.ancestor(
          of: find.text('Все'),
          matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        );
        final check = find.descendant(
          of: selectedItem,
          matching: find.byIcon(Icons.check_rounded),
        );
        expect(check, findsOneWidget);
        expect(tester.widget<Icon>(check).color, theme.colorScheme.primary);
        expect(
          find.text('Включённые'),
          section == 'matches' ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.text(filter));
        await tester.pumpAndSettle();
        expect(find.text(hiddenItem), findsNothing);
        expect(find.text('Совпадений нет'), findsOneWidget);
        await tester.tap(find.text('Сбросить фильтры'));
        await tester.pumpAndSettle();
        expect(find.text(visibleItem), findsOneWidget);
      });
    }
  }
  testWidgets(
    'mobile settings opens a page and returns through the rules menu',
    (tester) async {
      await openRules(
        tester,
        FakeRules(),
        FakeAi(),
        path: '/settings/categories',
      );
      await tester.tap(find.text('Правила категорий'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(RulesScreen), findsOneWidget);
      await tester.tap(find.text('Алиасы'));
      await tester.pumpAndSettle();
      expect(find.text('Алиасов пока нет.'), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('Свои переводы'), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.byType(RulesScreen), findsNothing);
      expect(find.text('Категории и правила'), findsOneWidget);
    },
  );

  testWidgets('editing a saved rule keeps its category and updates in place', (
    tester,
  ) async {
    final repo = FakeRules();
    await repo.saveRule(
      kind: 'expense',
      matchType: 'merchant_exact',
      pattern: 'Old Cafe',
      categoryId: 'cafe',
      priority: 250,
    );
    await openRules(
      tester,
      repo,
      FakeAi(),
      path: '/settings/categories/rules/manual',
    );
    await tester.tap(find.byTooltip('Действия: Old Cafe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Изменить правило'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Название или часть названия'),
      'New Cafe',
    );
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(repo.rules.single.categoryId, 'cafe');
    expect(repo.rules.single.priority, 250);
    expect(repo.rules.single.matchType, 'merchant_exact');
    expect(find.text('New Cafe'), findsOneWidget);
  });

  testWidgets(
    'mobile separates large lists and keeps search scoped to manual rules',
    (tester) async {
      final repo = FakeRules(), ai = FakeAi();
      repo.rules.addAll(
        List.generate(
          1200,
          (i) => CategoryRule(
            id: 'r$i',
            kind: 'expense',
            matchType: 'merchant_contains',
            pattern: 'Cafe $i',
            categoryId: i == 1199 ? 'cafe' : 'food',
            priority: 100,
            enabled: i != 1199,
          ),
        ),
      );
      await openRules(tester, repo, ai, width: 320);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('1200'), findsOneWidget);
      expect(find.text('AI-соответствия'), findsOneWidget);
      await tester.tap(find.text('Мои правила'));
      await tester.pumpAndSettle();
      expect(ai.reads, isEmpty);
      expect(find.text('Cafe 1199'), findsNothing);
      await tester.enterText(find.byType(TextField), 'кофейни');
      await tester.pumpAndSettle();
      expect(find.text('Cafe 1199'), findsOneWidget);
      expect(find.text('Cafe 1'), findsNothing);
      await tester.tap(find.byTooltip('Очистить поиск'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Фильтр'));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.text('Выключенные')));
      await tester.pumpAndSettle();
      expect(find.text('Cafe 1199'), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('Исправления'), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('Категории и правила'), findsOneWidget);
    },
  );

  testWidgets(
    'skipped merchant can seed an exact rule or explicitly permit retry',
    (tester) async {
      final repo = FakeRules(), ai = FakeAi();
      await openRules(
        tester,
        repo,
        ai,
        path: '/settings/categories/rules/skipped',
      );
      expect(find.text('Incoming ABC'), findsOneWidget);
      expect(ai.reads, [AiList.skipped]);
      await tester.tap(find.text('Создать правило'));
      await tester.pumpAndSettle();
      expect(find.text('Точное название'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Доход'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(DropdownButtonFormField<String>, 'Категория'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Зарплата').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(repo.rules.single.pattern, 'Incoming ABC');
      expect(repo.rules.single.kind, 'income');
      expect(repo.rules.single.matchType, 'merchant_exact');
      expect(ai.allowed, isEmpty);
      expect(find.textContaining('Есть своё правило'), findsOneWidget);
      expect(find.text('Создать правило'), findsNothing);
      await tester.tap(find.text('Разрешить повтор'));
      await tester.pumpAndSettle();
      expect(ai.allowed, isEmpty);
      await tester.tap(find.text('Разрешить'));
      await tester.pumpAndSettle();
      expect(ai.allowed, ['s']);
      expect(find.text('Пропущенных названий нет.'), findsOneWidget);
    },
  );

  testWidgets('desktop AI sections have their own URLs and actions', (
    tester,
  ) async {
    final ai = FakeAi();
    final router = await openRules(tester, FakeRules(), ai, width: 1400);
    expect(ai.reads, isEmpty);
    await tester.tap(find.text('Предложения AI'));
    await tester.pumpAndSettle();
    expect(
      router.routeInformationProvider.value.uri.path,
      '/settings/categories/rules/suggestions',
    );
    expect(find.text('Уверенность AI 73%'), findsOneWidget);
    await tester.tap(find.text('Принять'));
    await tester.pumpAndSettle();
    expect(ai.reviews, [true]);
    expect(find.text('Все предложения проверены.'), findsOneWidget);
    await tester.tap(find.text('AI-соответствия'));
    await tester.pumpAndSettle();
    expect(
      router.routeInformationProvider.value.uri.path,
      '/settings/categories/rules/matches',
    );
    expect(find.byType(DesktopSidebar), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(ai.enabled, isFalse);
    await tester.tap(find.byTooltip('Действия: Coffee House'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Изменить категорию'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кофейни'));
    await tester.pumpAndSettle();
    expect(ai.category, 'cafe');
    expect(find.text('Кофейни'), findsOneWidget);
  });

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
    expect(find.byType(RulesScreen), findsOneWidget);
    expect(find.byType(DesktopSidebar), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('Свои переводы'));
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
    await tester.tap(find.text('Мои правила'));
    await tester.pumpAndSettle();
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
    expect(find.text('Synthetic Cafe'), findsOneWidget);
    expect(find.text('Рестораны'), findsOneWidget);
    await tester.tap(find.byTooltip('Действия: Synthetic Cafe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Применить к операциям'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(repo.applied, 1);
    await tester.tap(find.byTooltip('Действия: Synthetic Cafe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить правило'));
    await tester.pumpAndSettle();
    expect(repo.rules, hasLength(1));
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(repo.rules, isEmpty);
    expect(find.text('Правил пока нет.'), findsOneWidget);
  });
}
