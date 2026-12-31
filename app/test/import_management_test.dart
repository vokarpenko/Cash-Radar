import 'dart:async';
import 'dart:typed_data';

import 'package:cash_radar/app/app_shell.dart';
import 'package:cash_radar/app/desktop_sidebar.dart';
import 'package:cash_radar/app/floating_nav_bar.dart';
import 'package:cash_radar/app/theme_preference.dart';
import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/imports/import_filters.dart';
import 'package:cash_radar/features/imports/import_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'support/fake_auth.dart';

class ImportAccounts implements AccountsRepository {
  ImportAccounts({this.active = true, this.bank = 'Ameria Bank'});
  final String bank;
  final bool active;
  @override
  Future<List<AccountSummary>> loadAccounts() async => [
    AccountSummary(
      id: 'a1',
      name: 'Мой счёт',
      type: 'bank',
      currency: 'AMD',
      bankId: 'bank',
      bankName: bank,
      isActive: active,
    ),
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

class TestPicker implements StatementFilePicker {
  Completer<SelectedStatement?>? pending;
  SelectedStatement? selection;
  @override
  Future<SelectedStatement?> pick() async => pending == null
      ? (selection ??
            SelectedStatement('test.csv', Uint8List.fromList([1, 2, 3])))
      : await pending!.future;
}

class MemoryImports implements ImportsRepository {
  @override
  Future<GmailActivity> loadGmailActivity(String userId) async => gmailActivity;
  GmailActivity gmailActivity = const GmailActivity();
  String status = 'ready', format = 'cashradar_csv_v1';
  bool prepared = false, duplicate = false, hasCandidate = false;
  bool needsCategoryReview = false;
  bool automaticNotificationMatch = false;
  String? reviewDecision;
  String selectedCategory = 'Продукты';
  String? savedCategoryId;
  int detailLoads = 0;
  Completer<void>? categorySave;
  Completer<void>? detailRefresh;
  List<ImportRow>? fixtureRows;
  Map<String, StatementMatch>? confirmedMatches = {};
  int confirms = 0, cancellations = 0;
  String? submittedOwner, submittedAccount, submittedPassword;
  ImportBatch get batch => ImportBatch(
    id: 'batch',
    accountId: 'a1',
    accountCurrency: 'AMD',
    filename: 'test.csv',
    status: status,
    rowCount: fixtureRows?.length ?? 1,
    errorCount: status == 'invalid' ? 1 : 0,
    importedCount: status == 'completed' ? 1 : 0,
    errors: status == 'invalid'
        ? [const ImportIssue(row: 2, message: 'Ошибка суммы.')]
        : [],
    createdAt: '2026-11-12T00:00:00Z',
    format: format,
  );
  @override
  Future<List<ImportBatch>> loadBatches() async =>
      history ?? (prepared ? [batch] : []);
  List<ImportBatch>? history;
  @override
  Future<ImportDetail> loadDetail(String id) async {
    detailLoads++;
    if (detailRefresh != null) await detailRefresh!.future;
    return ImportDetail(
      batch,
      status == 'cancelled'
          ? []
          : fixtureRows ??
                [
                  ImportRow(
                    id: 'item',
                    candidates: hasCandidate
                        ? [
                            const ImportCandidate(
                              itemId: 'item',
                              type: 'transaction',
                              date: '2026-11-10',
                              source: 'manual',
                              description: 'Покупка',
                            ),
                          ]
                        : const [],
                    candidateSignature: hasCandidate ? 'signature' : null,
                    duplicateDecision: reviewDecision,
                    automaticNotificationMatch:
                        automaticNotificationMatch && reviewDecision == null
                        ? 'notification'
                        : null,
                    duplicateSignature: reviewDecision == null
                        ? null
                        : 'signature',
                    rowNumber: 2,
                    date: '2026-11-11',
                    type: 'expense',
                    amount: '12.34',
                    currency: 'EUR',
                    accountAmount: '5000.00',
                    category: selectedCategory,
                    description: 'Покупка',
                  ),
                ],
      matches: batch.confirmed ? confirmedMatches : const {},
    );
  }

  @override
  Future<PrepareResult> prepare(
    String accountId,
    SelectedStatement file,
    String expectedUserId, {
    String? password,
  }) async {
    submittedAccount = accountId;
    submittedOwner = expectedUserId;
    submittedPassword = password;
    prepared = true;
    return PrepareResult('batch', duplicate);
  }

  @override
  Future<void> setItemCategory(String itemId, String categoryId) async {
    savedCategoryId = categoryId;
    if (categorySave != null) await categorySave!.future;
    selectedCategory = 'Транспорт';
  }

  @override
  Future<void> reapplyCategories(String batchId) async {}

  @override
  Future<String> repeat(String batchId) async {
    status = 'ready';
    return batchId;
  }

  @override
  Future<void> resolveDuplicate(String itemId, String decision) async {
    reviewDecision = decision == 'clear' ? null : decision;
  }

  @override
  Future<void> confirm(String id) async {
    if (needsCategoryReview) {
      needsCategoryReview = false;
      throw const ImportProblem(
        'Правила изменились: категории обновлены. Проверьте операции и подтвердите импорт ещё раз.',
      );
    }
    confirms++;
    status = 'completed';
  }

  @override
  Future<void> cancel(String id) async {
    cancellations++;
    status = 'cancelled';
  }
}

void main() {
  late FakeAuth auth;
  late TestPicker picker;
  late MemoryImports imports;
  setUp(() {
    auth = FakeAuth()..active = true;
    picker = TestPicker();
    imports = MemoryImports();
  });
  tearDown(() => auth.controller.close());
  Future<void> open(
    WidgetTester tester, {
    bool mobile = false,
    bool activeAccount = true,
    String bank = 'Ameria Bank',
  }) async {
    tester.view.physicalSize = mobile
        ? const Size(390, 800)
        : const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsRepositoryProvider.overrideWithValue(
            ImportAccounts(active: activeAccount, bank: bank),
          ),
          statementFilePickerProvider.overrideWithValue(picker),
          importsRepositoryProvider.overrideWithValue(imports),
          transactionCategoriesProvider.overrideWith(
            (ref) async => [
              const TransactionCategory(
                id: 'transport',
                name: 'Транспорт',
                kind: 'expense',
              ),
              const TransactionCategory(
                id: 'salary',
                name: 'Зарплата',
                kind: 'income',
              ),
            ],
          ),
        ],
        child: CashRadarApp(auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/imports');
    await tester.pumpAndSettle();
  }

  Future<void> prepare(WidgetTester tester, {String? password}) async {
    final mobile = find
        .widgetWithText(FilledButton, 'Новый импорт')
        .evaluate()
        .isNotEmpty;
    if (mobile) {
      await tester.tap(find.text('Новый импорт'));
      await tester.pumpAndSettle();
    }
    final submit = find.text(
      mobile ? 'Перейти к сверке' : 'Подготовить импорт',
    );
    await Scrollable.ensureVisible(
      tester.element(find.byType(DropdownButtonFormField<String>).first),
      alignment: 0.25,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Мой счёт · AMD · Ameria Bank').last);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.text('Выбрать файл')),
      alignment: 0.25,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выбрать файл'));
    await tester.pumpAndSettle();
    if (password != null) {
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.obscureText,
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, password);
      await tester.pumpAndSettle();
    }
    await Scrollable.ensureVisible(tester.element(submit), alignment: 0.25);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'desktop history restores an import and its statement across settings',
    (tester) async {
      imports.prepared = true;
      await open(tester);
      final sidebar = find.byType(DesktopSidebar);
      final router = GoRouter.of(tester.element(sidebar));
      final provider = router.routeInformationProvider;
      final history = provider.value;
      expect(history.uri.path, '/imports');
      final batch = find.text('test.csv');
      await tester.ensureVisible(batch);
      await tester.pumpAndSettle();
      await tester.tap(batch);
      await tester.pumpAndSettle();
      final statement = provider.value;
      expect(statement.uri.path, '/imports/batch');
      expect(find.text('Сверка выписки'), findsOneWidget);
      expect(sidebar, findsOneWidget);
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(provider.value.uri.path, '/settings');
      await provider.didPushRouteInformation(statement);
      await tester.pumpAndSettle();
      expect(find.text('Предпросмотр выписки'), findsOneWidget);
      await provider.didPushRouteInformation(history);
      await tester.pumpAndSettle();
      expect(batch, findsOneWidget);
      expect(find.text('Сверка выписки'), findsNothing);
      expect(sidebar, findsOneWidget);
    },
  );

  test('filters use inclusive local upload dates and the statement format', () {
    final created = DateTime.parse(imports.batch.createdAt).toLocal();
    final day = DateUtils.dateOnly(created);
    final range = DateTimeRange(start: day, end: day);
    final filters = ImportFilters(
      account: 'a1',
      status: 'ready',
      format: 'CSV',
      dates: range,
    );
    expect(filters.count, 4);
    expect(filters.matches(imports.batch, null, 'test'), isTrue);
    expect(filters.matches(imports.batch, null, 'other'), isFalse);
    expect(
      const ImportFilters(account: 'a2').matches(imports.batch, null, ''),
      isFalse,
    );
    expect(
      const ImportFilters(status: 'cancelled').matches(imports.batch, null, ''),
      isFalse,
    );
    final nextDay = DateTime(day.year, day.month, day.day + 1);
    expect(
      ImportFilters(
        dates: DateTimeRange(start: nextDay, end: nextDay),
      ).matches(imports.batch, null, ''),
      isFalse,
    );
    imports.format = 'acba_account_xlsx_v1';
    expect(filters.matches(imports.batch, null, ''), isFalse);
    expect(
      const ImportFilters(format: 'XLSX').matches(imports.batch, null, ''),
      isTrue,
    );
  });

  testWidgets(
    'mobile history combines filters and search and keeps them after reconciliation',
    (tester) async {
      imports.history = [
        imports.batch,
        const ImportBatch(
          id: 'b2',
          accountId: 'a1',
          accountCurrency: 'AMD',
          filename: 'another-file.pdf',
          format: 'alfa_pdf_v1',
          status: 'completed',
          rowCount: 7,
          errorCount: 0,
          importedCount: 5,
          errors: [],
          createdAt: '2026-12-07T18:00:00Z',
          periodStart: '2026-12-01',
          periodEnd: '2026-12-06',
        ),
      ];
      await open(tester, mobile: true);
      expect(find.text('Выбрать файл'), findsNothing);
      expect(find.textContaining('1–6 дек'), findsOneWidget);
      expect(find.text('Добавлено: 5'), findsOneWidget);
      final search = find.byType(TextField);
      await tester.enterText(search, 'ANOTHER');
      await tester.pumpAndSettle();
      expect(find.text('test.csv'), findsNothing);
      expect(find.text('1 из 2'), findsOneWidget);
      await tester.enterText(search, 'мой СЧЁТ');
      await tester.pumpAndSettle();
      expect(find.text('2 из 2'), findsOneWidget);
      await tester.enterText(search, 'AMERIA');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Показать фильтры'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Все статусы'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('К проверке').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();
      expect(find.text('1 из 2'), findsOneWidget);
      expect(find.text('Добавлено: 5'), findsNothing);
      await tester.tap(find.byTooltip('Счета'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Импорт'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, 'AMERIA');
      expect(find.text('1 из 2'), findsOneWidget);
      await tester.tap(find.text('test.csv'));
      await tester.pumpAndSettle();
      expect(find.text('Предпросмотр выписки'), findsOneWidget);
      expect(find.byType(FloatingNavBar), findsNothing);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, 'AMERIA');
      expect(find.text('1 из 2'), findsOneWidget);
      await tester.enterText(search, 'another-file');
      await tester.pumpAndSettle();
      expect(find.text('Выписки не найдены'), findsOneWidget);
      await tester.tap(find.text('Сбросить всё'));
      await tester.pumpAndSettle();
      expect(find.text('2 из 2'), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    },
  );

  testWidgets('mobile help, failed Gmail and account warnings are contextual', (
    tester,
  ) async {
    imports.gmailActivity = const GmailActivity(
      errorCode: 'authorization_expired',
    );
    await open(tester, mobile: true, bank: 'Сбербанк');
    expect(find.bySemanticsLabel(RegExp('Есть ошибки Gmail')), findsOneWidget);
    await tester.tap(find.textContaining('Gmail ·'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Доступ к Gmail истёк'), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('500 операций'), findsNothing);
    await tester.tap(find.byTooltip('Форматы и ограничения'));
    await tester.pumpAndSettle();
    expect(find.textContaining('500 операций'), findsOneWidget);
    await tester.tap(find.text('Формат CSV для CashRadar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('date,type,amount'), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый импорт'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Проверьте счёт'), findsNothing);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Мой счёт · AMD · Сбербанк').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Проверьте счёт'), findsOneWidget);
  });

  testWidgets(
    'dark mobile form fits with an encrypted file and the keyboard open',
    (tester) async {
      picker.selection = SelectedStatement(
        'sample.xlsx',
        Uint8List.fromList([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]),
      );
      imports.prepared = true;
      await open(tester, mobile: true);
      await ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appDarkModeProvider.notifier).toggle();
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('История'))).brightness,
        Brightness.dark,
      );
      tester.view.physicalSize = const Size(320, 620);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Новый импорт'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выбрать файл'));
      await tester.pumpAndSettle();
      final password = find.byWidgetPredicate(
        (w) => w is TextField && w.obscureText,
      );
      await tester.showKeyboard(password);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.ensureVisible(password);
      await tester.pumpAndSettle();
      expect(password.hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Перейти к сверке'));
      await tester.pumpAndSettle();
      expect(find.text('Перейти к сверке').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'mobile search and pending file are cleared when identity changes',
    (tester) async {
      imports.prepared = true;
      picker.pending = Completer<SelectedStatement?>();
      await open(tester, mobile: true);
      await tester.enterText(find.byType(TextField), 'private');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Новый импорт'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выбрать файл'));
      await tester.pump();
      auth.changeUser('another-user');
      await tester.pumpAndSettle();
      picker.pending!.complete(
        SelectedStatement('private.csv', Uint8List.fromList([1])),
      );
      await tester.pumpAndSettle();
      expect(find.text('private.csv'), findsNothing);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    },
  );
  testWidgets('changes a preview category before confirmation', (tester) async {
    await open(tester);
    await prepare(tester);
    await tester.ensureVisible(find.text('Продукты'));
    await tester.pumpAndSettle();
    final rowPosition = tester.getTopLeft(find.text('Строка 2'));
    final loadsBefore = imports.detailLoads;
    imports.categorySave = Completer<void>();
    await tester.tap(find.text('Продукты'));
    await tester.pumpAndSettle();
    expect(find.text('Транспорт'), findsOneWidget);
    expect(find.text('Зарплата'), findsNothing);
    await tester.tap(find.text('Транспорт'));
    await tester.pumpAndSettle();
    expect(find.text('Продукты'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Строка 2')), rowPosition);
    imports.categorySave!.complete();
    await tester.pumpAndSettle();
    expect(imports.savedCategoryId, 'transport');
    expect(find.text('Транспорт'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Строка 2')), rowPosition);
    expect(imports.detailLoads, loadsBefore);
  });

  testWidgets('keeps the previous category if saving fails', (tester) async {
    await open(tester);
    await prepare(tester);
    imports.categorySave = Completer<void>();
    await tester.ensureVisible(find.text('Продукты'));
    await tester.tap(find.text('Продукты'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Транспорт'));
    await tester.pumpAndSettle();
    imports.categorySave!.completeError(Exception('save failed'));
    await tester.pumpAndSettle();
    expect(find.text('Продукты'), findsOneWidget);
    expect(
      find.text('Не удалось сохранить категорию. Попробуйте ещё раз.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'shows Gmail authorization failure without exposing message data',
    (tester) async {
      imports.gmailActivity = const GmailActivity(
        lastRun: '2026-11-17T00:00:00Z',
        errorCode: 'authorization_expired',
        scanned: 1,
        failedAttachments: 1,
      );
      await open(tester);
      await tester.tap(find.textContaining('Gmail ·'));
      await tester.pumpAndSettle();
      expect(
        find.text('Доступ к Gmail истёк. Подключите аккаунт заново.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Записей об ошибках вложений: 1.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('shows an incorrect ACBA password without revealing it', (
    tester,
  ) async {
    imports.gmailActivity = const GmailActivity(
      lastRun: '2026-11-17T00:00:00Z',
      errorCode: 'acba_password_invalid',
      failed: 1,
      failedAttachments: 1,
    );
    await open(tester);
    await tester.tap(find.textContaining('Gmail ·'));
    await tester.pumpAndSettle();
    expect(
      find.text('Пароль выписки ACBA неверный. Обновите секрет.'),
      findsOneWidget,
    );
  });

  testWidgets('shows Gmail attachment failures by account and reason', (
    tester,
  ) async {
    imports.gmailActivity = const GmailActivity(
      failedAttachments: 2,
      attachmentFailures: [
        GmailAttachmentFailure(
          'a1',
          'ameria_format_unsupported',
          2,
          filename: 'synthetic.xlsx',
        ),
      ],
    );
    await open(tester);
    await tester.tap(find.textContaining('Gmail ·'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Мой счёт · synthetic.xlsx · 2: Формат выписки Ameria пока не поддерживается.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('pages long previews and finds matches beyond the first page', (
    tester,
  ) async {
    imports.prepared = true;
    imports.fixtureRows = [
      for (var row = 2; row <= 42; row++)
        ImportRow(
          id: 'item-$row',
          rowNumber: row,
          date: '2026-11-11',
          type: 'expense',
          amount: '1',
          currency: 'AMD',
          accountAmount: '1',
          category: 'Продукты',
          description: 'Покупка $row',
          candidateCount: row == 42 ? 1 : 0,
          candidateSignature: row == 42 ? 'signature' : null,
        ),
    ];
    await open(tester, mobile: true);
    final batch = find.text('test.csv');
    expect(batch.hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(batch);
    await tester.pumpAndSettle();
    expect(find.text('Предпросмотр выписки').hitTestable(), findsOneWidget);
    expect(find.text('Покупка 42'), findsOneWidget);
    expect(find.text('Покупка 2'), findsNothing);
    expect(find.text('Проверить совпадения · 1 из 41'), findsOneWidget);
    final all = find.text('Все строки (41)');
    await tester.ensureVisible(all);
    await tester.pumpAndSettle();
    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(find.text('Строки 1–20 из 41'), findsOneWidget);
    expect(find.text('Покупка 42'), findsNothing);

    final more = find.byTooltip('Следующая страница выписки').first;
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('Строки 21–40 из 41'), findsOneWidget);

    final review = find.text('Требуют проверки (1)');
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('Покупка 42'), findsOneWidget);
    expect(find.text('Покупка 22'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('guided review advances and finishes without importing', (
    tester,
  ) async {
    ImportRow row(int i, {bool skipped = false}) => ImportRow(
      id: 'item-$i',
      rowNumber: i,
      date: '2026-12-01',
      type: 'expense',
      amount: '10',
      currency: 'AMD',
      accountAmount: '10',
      category: 'Продукты',
      description: 'Магазин $i',
      candidateCount: 1,
      candidateSignature: 'v',
      duplicateDecision: skipped ? 'skip' : null,
      duplicateSignature: skipped ? 'v' : null,
    );
    imports.fixtureRows = [row(1), row(2)];
    await open(tester);
    await prepare(tester);
    for (var i = 1; i <= 2; i++) {
      final skip = find.text('Пропустить строку').first;
      await tester.ensureVisible(skip);
      await tester.pumpAndSettle();
      imports.fixtureRows = [row(1, skipped: true), row(2, skipped: i == 2)];
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(find.text('Магазин $i'), findsNothing);
      if (i == 1) expect(find.text('Магазин 2'), findsOneWidget);
    }
    expect(find.text('Все совпадения проверены.'), findsOneWidget);
    expect(find.text('К подтверждению'), findsOneWidget);
    expect(imports.status, 'ready');
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('prepares a private preview and confirms once', (tester) async {
    await open(tester);
    await prepare(tester);
    expect(imports.submittedAccount, 'a1');
    expect(imports.submittedOwner, 'test-user');
    expect(
      find.ancestor(
        of: find.text('Покупка'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    expect(find.text('Предпросмотр выписки'), findsOneWidget);
    expect(find.text('Мой счёт · AMD'), findsOneWidget);
    expect(find.text('−12.34 EUR'), findsOneWidget);
    expect(find.text('По счёту: 5 000.00 AMD'), findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(find.text('Подтвердить импорт')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Подтвердить импорт'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Подтвердить'));
    await tester.pumpAndSettle();
    expect(imports.confirms, 1);
    expect(find.text('Импортирован'), findsOneWidget);
    expect(find.text('Подтвердить импорт'), findsNothing);
  });
  testWidgets('asks to review updated categories before confirming', (
    tester,
  ) async {
    imports.needsCategoryReview = true;
    await open(tester);
    await prepare(tester);
    await Scrollable.ensureVisible(
      tester.element(find.text('Подтвердить импорт')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Подтвердить импорт'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Подтвердить'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Правила изменились: категории обновлены.'),
      findsWidgets,
    );
    expect(imports.confirms, 0);
    expect(imports.status, 'ready');
  });
  testWidgets(
    'requests a password only for an encrypted file and clears it after preparation',
    (tester) async {
      picker.selection = SelectedStatement(
        'sample.xlsx',
        Uint8List.fromList([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]),
      );
      imports.format = 'acba_xlsx_v1';
      await open(tester);
      await prepare(tester, password: 'synthetic-only');
      expect(imports.submittedPassword, 'synthetic-only');
      expect(find.text('ACBA XLSX'), findsOneWidget);
      expect(find.text('Пароль от файла ACBA'), findsNothing);
    },
  );
  testWidgets('requires explicit review of a possible duplicate', (
    tester,
  ) async {
    imports.hasCandidate = true;
    await open(tester);
    await prepare(tester);
    expect(
      find.text('Возможное совпадение — проверьте строку'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNull,
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('Пропустить строку')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пропустить строку'));
    await tester.pumpAndSettle();
    expect(find.text('Решение: пропустить'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNotNull,
    );
  });
  testWidgets('Raiffeisen skips can be confirmed or kept explicitly', (
    tester,
  ) async {
    imports.format = 'raiffeisen_csv_v1';
    imports.hasCandidate = true;
    imports.reviewDecision = 'skip';
    await open(tester);
    await prepare(tester);
    expect(find.textContaining('до 6 часов'), findsOneWidget);
    expect(find.text('Пропущены (1)'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNotNull,
    );
    final keep = find.text('Импортировать строку');
    await Scrollable.ensureVisible(tester.element(keep), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(imports.reviewDecision, 'keep');
    expect(find.text('Новые (1)'), findsOneWidget);
  });

  testWidgets('keeps duplicate preview visible while the decision refreshes', (
    tester,
  ) async {
    imports.hasCandidate = true;
    await open(tester);
    await prepare(tester);
    final action = find.text('Импортировать строку');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    final rowPosition = tester.getTopLeft(find.text('Строка 2'));
    imports.detailRefresh = Completer<void>();
    await tester.tap(action);
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Возможное совпадение — проверьте строку'),
      findsOneWidget,
    );
    expect(tester.getTopLeft(find.text('Строка 2')), rowPosition);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Импортировать строку'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNull,
    );
    imports.detailRefresh!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Решение: импортировать'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Строка 2')), rowPosition);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'shows an automatic notification match without requiring a decision',
    (tester) async {
      imports.hasCandidate = true;
      imports.automaticNotificationMatch = true;
      await open(tester);
      await prepare(tester);
      expect(find.text('Совпали с уведомлениями (1)'), findsOneWidget);
      expect(
        find.text('Новая операция свяжется с уведомлением.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Подтвердить импорт'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'confirmation counts only the pending notification as a new posting',
    (tester) async {
      imports.fixtureRows = [
        for (final type in ['transaction', 'notification'])
          ImportRow(
            id: type,
            rowNumber: type == 'transaction' ? 2 : 3,
            date: '2026-11-11',
            type: 'expense',
            amount: '10',
            currency: 'AMD',
            accountAmount: '10',
            category: 'Продукты',
            candidateCount: 1,
            automaticNotificationMatch: type,
          ),
      ];
      imports.confirmedMatches = {
        'transaction': (type: 'transaction', description: 'Магазин'),
        'notification': (type: 'notification', description: 'Кафе'),
      };
      await open(tester, mobile: true);
      await prepare(tester);
      final confirm = find.text('Подтвердить импорт');
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Будет добавлено операций: 1,'),
        findsOneWidget,
      );
      expect(find.textContaining('Уже есть в операциях: 1.'), findsOneWidget);
      await tester.tap(find.text('Подтвердить'));
      await tester.pumpAndSettle();
      expect(find.text('Итоги импорта').hitTestable(), findsOneWidget);
      expect(find.text('Совпали с уведомлениями (2)'), findsOneWidget);
      expect(find.text('В уведомлении: Кафе'), findsOneWidget);
    },
  );

  testWidgets('shows the statement without guessing matches on older servers', (
    tester,
  ) async {
    imports.status = 'completed';
    imports.confirmedMatches = null;
    imports.reviewDecision = 'skip';
    await open(tester);
    await prepare(tester);
    expect(find.text('Итоги импорта'), findsOneWidget);
    expect(find.text('Покупка'), findsOneWidget);
    expect(find.textContaining('после обновления сервера'), findsOneWidget);
    expect(find.text('Дубль пропущен'), findsNothing);
    expect(find.textContaining('Требуют проверки'), findsNothing);
  });

  testWidgets('reopens confirmed reconciliation with distinct row outcomes', (
    tester,
  ) async {
    imports.fixtureRows = [
      for (var i = 0; i < 4; i++)
        ImportRow(
          id: 'item-$i',
          rowNumber: i + 2,
          date: '2026-11-11',
          type: 'expense',
          amount: '10',
          currency: 'AMD',
          accountAmount: '10',
          category: 'Продукты',
          description: 'Строка банка $i',
          duplicateDecision: ['skip', 'keep', 'skip', null][i],
        ),
    ];
    imports.confirmedMatches = {
      'item-0': (type: 'transaction', description: 'Магазин'),
      'item-1': (type: 'notification', description: 'Кафе'),
    };
    imports.status = 'completed';
    imports.prepared = true;
    await open(tester, mobile: true);
    final batch = find.text('test.csv');
    expect(batch.hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(batch);
    await tester.pumpAndSettle();
    expect(find.text('Сверка выписки'), findsOneWidget);
    expect(find.text('Итоги импорта'), findsOneWidget);
    expect(find.text('Все строки (4)'), findsOneWidget);
    expect(find.textContaining('Требуют проверки'), findsNothing);
    expect(find.text('Подтвердить импорт'), findsNothing);
    await tester.tap(find.text('Совпали с уведомлениями (2)'));
    await tester.pumpAndSettle();
    expect(find.text('В операции: Магазин'), findsOneWidget);
    expect(find.text('В уведомлении: Кафе'), findsOneWidget);
    expect(find.text('Строка банка 2'), findsNothing);
    await tester.tap(find.text('Пропущены (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Строка банка 2'), findsOneWidget);
    expect(find.text('Строка банка 0'), findsNothing);
    await tester.tap(find.text('Новые (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Строка банка 3'), findsOneWidget);
    expect(find.text('Строка банка 1'), findsNothing);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('История'), findsOneWidget);
    expect(find.text('Итоги импорта'), findsNothing);
  });

  testWidgets('labels Ameria XLSX in the preview', (tester) async {
    imports.format = 'ameria_xlsx_v1';
    await open(tester);
    await prepare(tester);
    expect(find.text('Ameria XLSX'), findsOneWidget);
  });
  testWidgets('prepares a completed statement again after confirmation', (
    tester,
  ) async {
    imports.status = 'completed';
    await open(tester);
    await prepare(tester);
    await Scrollable.ensureVisible(
      tester.element(find.text('Подготовить повторно')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Подготовить повторно'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Подготовить повторно'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Готов к подтверждению'), findsWidgets);
    expect(find.text('Подтвердить импорт'), findsOneWidget);
  });
  testWidgets('shows invalid rows and prevents partial confirmation', (
    tester,
  ) async {
    imports.status = 'invalid';
    await open(tester);
    await prepare(tester);
    expect(find.text('Строка 2: Ошибка суммы.'), findsOneWidget);
    expect(find.text('Подтвердить импорт'), findsNothing);
    await Scrollable.ensureVisible(
      tester.element(find.text('Отменить подготовку')),
      alignment: 0.3,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отменить подготовку'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Отменить подготовку'),
      ),
    );
    await tester.pumpAndSettle();
    expect(imports.cancellations, 1);
    expect(find.text('Отменён'), findsOneWidget);
  });
  testWidgets('clears pending selection when the user changes', (tester) async {
    picker.pending = Completer<SelectedStatement?>();
    await open(tester);
    await tester.tap(find.text('Выбрать файл'));
    await tester.pump();
    auth.changeUser('other-user');
    await tester.pump();
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Выбрать файл'),
          )
          .onPressed,
      isNotNull,
    );
    picker.pending!.complete(
      SelectedStatement('private.csv', Uint8List.fromList([1])),
    );
    await tester.pumpAndSettle();
    expect(find.text('private.csv'), findsNothing);
    expect(imports.prepared, isFalse);
  });
  testWidgets('does not confirm an import for an archived account', (
    tester,
  ) async {
    imports.prepared = true;
    await open(tester, activeAccount: false);
    await tester.ensureVisible(find.text('test.csv'));
    await tester.tap(find.text('test.csv'));
    await tester.pumpAndSettle();
    expect(find.textContaining('счёт архивирован'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Подтвердить импорт'),
          )
          .onPressed,
      isNull,
    );
  });
  testWidgets('preview fits on a narrow screen with large sums', (
    tester,
  ) async {
    await open(tester, mobile: true);
    await prepare(tester);
    await tester.ensureVisible(find.text('Подтвердить импорт'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
