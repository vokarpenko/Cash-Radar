import 'dart:async';

import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/floating_nav_bar.dart';
import 'package:cash_radar/features/transactions/category_groups.dart';
import 'package:cash_radar/features/transactions/transactions_screen.dart';
import 'package:cash_radar/features/transactions/pending_notifications_dialog.dart';
import 'package:cash_radar/features/transactions/notification_matches_repository.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/accounts/bank_icon.dart';
import 'package:cash_radar/features/transactions/notification_transaction_form.dart';
import 'package:cash_radar/features/categorization/rules_repository.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/features/transactions/armenian_translation.dart';
import 'package:cash_radar/shared/adaptive_dialog.dart';
import 'package:cash_radar/main.dart';
import 'package:cash_radar/shared/category_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:go_router/go_router.dart';
import 'support/fake_auth.dart';
import 'armenian_translation_test.dart' show FakeTranslationBackend;

class RecordingRules implements RulesRepository {
  String? pattern;
  String? matchType;
  TransactionInput? input;
  @override
  Future<void> updateTransactionWithRule(
    String id,
    TransactionInput input,
    String pattern,
    String matchType,
  ) async {
    this.input = input;
    this.pattern = pattern;
    this.matchType = matchType;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TransactionTestAccounts implements AccountsRepository {
  @override
  Future<List<AccountSummary>> loadAccounts() async => [
    const AccountSummary(id: 'a1', name: 'Cash', type: 'cash', currency: 'AMD'),
  ];
  @override
  Future<List<Bank>> loadBanks() async => [];
  @override
  Future<void> createAccount(AccountInput input) async {}
  @override
  Future<void> updateAccount(String id, AccountInput input) async {}
  @override
  Future<void> setActive(String id, bool active) async {}
}

class NotificationTestAccounts extends TransactionTestAccounts {
  @override
  Future<List<AccountSummary>> loadAccounts() async => [
    const AccountSummary(
      id: 'a1',
      name: 'AMD счёт',
      type: 'cash',
      currency: 'AMD',
    ),
    const AccountSummary(
      id: 'rub',
      name: 'RUB счёт',
      type: 'cash',
      currency: 'RUB',
    ),
    const AccountSummary(
      id: 'archived',
      name: 'Архивный AMD',
      type: 'cash',
      currency: 'AMD',
      isActive: false,
    ),
  ];
}

class WalletBankAccounts extends TransactionTestAccounts {
  @override
  Future<List<AccountSummary>> loadAccounts() async => [
    const AccountSummary(
      id: 'one',
      name: 'ACBA',
      type: 'card',
      currency: 'AMD',
      statementLast4: '1111',
      bankName: 'ACBA Bank',
    ),
    const AccountSummary(
      id: 'two',
      name: 'ACBA',
      type: 'card',
      currency: 'AMD',
      statementLast4: '2222',
      bankName: 'ACBA Bank',
    ),
    const AccountSummary(
      id: 'three',
      name: 'Ameria',
      type: 'card',
      currency: 'AMD',
      statementLast4: '2222',
      bankName: 'Ameria Bank',
    ),
  ];
}

class MemoryNotificationMatches implements NotificationMatchesRepository {
  bool autoAi = false;
  bool failAutoAi = false;
  int autoAiCalls = 0;
  @override
  Future<bool> autoAiEnabled(String owner) async => autoAi;
  @override
  Future<Map<String, dynamic>> categorizeNotifications(String owner) async {
    autoAiCalls++;
    if (failAutoAi) throw StateError('offline');
    return {
      'rules': 0,
      'suggestions': 0,
      'unrecognized': 0,
      'missing_categories': 0,
      'remaining': false,
    };
  }

  Completer<Map<String, NotificationCategorySuggestion>>? pendingSuggestions;
  @override
  Future<Map<String, NotificationCategorySuggestion>>
  categorySuggestions() async =>
      pendingSuggestions == null ? {} : await pendingSuggestions!.future;
  List<NotificationMatch> available = [];
  Completer<List<NotificationMatch>>? pendingCandidates;
  String? savedEvent;
  NotificationMatch? savedMatch;
  String? createdEvent, createdAccount, createdCategory;
  bool lastAllowDuplicate = false, duplicate = false;
  bool lastSuggested = false;
  void Function(String)? onCreated;
  String? suggestedAccountId;

  @override
  Future<String?> suggestedAccount(String eventId) async => suggestedAccountId;

  @override
  Future<void> createTransaction(
    String eventId,
    String accountId,
    String categoryId, {
    bool allowDuplicate = false,
    bool suggested = false,
  }) async {
    if (duplicate && !allowDuplicate) {
      throw const PostgrestException(
        message: 'Possible duplicate transaction',
        code: 'P0001',
      );
    }
    createdEvent = eventId;
    createdAccount = accountId;
    createdCategory = categoryId;
    lastSuggested = suggested;
    lastAllowDuplicate = allowDuplicate;
    onCreated?.call(eventId);
  }

  @override
  Future<List<NotificationMatch>> candidates(String eventId) async =>
      pendingCandidates == null ? available : await pendingCandidates!.future;

  @override
  Future<List<PendingNotification>> loadMatched(String userId) async =>
      matched();
  List<PendingNotification> Function() matched = () => [];

  @override
  Future<void> setMatch(String eventId, NotificationMatch? match) async {
    savedEvent = eventId;
    savedMatch = match;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryTransactions implements TransactionsRepository {
  @override
  Future<int> categorizeGroup(
    List<TransactionEntry> entries,
    String categoryId,
  ) async {
    categorized = entries.map((e) => e.id).toList();
    targetCategory = categoryId;
    return entries.length;
  }

  List<String> categorized = [];
  String? targetCategory;

  @override
  Future<List<PendingNotification>> loadPendingNotifications(
    String userId,
  ) async {
    pendingLoads++;
    return pendingRequest == null
        ? List.of(pending)
        : await pendingRequest!.future;
  }

  @override
  Future<String> dismissNotification(String id) async {
    if (failDismiss) throw Exception('dismiss failed');
    final item = pending.firstWhere((item) => item.id == id);
    final token = 'token-${_dismissGeneration++}';
    dismissed[id] = (item, token);
    pending.removeWhere((item) => item.id == id);
    return token;
  }

  @override
  Future<void> restoreNotification(String id, String token) async {
    if (failRestore || dismissed[id]?.$2 != token) {
      throw Exception('restore failed');
    }
    pending.add(dismissed.remove(id)!.$1);
  }

  final List<PendingNotification> pending = [];
  bool failDismiss = false;
  bool failRestore = false;
  int _dismissGeneration = 0;
  final Map<String, (PendingNotification, String)> dismissed = {};
  int pendingLoads = 0;
  Completer<List<PendingNotification>>? pendingRequest;

  final List<TransactionEntry> entries = [];
  TransactionInput? lastInput;
  Completer<List<TransactionEntry>>? pendingLoad;
  int transactionLoads = 0;
  @override
  Future<List<TransactionCategory>> loadCategories() async => [
    const TransactionCategory(id: 'food', name: 'Еда', kind: 'expense'),
    const TransactionCategory(id: 'salary', name: 'Зарплата', kind: 'income'),
  ];
  @override
  Future<TransactionEntry?> loadTransaction(String id) async =>
      entries.where((item) => item.id == id).firstOrNull;

  @override
  Future<List<TransactionEntry>> loadTransactions() async {
    transactionLoads++;
    return pendingLoad == null ? List.of(entries) : await pendingLoad!.future;
  }

  TransactionEntry entry(String id, TransactionInput input) => TransactionEntry(
    id: id,
    accountId: input.accountId,
    accountName: 'Cash',
    accountActive: true,
    categoryId: input.categoryId,
    categoryName: input.type == 'expense' ? 'Еда' : 'Зарплата',
    type: input.type,
    date: input.date,
    amount: input.amount,
    currency: input.currency,
    accountAmount: input.accountAmount,
    accountCurrency: input.accountCurrency,
    description: input.description,
  );
  @override
  Future<void> createTransaction(TransactionInput input) async {
    lastInput = input;
    entries.add(entry('t1', input));
  }

  @override
  Future<void> updateTransaction(String id, TransactionInput input) async {
    lastInput = input;
    entries[entries.indexWhere((e) => e.id == id)] = entry(id, input);
  }

  @override
  Future<void> deleteTransaction(String id) async {
    entries.removeWhere((e) => e.id == id);
  }
}

void main() {
  late FakeAuth auth;
  late MemoryTransactions repository;
  late MemoryNotificationMatches matches;
  setUp(() {
    auth = FakeAuth()..active = true;
    repository = MemoryTransactions();
    matches = MemoryNotificationMatches()
      ..onCreated = (id) =>
          repository.pending.removeWhere((item) => item.id == id);
  });
  tearDown(() => auth.controller.close());
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 1000),
    RecordingRules? rules,
    AccountsRepository? accounts,
    ArmenianTranslationController? translation,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsRepositoryProvider.overrideWithValue(
            accounts ?? TransactionTestAccounts(),
          ),
          transactionsRepositoryProvider.overrideWithValue(repository),
          notificationMatchesRepositoryProvider.overrideWithValue(matches),
          if (translation != null)
            armenianTranslationProvider.overrideWithValue(translation),
          if (rules != null) rulesRepositoryProvider.overrideWithValue(rules),
          if (rules != null)
            transactionCategoriesProvider.overrideWith(
              (ref) async => [
                const TransactionCategory(
                  id: 'food',
                  name: 'Еда',
                  kind: 'expense',
                ),
                const TransactionCategory(
                  id: 'pet',
                  name: 'Питомец',
                  kind: 'expense',
                ),
              ],
            ),
        ],
        child: CashRadarApp(auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/transactions');
    await tester.pumpAndSettle();
  }

  test(
    'merchant groups exclude unlinked own transfers in either bank field',
    () {
      TransactionEntry row(String id, String? merchant, String? description) =>
          TransactionEntry(
            id: id,
            accountId: 'a',
            accountName: 'Карта',
            accountActive: true,
            categoryId: 'other',
            categoryName: 'Прочие расходы',
            type: 'expense',
            date: '2026-12-15',
            amount: '12',
            currency: 'AMD',
            accountAmount: '12',
            accountCurrency: 'AMD',
            merchantName: merchant,
            description: description,
            needsCategoryReview: true,
            updatedAt: '2026-12-15 10:00:00+00',
          );
      const transfer =
          'Перевод собственных средств. Получатель указан в выписке';
      final groups = categoryGroups([
        for (final id in ['a', 'b']) ...[
          row('bank-$id', null, transfer),
          row('merchant-$id', transfer, null),
          row('mixed-$id', 'Кафе', 'Банк: ПЕРЕВОД   СОБСТВЕННЫХ\nСРЕДСТВ'),
          row('accounts-$id', 'Перевод между своими счетами', null),
          row('ameria-$id', 'Transfer of own funds', null),
          row(id, 'Кафе', 'Оплата картой'),
        ],
      ]);
      expect(groups.single.map((e) => e.id), ['a', 'b']);
    },
  );

  testWidgets('group review excludes manual edits and respects deselection', (
    tester,
  ) async {
    for (final id in ['a', 'b', 'c', 'manual']) {
      repository.entries.add(
        TransactionEntry.fromJson({
          'id': id,
          'account_id': 'a',
          'account_name': 'Карта',
          'account_active': true,
          'category_id': 'other',
          'category_name': 'Прочие расходы',
          'status': 'confirmed',
          'categorization_source': id == 'manual' ? 'manual' : 'fallback',
          'transaction_type': 'expense',
          'transaction_date': '2026-12-15',
          'amount': '12',
          'currency': 'AMD',
          'account_amount': '12',
          'account_currency': 'AMD',
          'merchant_name': id == 'b' ? ' APRIL   COFFEE ' : 'April Coffee',
          'updated_at': '2026-12-15 10:00:00+00',
          'is_internal_transfer': false,
        }),
      );
    }
    await open(tester, size: const Size(390, 900));
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Уточнить по продавцам · 1'));
    void expectLabelInsideViewport() {
      final label = find.text('Продавец');
      final viewport = find
          .ancestor(of: label, matching: find.byType(SingleChildScrollView))
          .first;
      expect(
        tester.getTopLeft(label).dy,
        greaterThanOrEqualTo(tester.getTopLeft(viewport).dy),
      );
    }

    expectLabelInsideViewport();
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expectLabelInsideViewport();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    await tap(find.byType(CheckboxListTile).first);
    await tap(find.byType(DropdownButtonFormField<String>));
    await tap(find.text('Еда').last);
    await tap(find.text('Применить · 2'));
    expect(repository.categorized, ['b', 'c']);
    expect(repository.targetCategory, 'food');
  });

  Future<void> openDetails(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the full translation and original in operation details', (
    tester,
  ) async {
    const original =
        'Վճարում · A long synthetic description with additional details for the operation';
    const translated =
        'Payment · A long synthetic description with additional details for the operation';
    final controller = ArmenianTranslationController(
      null,
      backend: FakeTranslationBackend(),
    );
    addTearDown(controller.dispose);
    repository.entries.add(
      repository.entry(
        'translated',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '12',
          currency: 'AMD',
          accountAmount: '12',
          accountCurrency: 'AMD',
          description: original,
        ),
      ),
    );
    await open(tester, size: const Size(360, 800), translation: controller);
    controller.translations['Վճարում'] = 'Payment';
    await controller.setEnabled(true);
    await tester.pumpAndSettle();
    expect(find.text(translated), findsOneWidget);
    await tester.tap(find.text(translated));
    await tester.pumpAndSettle();
    final dialog = find.byType(AdaptiveFormDialog);
    expect(
      find.descendant(of: dialog, matching: find.text(translated)),
      findsOneWidget,
    );
    final text = tester.widget<Text>(
      find.descendant(of: dialog, matching: find.text(translated)),
    );
    expect(text.maxLines, isNull);
    await tester.tap(
      find.descendant(
        of: dialog,
        matching: find.byTooltip('Показать оригинал'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialog, matching: find.text(original)),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: dialog, matching: find.byTooltip('Показать перевод')),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialog, matching: find.text(translated)),
      findsOneWidget,
    );
  });

  testWidgets('keeps the transaction list visible while refreshing', (
    tester,
  ) async {
    repository.entries.add(
      repository.entry(
        't1',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '12',
          currency: 'AMD',
          accountAmount: '12',
          accountCurrency: 'AMD',
          description: 'Покупка',
        ),
      ),
    );
    await open(tester);
    final before = tester.getTopLeft(find.text('Покупка'));
    repository.pendingLoad = Completer<List<TransactionEntry>>();
    ProviderScope.containerOf(
      tester.element(find.byType(TransactionsScreen)),
    ).invalidate(transactionsProvider);
    await tester.pump();
    expect(find.text('Покупка'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Покупка')), before);
    repository.pendingLoad!.complete(List.of(repository.entries));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Покупка')), before);
  });

  testWidgets('hides transactions from the previous user during loading', (
    tester,
  ) async {
    repository.entries.add(
      repository.entry(
        't1',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '12',
          currency: 'AMD',
          accountAmount: '12',
          accountCurrency: 'AMD',
          description: 'Личная покупка',
        ),
      ),
    );
    await open(tester);
    expect(find.text('Личная покупка'), findsOneWidget);
    repository.pendingLoad = Completer<List<TransactionEntry>>();
    auth.changeUser('another-user');
    await tester.pump();
    expect(find.text('Личная покупка'), findsNothing);
    repository.pendingLoad!.complete([]);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'last transaction clears the floating bar and the gesture inset',
    (tester) async {
      for (var i = 0; i < 12; i++) {
        repository.entries.add(
          repository.entry(
            '$i',
            TransactionInput(
              accountId: 'a1',
              categoryId: 'food',
              type: 'expense',
              date: '2026-11-10',
              amount: '12',
              currency: 'AMD',
              accountAmount: '12',
              accountCurrency: 'AMD',
              description: 'Покупка $i',
            ),
          ),
        );
      }
      await open(tester, size: const Size(390, 800));
      final list = find.descendant(
        of: find.byType(TransactionsScreen),
        matching: find.byType(CustomScrollView),
      );
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.resetPadding);
      await tester.pumpAndSettle();
      final bottomBar = find.byType(FloatingNavBar);
      expect(tester.getBottomLeft(list).dy, tester.getBottomLeft(bottomBar).dy);
      final scrollable = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Покупка 11'), findsOneWidget);
      final lastCard = find
          .ancestor(of: find.text('Покупка 11'), matching: find.byType(Card))
          .first;
      expect(
        tester.getTopLeft(bottomBar).dy - tester.getBottomLeft(lastCard).dy,
        20,
      );
    },
  );

  testWidgets('mobile tabs restore search, filters and scroll for this user', (
    tester,
  ) async {
    for (var i = 0; i < 25; i++) {
      repository.entries.add(
        repository.entry(
          '$i',
          TransactionInput(
            accountId: 'a1',
            categoryId: 'food',
            type: 'expense',
            date: '2026-11-10',
            amount: '12',
            currency: 'AMD',
            accountAmount: '12',
            accountCurrency: 'AMD',
            description: 'Покупка $i',
          ),
        ),
      );
    }
    await open(tester, size: const Size(390, 800));
    final search = find.byType(TextField);
    await tester.enterText(search, 'покупка');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Показать фильтры'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('transaction-filter-Тип')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Расход').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Показать операции'));
    await tester.pumpAndSettle();

    ScrollPosition position() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(TransactionsScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    Future<void> switchTab(String label) async {
      await tester.tap(
        find.descendant(
          of: find.byType(FloatingNavBar),
          matching: find.byTooltip(label),
        ),
      );
      await tester.pumpAndSettle();
    }

    position().jumpTo(820);
    await tester.pumpAndSettle();
    await switchTab('Счета');
    await switchTab('Операции');
    expect(position().pixels, closeTo(820, 0.1));
    expect(repository.transactionLoads, 1);
    final router = GoRouter.of(tester.element(find.byType(AppShell)));
    router.go('/transactions?type=expense');
    await tester.pumpAndSettle();
    expect(position().pixels, 0);
    position().jumpTo(360);
    await tester.pumpAndSettle();
    router.go('/transactions');
    await tester.pumpAndSettle();
    expect(position().pixels, closeTo(820, 0.1));
    await tester.tap(find.byTooltip('Операции'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(position().pixels, inExclusiveRange(0, 820));
    await tester.pumpAndSettle();
    expect(position().pixels, 0);
    expect(tester.widget<TextField>(search).controller!.text, 'покупка');
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('1')),
      findsOneWidget,
    );

    position().jumpTo(540);
    await tester.pumpAndSettle();
    await switchTab('Счета');
    auth.changeUser('new-user');
    await tester.pumpAndSettle();
    await switchTab('Операции');
    expect(position().pixels, 0);
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('1')),
      findsNothing,
    );
  });

  testWidgets('pull to refresh reloads the empty transaction screen', (
    tester,
  ) async {
    await open(tester, size: const Size(390, 800));
    final loads = repository.transactionLoads;
    repository.pendingLoad = Completer<List<TransactionEntry>>();
    final list = find.descendant(
      of: find.byType(TransactionsScreen),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(list, const Offset(0, 300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(repository.transactionLoads, loads + 1);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    repository.pendingLoad!.complete([]);
    await tester.pumpAndSettle();
    expect(find.byType(TransactionsScreen), findsOneWidget);
  });

  testWidgets('offers only months with operations and filters the full month', (
    tester,
  ) async {
    for (final (id, date, description) in [
      ('jan', '2020-01-02', 'Январская операция'),
      ('mar1', '2020-03-01', 'Начало марта'),
      ('mar2', '2020-03-31', 'Конец марта'),
    ]) {
      repository.entries.add(
        repository.entry(
          id,
          TransactionInput(
            accountId: 'a1',
            categoryId: 'food',
            type: 'expense',
            date: date,
            amount: '10',
            currency: 'AMD',
            accountAmount: '10',
            accountCurrency: 'AMD',
            description: description,
          ),
        ),
      );
    }
    await open(tester);
    await tester.tap(find.text('Период'));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(find.text('Другой период'), findsOneWidget);
    await tester.tap(find.byType(ChoiceChip).first);
    await tester.pumpAndSettle();
    expect(find.text('2020-03-01 — 2020-03-31'), findsOneWidget);
    expect(find.text('Начало марта'), findsOneWidget);
    expect(find.text('Конец марта'), findsOneWidget);
    expect(find.text('Январская операция'), findsNothing);
    await tester.tap(find.text('Сбросить период'));
    await tester.pumpAndSettle();
    expect(find.text('Январская операция'), findsOneWidget);
  });

  testWidgets('active filter badge fits inside the mobile list', (
    tester,
  ) async {
    await open(tester, size: const Size(360, 800));
    final router = GoRouter.of(tester.element(find.byType(AppShell)));
    router.go(
      '/transactions?type=expense&category=food&categoryName=Food&from=2026-11-01&to=2026-11-30',
    );
    await tester.pumpAndSettle();
    final button = find.byTooltip('Показать фильтры');
    final label = find.descendant(
      of: find.byType(Badge),
      matching: find.text('3'),
    );
    expect(label, findsOneWidget);
    final list = find.byType(CustomScrollView);
    expect(tester.getRect(list).contains(tester.getTopLeft(label)), isTrue);
    expect(tester.getRect(list).contains(tester.getBottomRight(label)), isTrue);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Фильтры'), findsOneWidget);
  });

  testWidgets('mobile filters and operation details are available on demand', (
    tester,
  ) async {
    repository.entries.add(
      repository.entry(
        'mobile',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '12',
          currency: 'AMD',
          accountAmount: '12',
          accountCurrency: 'AMD',
          description: 'Покупка',
        ),
      ),
    );
    await open(tester, size: const Size(390, 800));
    expect(find.byKey(const ValueKey('transaction-filter-Тип')), findsNothing);
    await tester.tap(find.byTooltip('Показать фильтры'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(BottomSheet)).width, 390);
    expect(
      find.byKey(const ValueKey('transaction-filter-Тип')),
      findsOneWidget,
    );
    await tester.tap(find.text('Показать операции'));
    await tester.pumpAndSettle();
    expect(find.text('Еда'), findsOneWidget);
    expect(find.text('2026-11-10'), findsOneWidget);
    expect(find.text('−12.00 AMD'), findsOneWidget);
    expect(find.text('Изменить'), findsNothing);
    await openDetails(tester, 'Покупка');
    expect(find.text('Детали операции'), findsOneWidget);
    expect(tester.getSize(find.byType(BottomSheet)).width, 390);
    expect(find.text('Изменить'), findsOneWidget);
    expect(find.text('Удалить'), findsOneWidget);
  });

  testWidgets(
    'history shows categories and accounts while keeping bank data in details',
    (tester) async {
      repository.entries.addAll(const [
        TransactionEntry(
          id: 'salary',
          accountId: 'a1',
          accountName: 'Альфа',
          accountActive: true,
          categoryId: 'salary',
          categoryName: 'Зарплата',
          type: 'income',
          date: '2026-11-13',
          amount: '251511',
          currency: 'RUB',
          accountAmount: '251511',
          accountCurrency: 'RUB',
          description: 'Заработная плата',
          postingDate: '2026-11-14',
          bankOperationCode: 'TEST-123',
          originalAmountKnown: false,
        ),
        TransactionEntry(
          id: 'food',
          accountId: 'a2',
          accountName: 'Сбер',
          accountActive: true,
          categoryId: 'food',
          categoryName: 'Еда',
          type: 'expense',
          date: '2026-11-15',
          amount: '12',
          currency: 'RUB',
          accountAmount: '12',
          accountCurrency: 'RUB',
          description: 'Обед',
        ),
      ]);
      await open(tester);

      Color? badgeColor(String category) {
        final badge = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.widgetWithText(CategoryBadge, category),
            matching: find.byType(DecoratedBox),
          ),
        );
        return (badge.decoration as BoxDecoration).color;
      }

      expect(badgeColor('Зарплата'), isNot(badgeColor('Еда')));
      expect(
        find.descendant(
          of: find.widgetWithText(CategoryBadge, 'Зарплата'),
          matching: find.byIcon(Icons.payments_outlined),
        ),
        findsOneWidget,
      );
      expect(find.text('2026-11-13'), findsOneWidget);
      expect(find.text('+251\u00a0511.00 RUB'), findsOneWidget);
      expect(find.textContaining('TEST-123'), findsNothing);
      expect(find.text('Альфа'), findsOneWidget);
      expect(find.text('Сбер'), findsOneWidget);
      expect(find.text('Изменить'), findsNothing);

      await openDetails(tester, 'Заработная плата');
      expect(find.text('Детали операции'), findsOneWidget);
      expect(find.textContaining('TEST-123'), findsOneWidget);
      expect(find.textContaining('Альфа'), findsNWidgets(2));
      expect(find.textContaining('сумма и валюта покупки'), findsOneWidget);
    },
  );

  Finder dropdown(int index) => find
      .descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(DropdownButtonFormField<String>),
      )
      .at(index);
  testWidgets('creates an optional rule when changing the category', (
    tester,
  ) async {
    final rules = RecordingRules();
    repository.entries.add(
      repository.entry(
        't1',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '12',
          currency: 'AMD',
          accountAmount: '12',
          accountCurrency: 'AMD',
          description: 'Pet Shop',
        ),
      ),
    );
    await open(tester, rules: rules);
    await openDetails(tester, 'Pet Shop');
    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    await tester.tap(dropdown(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Питомец').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Создать правило для похожих операций'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextFormField, 'Название для правила'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(rules.pattern, 'Pet Shop');
    expect(rules.matchType, 'merchant_contains');
    expect(rules.input!.categoryId, 'pet');
  });
  Future<void> openMatched(WidgetTester tester) async {
    matches.matched = () => [
      PendingNotification.fromJson({
        'id': 'event',
        'source': 'acba',
        'kind': 'pre_purchase',
        'amount': '12',
        'currency': 'AMD',
        'merchant': 'Store notification',
        'occurred_at': '2026-11-17T12:00:00Z',
        'time_source': 'bank',
        'matched_transaction_id': 'linked',
        'matched_date': '2026-11-17',
        'matched_description': repository.entries
            .where((entry) => entry.id == 'linked')
            .firstOrNull
            ?.description,
      }),
    ];
    await open(tester, size: const Size(360, 800));
    await tester.tap(find.byTooltip('Предварительные уведомления'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Связанные'));
    await tester.pumpAndSettle();
  }

  testWidgets('edits the matched operation by ID and refreshes the card', (
    tester,
  ) async {
    const input = TransactionInput(
      accountId: 'a1',
      categoryId: 'food',
      type: 'expense',
      date: '2026-11-17',
      amount: '12',
      currency: 'AMD',
      accountAmount: '12',
      accountCurrency: 'AMD',
      description: 'Original',
    );
    repository.entries.addAll([
      repository.entry('other', input),
      repository.entry('linked', input),
    ]);
    await openMatched(tester);
    await tester.tap(find.text('Store notification'));
    await tester.pumpAndSettle();
    expect(find.text('Редактировать операцию'), findsOneWidget);
    final description = find.widgetWithText(
      TextFormField,
      'Описание (необязательно)',
    );
    expect(
      tester.widget<TextFormField>(description).controller!.text,
      'Original',
    );
    await tester.ensureVisible(description);
    await tester.enterText(description, 'Edited');
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(repository.entries.map((entry) => entry.description), [
      'Original',
      'Edited',
    ]);
    expect(find.text('Операция: 2026-11-17 · Edited'), findsOneWidget);
    expect(matches.savedEvent, isNull);

    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(description).controller!.text,
      'Edited',
    );
    await tester.ensureVisible(find.text('Отмена'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отвязать'));
    await tester.pumpAndSettle();
    expect(matches.savedEvent, 'event');
    expect(matches.savedMatch, isNull);
    expect(find.text('Редактировать операцию'), findsNothing);
  });

  testWidgets('does not create an operation when the match disappeared', (
    tester,
  ) async {
    await openMatched(tester);
    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    expect(find.text('Операция больше недоступна.'), findsOneWidget);
    expect(find.text('Новая операция'), findsNothing);
    expect(repository.entries, isEmpty);
  });

  testWidgets('shows a grouped transfer without allowing direct edits', (
    tester,
  ) async {
    repository.entries.add(
      const TransactionEntry(
        id: 'linked',
        accountId: 'a1',
        accountName: 'Cash',
        accountActive: true,
        categoryId: 'transfer',
        categoryName: 'Перевод',
        type: 'expense',
        date: '2026-11-17',
        amount: '12',
        currency: 'AMD',
        accountAmount: '12',
        accountCurrency: 'AMD',
        transferGroupId: 'group',
      ),
    );
    await openMatched(tester);
    await tester.tap(find.text('Store notification'));
    await tester.pumpAndSettle();
    expect(find.textContaining('сначала разъедините перевод'), findsOneWidget);
    expect(find.text('Сохранить'), findsNothing);
  });

  testWidgets(
    'shows a pending notification without creating a confirmed operation',
    (tester) async {
      repository.pending.add(
        const PendingNotification(
          id: 'p1',
          source: 'acba',
          kind: 'pre_purchase_completion',
          amount: '123.45',
          currency: 'AMD',
          merchant: 'Synthetic Store',
          cardLast4: '1111',
          occurredAt: '2026-11-17T12:00:00Z',
          timeSource: 'bank',
        ),
      );
      await open(tester);
      expect(find.text('Уведомления (1)'), findsOneWidget);
      expect(find.text('Synthetic Store'), findsNothing);
      await tester.tap(find.text('Уведомления (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Store'), findsOneWidget);
      expect(find.textContaining('Завершение холда'), findsOneWidget);
      expect(repository.entries, isEmpty);
      final bounds = tester.getRect(find.byType(Dismissible));
      await tester.timedDragFrom(
        bounds.centerRight - const Offset(10, 0),
        Offset(-bounds.width * .75, 0),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('Новых уведомлений нет'), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('Уведомления (1)'), findsNothing);
      expect(repository.entries, isEmpty);
    },
  );

  testWidgets(
    'short swipe returns the notification and failed hiding keeps it',
    (tester) async {
      repository.pending.add(
        const PendingNotification(
          id: 'swipe',
          source: 'acba',
          kind: 'purchase',
          amount: '42.00',
          currency: 'AMD',
          merchant: 'Swipe Shop',
          cardLast4: '1111',
          occurredAt: '2026-11-17T12:00:00Z',
          timeSource: 'notification',
        ),
      );
      await open(tester, size: const Size(360, 800));
      await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
      await tester.pumpAndSettle();
      final dismissible = find.byType(Dismissible);
      expect(find.byTooltip('Создать операцию'), findsOneWidget);
      expect(find.byTooltip('Подобрать операцию'), findsOneWidget);
      expect(find.byTooltip('Скрыть уведомление'), findsNothing);
      final create = tester.getRect(find.byTooltip('Создать операцию'));
      final link = tester.getRect(find.byTooltip('Подобрать операцию'));
      expect(create.center.dy, link.center.dy);
      final bounds = tester.getRect(dismissible);
      final gesture = await tester.startGesture(
        bounds.centerRight - const Offset(10, 0),
      );
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.moveBy(const Offset(-70, 0));
      await tester.pump();
      expect(find.text('Скрыть'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('Swipe Shop'), findsOneWidget);
      expect(repository.pending, hasLength(1));
      repository.failDismiss = true;
      await tester.timedDragFrom(
        bounds.centerRight - const Offset(10, 0),
        Offset(-bounds.width * .8, 0),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('Swipe Shop'), findsOneWidget);
      expect(find.text('Не удалось скрыть уведомление.'), findsOneWidget);
      expect(repository.pending, hasLength(1));
    },
  );

  for (final size in [const Size(360, 800), const Size(1200, 1000)]) {
    testWidgets('undo restores a dismissed notification at $size', (
      tester,
    ) async {
      repository.pending.add(
        const PendingNotification(
          id: 'undo',
          source: 'acba',
          kind: 'purchase',
          amount: '42.00',
          currency: 'AMD',
          merchant: 'Undo Shop',
          cardLast4: '1111',
          occurredAt: '2026-11-17T12:00:00Z',
          timeSource: 'notification',
        ),
      );
      await open(tester, size: size);
      if (size.width < 500) {
        await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
      } else {
        await tester.tap(find.text('Уведомления (1)'));
      }
      await tester.pumpAndSettle();
      final bounds = tester.getRect(find.byType(Dismissible));
      await tester.timedDragFrom(
        bounds.centerRight - const Offset(10, 0),
        Offset(-bounds.width * .8, 0),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('Уведомление скрыто'), findsOneWidget);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(seconds: 5),
      );
      expect(repository.pending, isEmpty);
      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();
      expect(repository.pending, hasLength(1));
      expect(find.text('Undo Shop'), findsOneWidget);
    });
  }

  testWidgets('shows an error if undo cannot be saved', (tester) async {
    repository.pending.add(
      const PendingNotification(
        id: 'undo-error',
        source: 'wallet',
        kind: 'purchase',
        amount: '42.00',
        currency: 'AMD',
        merchant: 'Undo Error',
        cardLast4: '1111',
        occurredAt: '2026-11-17T12:00:00Z',
        timeSource: 'notification',
      ),
    );
    await open(tester, size: const Size(360, 800));
    await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
    await tester.pumpAndSettle();
    final bounds = tester.getRect(find.byType(Dismissible));
    await tester.timedDragFrom(
      bounds.centerRight - const Offset(10, 0),
      Offset(-bounds.width * .8, 0),
      const Duration(milliseconds: 800),
    );
    await tester.pumpAndSettle();
    repository.failRestore = true;
    await tester.tap(find.text('Отменить'));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось восстановить уведомление.'), findsOneWidget);
    expect(repository.pending, isEmpty);
  });

  for (final (code, amount, debit, label) in [
    ('CNY', '478.95', '26200.36', '478.95 CNY (26\u00a0200.36 AMD)'),
    ('GEL', '30.78', '4415.70', '30.78 GEL (4\u00a0415.70 AMD)'),
  ]) {
    testWidgets(
      '$code notification shows both amounts and allows the AMD card',
      (tester) async {
        final item = PendingNotification.fromJson({
          'id': 'foreign',
          'source': 'acba',
          'kind': 'purchase',
          'amount': amount,
          'currency': code,
          'equivalent_amount': debit,
          'equivalent_currency': 'AMD',
          'merchant': 'Synthetic Shop',
          'card_last4': '1111',
          'occurred_at': '2026-11-17T12:00:00Z',
          'time_source': 'notification',
        });
        expect(item.acceptsCurrency('AMD'), isTrue);
        expect(item.acceptsCurrency('RUB'), isFalse);
        repository.pending.add(item);
        await open(
          tester,
          size: const Size(390, 800),
          accounts: NotificationTestAccounts(),
        );
        await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        await tester.tap(find.byTooltip('Создать операцию'));
        await tester.pumpAndSettle();
        expect(find.text('Расход · $label'), findsOneWidget);
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        expect(find.text('AMD счёт · AMD'), findsWidgets);
        expect(find.text('RUB счёт · RUB'), findsNothing);
      },
    );
  }

  testWidgets('opens pending notifications on a narrow screen', (tester) async {
    repository.pending.add(
      const PendingNotification(
        id: 'mobile-pending',
        source: 'wallet',
        kind: 'purchase',
        amount: '42.00',
        currency: 'AMD',
        merchant: 'Synthetic Shop',
        cardLast4: '1111',
        occurredAt: '2026-11-17T12:00:00Z',
        timeSource: 'notification',
      ),
    );
    await open(tester);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Shop'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
  });

  testWidgets('shows a bank only for an unambiguous wallet card', (
    tester,
  ) async {
    for (final (id, last4) in [('one', '1111'), ('two', '2222')]) {
      repository.pending.add(
        PendingNotification(
          id: id,
          source: 'wallet',
          kind: 'purchase',
          amount: '42.00',
          currency: 'AMD',
          merchant: 'Shop $id',
          cardLast4: last4,
          occurredAt: '2026-11-17T12:00:00Z',
          timeSource: 'notification',
        ),
      );
    }
    await open(tester, accounts: WalletBankAccounts());
    await tester.tap(find.text('Уведомления (2)'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is BankIcon &&
            widget.bankName == 'ACBA Bank' &&
            widget.size == 20,
      ),
      findsOneWidget,
    );
    expect(find.textContaining('время уведомления'), findsNothing);
    expect(
      tester
          .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
          .showSelectedIcon,
      isFalse,
    );
  });

  testWidgets(
    'scrolls the full screen notification list and shows empty matches',
    (tester) async {
      for (var i = 0; i < 12; i++) {
        repository.pending.add(
          PendingNotification(
            id: 'event-$i',
            source: 'wallet',
            kind: 'purchase',
            amount: '42.00',
            currency: 'AMD',
            merchant: 'Магазин $i',
            cardLast4: '1111',
            occurredAt: '2026-11-17T12:00:00Z',
            timeSource: 'notification',
          ),
        );
      }
      await open(tester, size: const Size(360, 800));
      await tester.tap(find.byTooltip('Предварительные уведомления (12)'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(PendingNotificationsDialog)),
        const Size(360, 800),
      );
      final list = find.descendant(
        of: find.byType(PendingNotificationsDialog),
        matching: find.byType(CustomScrollView),
      );
      await tester.dragUntilVisible(
        find.text('Магазин 11'),
        list,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      expect(find.text('Уведомления'), findsOneWidget);
      expect(find.byTooltip('Назад'), findsOneWidget);
      await tester.tap(find.text('Магазин 11'));
      await tester.pumpAndSettle();
      expect(find.text('Связать с операцией'), findsOneWidget);
      expect(
        find.textContaining('Подходящих операций пока нет'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Магазин 0'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TransactionsScreen), findsOneWidget);
    },
  );

  testWidgets('desktop notifications retain the refresh button', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await open(tester);
    await tester.tap(find.text('Уведомления'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byTooltip('Обновить уведомления'), findsOneWidget);
    final loads = repository.pendingLoads;
    await tester.tap(find.byTooltip('Обновить уведомления'));
    await tester.pumpAndSettle();
    expect(repository.pendingLoads, loads + 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('pull to refresh reloads even an empty notification list', (
    tester,
  ) async {
    await open(tester, size: const Size(360, 800));
    await tester.tap(find.byTooltip('Предварительные уведомления'));
    await tester.pumpAndSettle();
    expect(find.text('Новых уведомлений нет'), findsOneWidget);
    expect(find.byTooltip('Обновить уведомления'), findsNothing);
    final loads = repository.pendingLoads;
    repository.pendingRequest = Completer<List<PendingNotification>>();
    final scroll = find.descendant(
      of: find.byType(PendingNotificationsDialog),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(scroll, const Offset(0, 300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(repository.pendingLoads, loads + 1);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    repository.pendingRequest!.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Новых уведомлений нет'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionsScreen), findsOneWidget);
  });

  testWidgets(
    'creates an expense from a notification using only matching accounts and categories',
    (tester) async {
      repository.pending.add(
        const PendingNotification(
          id: 'event-create',
          source: 'wallet',
          kind: 'purchase',
          amount: '42.00',
          currency: 'AMD',
          merchant: 'Магазин',
          cardLast4: '1111',
          occurredAt: '2026-11-17T12:00:00Z',
          timeSource: 'notification',
        ),
      );
      await open(
        tester,
        size: const Size(390, 800),
        accounts: NotificationTestAccounts(),
      );
      await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Создать операцию'));
      await tester.pumpAndSettle();
      expect(find.text('Создать операцию'), findsOneWidget);
      expect(find.text('Расход · 42.00 AMD'), findsOneWidget);
      final fields = find.byType(DropdownButtonFormField<String>);
      await tester.tap(fields.first);
      await tester.pumpAndSettle();
      expect(find.text('RUB счёт · RUB'), findsNothing);
      expect(find.text('Архивный AMD · AMD'), findsNothing);
      await tester.tap(find.text('AMD счёт · AMD').last);
      await tester.pumpAndSettle();
      await tester.tap(fields.last);
      await tester.pumpAndSettle();
      expect(find.text('Зарплата'), findsNothing);
      await tester.tap(find.text('Еда').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NotificationTransactionForm),
          matching: find.text('Создать'),
        ),
      );
      await tester.pumpAndSettle();
      expect(matches.createdEvent, 'event-create');
      expect(matches.createdAccount, 'a1');
      expect(matches.createdCategory, 'food');
      expect(find.text('Новых уведомлений нет'), findsOneWidget);
    },
  );

  testWidgets('preselects the suggested account and only requires a category', (
    tester,
  ) async {
    matches.suggestedAccountId = 'a1';
    repository.pending.add(
      const PendingNotification(
        id: 'event-suggestion',
        source: 'acba',
        kind: 'purchase',
        amount: '42.00',
        currency: 'AMD',
        merchant: 'Магазин',
        cardLast4: '1111',
        occurredAt: '2026-11-17T12:00:00Z',
        timeSource: 'notification',
      ),
    );
    await open(
      tester,
      size: const Size(390, 800),
      accounts: NotificationTestAccounts(),
    );
    await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Создать операцию'));
    await tester.pumpAndSettle();
    expect(find.text('AMD счёт · AMD'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Еда').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NotificationTransactionForm),
        matching: find.text('Создать'),
      ),
    );
    await tester.pumpAndSettle();
    expect(matches.createdAccount, 'a1');
    expect(matches.createdCategory, 'food');
  });

  testWidgets('AI failure allows retry and manual notification creation', (
    tester,
  ) async {
    matches.autoAi = true;
    matches.failAutoAi = true;
    repository.pending.add(
      const PendingNotification(
        id: 'event-ai-offline',
        source: 'wallet',
        kind: 'purchase',
        amount: '42.00',
        currency: 'AMD',
        merchant: 'SYNTHETICSHOP',
        cardLast4: '1111',
        occurredAt: '2026-11-17T12:00:00Z',
        timeSource: 'notification',
      ),
    );
    await open(
      tester,
      size: const Size(390, 800),
      accounts: NotificationTestAccounts(),
    );
    await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
    await tester.pumpAndSettle();
    expect(matches.autoAiCalls, 1);
    expect(find.text('Не удалось выполнить AI-категоризацию.'), findsOneWidget);
    matches.failAutoAi = false;
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(matches.autoAiCalls, 2);
    expect(find.byTooltip('Создать операцию'), findsOneWidget);
  });

  testWidgets('keeps a manual category when a suggestion arrives later', (
    tester,
  ) async {
    matches.suggestedAccountId = 'a1';
    matches.pendingSuggestions = Completer();
    repository.pending.add(
      const PendingNotification(
        id: 'event-late',
        source: 'wallet',
        kind: 'purchase',
        amount: '42.00',
        currency: 'AMD',
        merchant: 'Synthetic Shop',
        cardLast4: '1111',
        occurredAt: '2026-11-17T12:00:00Z',
        timeSource: 'notification',
      ),
    );
    await open(
      tester,
      size: const Size(390, 800),
      accounts: NotificationTestAccounts(),
    );
    await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Создать операцию'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Еда').last);
    await tester.pumpAndSettle();
    matches.pendingSuggestions!.complete({
      'event-late': NotificationCategorySuggestion.fromJson({
        'event_id': 'event-late',
        'category_id': 'other',
        'category_name': 'Другая',
        'source': 'ai',
      }),
    });
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NotificationTransactionForm),
        matching: find.text('Создать'),
      ),
    );
    await tester.pumpAndSettle();
    expect(matches.createdCategory, 'food');
    expect(matches.lastSuggested, false);
  });

  testWidgets(
    'warns about a possible duplicate and lets the user inspect matches',
    (tester) async {
      repository.pending.add(
        const PendingNotification(
          id: 'event-duplicate',
          source: 'wallet',
          kind: 'purchase',
          amount: '42.00',
          currency: 'AMD',
          merchant: 'Магазин',
          cardLast4: '1111',
          occurredAt: '2026-11-17T12:00:00Z',
          timeSource: 'notification',
        ),
      );
      matches.duplicate = true;
      await open(
        tester,
        size: const Size(390, 800),
        accounts: NotificationTestAccounts(),
      );
      await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Создать операцию'));
      await tester.pumpAndSettle();
      final fields = find.byType(DropdownButtonFormField<String>);
      await tester.tap(fields.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('AMD счёт · AMD').last);
      await tester.pumpAndSettle();
      await tester.tap(fields.last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Еда').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NotificationTransactionForm),
          matching: find.text('Создать'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Возможное совпадение'), findsOneWidget);
      await tester.tap(find.text('Посмотреть совпадения'));
      await tester.pumpAndSettle();
      expect(find.text('Связать с операцией'), findsOneWidget);
      expect(matches.createdEvent, isNull);
    },
  );

  testWidgets('loads and links a notification to a statement operation', (
    tester,
  ) async {
    repository.pending.add(
      const PendingNotification(
        id: 'event',
        source: 'wallet',
        kind: 'purchase',
        amount: '42.00',
        currency: 'AMD',
        merchant: 'Магазин',
        cardLast4: '1111',
        occurredAt: '2026-11-17T12:00:00Z',
        timeSource: 'notification',
      ),
    );
    final match = NotificationMatch.fromJson({
      'id': 'transaction',
      'transaction_date': '2026-11-17',
      'description': 'Покупка в магазине',
      'account_name': 'Счёт',
      'amount': '42.00',
      'currency': 'AMD',
      'account_amount': '42.00',
      'account_currency': 'AMD',
      'updated_at': '2026-11-17T12:00:00Z',
      'exact_amount': true,
    });
    matches.pendingCandidates = Completer<List<NotificationMatch>>();
    await open(tester, size: const Size(360, 800));
    await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Подобрать операцию'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    matches.pendingCandidates!.complete([match]);
    await tester.pumpAndSettle();
    expect(find.text('Покупка в магазине'), findsOneWidget);
    await tester.tap(find.byTooltip('Связать с этой операцией'));
    await tester.pumpAndSettle();
    expect(matches.savedEvent, 'event');
    expect(matches.savedMatch?.id, 'transaction');
    expect(tester.takeException(), isNull);
  });

  testWidgets('notification matching fits a short screen with large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    repository.pending.add(
      const PendingNotification(
        id: 'event',
        source: 'wallet',
        kind: 'purchase',
        amount: '42.00',
        currency: 'AMD',
        merchant: 'Магазин',
        cardLast4: '1111',
        occurredAt: '2026-11-17T12:00:00Z',
        timeSource: 'notification',
      ),
    );
    await open(tester, size: const Size(360, 320));
    await tester.ensureVisible(
      find.byTooltip('Предварительные уведомления (1)'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Предварительные уведомления (1)'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byTooltip('Подобрать операцию'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Подобрать операцию'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'creates, edits and deletes a foreign currency expense with confirmation',
    (tester) async {
      await open(tester);
      await tester.tap(find.text('Добавить операцию'));
      await tester.pumpAndSettle();
      await tester.tap(dropdown(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash · AMD').last);
      await tester.pumpAndSettle();
      await tester.tap(dropdown(2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Еда').last);
      await tester.pumpAndSettle();
      await tester.tap(dropdown(3));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EUR').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Сумма операции'),
        '12,34',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Сумма по счёту (AMD)'),
        '5000.01',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Описание (необязательно)'),
        'Завтрак',
      );
      await tester.ensureVisible(find.text('Сохранить'));
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(repository.lastInput!.amount, '12.34');
      expect(repository.lastInput!.accountAmount, '5000.01');
      expect(find.text('Завтрак'), findsOneWidget);
      expect(find.text('−12.34 EUR'), findsOneWidget);
      expect(find.text('По счёту: −5 000.01 AMD'), findsNothing);
      await openDetails(tester, 'Завтрак');
      expect(find.text('По счёту: −5 000.01 AMD'), findsOneWidget);
      await tester.tap(find.text('Изменить'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Сумма по счёту (AMD)'),
        '4999',
      );
      await tester.ensureVisible(find.text('Сохранить'));
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(repository.lastInput!.accountAmount, '4999');
      await openDetails(tester, 'Завтрак');
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(repository.entries, hasLength(1));
      await openDetails(tester, 'Завтрак');
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Удалить'),
        ),
      );
      await tester.pumpAndSettle();
      expect(repository.entries, isEmpty);
    },
  );
  testWidgets('creates an income with a matching category and account amount', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Добавить операцию'));
    await tester.pumpAndSettle();
    await tester.tap(dropdown(0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Доход').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdown(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash · AMD').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdown(2));
    await tester.pumpAndSettle();
    expect(find.text('Еда'), findsNothing);
    await tester.tap(find.text('Зарплата').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Сумма операции'),
      '12.01',
    );
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(repository.lastInput!.type, 'income');
    expect(repository.lastInput!.accountAmount, '12.01');
    expect(find.text('+12.01 AMD'), findsOneWidget);
  });

  testWidgets('operation form fits a narrow screen', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(390, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Добавить операцию'));
    await tester.pumpAndSettle();
    await tester.tap(dropdown(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash · AMD').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdown(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Еда').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Сумма операции'),
      '999999999999999999.99',
    );
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(repository.lastInput!.amount, '999999999999999999.99');
    expect(tester.takeException(), isNull);
  });

  testWidgets('filters operations by type and currency', (tester) async {
    repository.entries.add(
      repository.entry(
        't1',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '3',
          currency: 'EUR',
          accountAmount: '100',
          accountCurrency: 'AMD',
          description: 'Покупка',
        ),
      ),
    );
    repository.entries.add(
      repository.entry(
        't2',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'salary',
          type: 'income',
          date: '2026-11-11',
          amount: '10',
          currency: 'AMD',
          accountAmount: '10',
          accountCurrency: 'AMD',
          description: 'Выплата',
        ),
      ),
    );
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('transaction-filter-Тип')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Доход').last);
    await tester.pumpAndSettle();
    expect(find.text('Выплата'), findsOneWidget);
    expect(find.text('Покупка'), findsNothing);
    await tester.tap(find.text('Сбросить фильтры'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('transaction-filter-Валюта')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EUR').last);
    await tester.pumpAndSettle();
    expect(find.text('Покупка'), findsOneWidget);
    expect(find.text('Выплата'), findsNothing);
  });

  testWidgets('edits a stored operation with insignificant trailing zeros', (
    tester,
  ) async {
    repository.entries.add(
      repository.entry(
        'legacy',
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '12.3400',
          currency: 'AMD',
          accountAmount: '12.3400',
          accountCurrency: 'AMD',
          description: 'Ранее сохранено',
        ),
      ),
    );
    await open(tester);
    expect(find.text('−12.34 AMD'), findsOneWidget);
    await openDetails(tester, 'Ранее сохранено');
    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    expect(find.text('12.34'), findsOneWidget);
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(repository.lastInput!.amount, '12.34');
    expect(repository.lastInput!.accountAmount, '12.34');
  });

  testWidgets(
    'amount fields reject letters and extra decimal digits while typing',
    (tester) async {
      await open(tester);
      await tester.tap(find.text('Добавить операцию'));
      await tester.pumpAndSettle();
      await tester.tap(dropdown(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash · AMD').last);
      await tester.pumpAndSettle();
      final amount = find.widgetWithText(TextFormField, 'Сумма операции');
      await tester.enterText(amount, '1000.22');
      await tester.enterText(amount, '1000.22ыва21');
      expect(tester.widget<TextFormField>(amount).controller!.text, '1000.22');
      await tester.enterText(amount, '1000.223');
      expect(tester.widget<TextFormField>(amount).controller!.text, '1000.22');
      await tester.tap(dropdown(3));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EUR').last);
      await tester.pumpAndSettle();
      final accountAmount = find.widgetWithText(
        TextFormField,
        'Сумма по счёту (AMD)',
      );
      await tester.enterText(accountAmount, '25,50');
      await tester.enterText(accountAmount, '25,50abc');
      expect(
        tester.widget<TextFormField>(accountAmount).controller!.text,
        '25,50',
      );
    },
  );

  testWidgets('rejects zero and invalid precision', (tester) async {
    await open(tester);
    await tester.tap(find.text('Добавить операцию'));
    await tester.pumpAndSettle();
    await tester.tap(dropdown(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash · AMD').last);
    await tester.pumpAndSettle();
    await tester.tap(dropdown(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Еда').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Сумма операции'),
      '0.001',
    );
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Введите положительную сумму'), findsOneWidget);
    expect(repository.entries, isEmpty);
  });
  testWidgets(
    'searches and resets filters and protects the form on user switch',
    (tester) async {
      await repository.createTransaction(
        const TransactionInput(
          accountId: 'a1',
          categoryId: 'food',
          type: 'expense',
          date: '2026-11-10',
          amount: '25',
          currency: 'AMD',
          accountAmount: '25',
          accountCurrency: 'AMD',
          description: 'Кофе',
        ),
      );
      await open(tester);
      await tester.enterText(find.byType(TextField).first, 'пицца');
      await tester.pumpAndSettle();
      expect(find.text('Операции не найдены'), findsOneWidget);
      await tester.tap(find.text('Сбросить фильтры'));
      await tester.pumpAndSettle();
      expect(find.text('Кофе'), findsOneWidget);
      await tester.tap(find.text('Добавить операцию'));
      await tester.pumpAndSettle();
      auth.changeUser('different-user');
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Новая операция'), findsNothing);
    },
  );
}
