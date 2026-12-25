import 'package:cash_radar/features/accounts/accounts_repository.dart';
import 'package:cash_radar/features/analytics/period_report.dart';
import 'package:cash_radar/features/dashboard/radar_attention.dart';
import 'package:cash_radar/features/dashboard/radar_attention_data.dart';
import 'package:cash_radar/features/dashboard/radar_data.dart';
import 'package:cash_radar/features/dashboard/radar_insights_provider.dart';
import 'package:cash_radar/features/imports/import_repository.dart';
import 'package:cash_radar/features/settings/currency_repository.dart';
import 'package:cash_radar/features/transactions/notification_matches_repository.dart';
import 'package:cash_radar/features/transactions/pending_notifications_dialog.dart';
import 'package:cash_radar/features/transactions/transactions_repository.dart';
import 'package:cash_radar/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'analytics_test.dart' show MemoryCurrency;
import 'import_management_test.dart' show ImportAccounts, MemoryImports;
import 'support/fake_auth.dart';
import 'transaction_management_test.dart'
    show MemoryTransactions, MemoryNotificationMatches;

TransactionEntry entry([Map<String, dynamic> changes = const {}]) =>
    TransactionEntry.fromJson({
      'id': 'e',
      'account_id': 'a',
      'account_active': true,
      'account_name': 'Карта',
      'transaction_type': 'expense',
      'transaction_date': dateKey(DateTime.now()),
      'amount': '7',
      'account_amount': '7',
      'currency': 'AMD',
      'account_currency': 'AMD',
      'category_id': 'other',
      'category_name': 'Прочие расходы',
      'status': 'confirmed',
      'categorization_source': 'fallback',
      'is_internal_transfer': false,
      ...changes,
    });

void main() {
  test(
    'review excludes manual choices, transfers and nonconfirmed transactions',
    () {
      expect(entry().needsCategoryReview, isTrue);
      expect(
        entry({
          'category_name': 'Прочие доходы',
          'transaction_type': 'income',
        }).needsCategoryReview,
        isTrue,
      );
      for (final change in <Map<String, dynamic>>[
        {'categorization_source': 'manual'},
        {'category_name': 'Техника'},
        {'is_internal_transfer': true},
        {'transfer_group_id': 'g'},
        {'status': 'pending'},
      ]) {
        expect(entry(change).needsCategoryReview, isFalse);
      }
    },
  );

  testWidgets(
    'attention opens the existing review flows and refreshes on return',
    (tester) async {
      final auth = FakeAuth()..active = true;
      addTearDown(auth.controller.close);
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var data = RadarAttentionData(
        notifications: 1,
        categories: 1,
        statements: [
          (id: 'batch', filename: 'test.csv', created: DateTime(2026, 1, 1)),
        ],
      );
      final transactions = MemoryTransactions()
        ..entries.addAll([
          entry(),
          entry({'id': 'm', 'categorization_source': 'manual'}),
          entry({'id': 'old', 'transaction_date': '2000-01-01'}),
        ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountsRepositoryProvider.overrideWithValue(ImportAccounts()),
            currencyRepositoryProvider.overrideWithValue(MemoryCurrency()),
            importsRepositoryProvider.overrideWithValue(
              MemoryImports()..prepared = true,
            ),
            transactionsRepositoryProvider.overrideWithValue(transactions),
            notificationMatchesRepositoryProvider.overrideWithValue(
              MemoryNotificationMatches(),
            ),
            radarInsightsLoaderProvider.overrideWithValue(
              (_) async => const [],
            ),
            radarLoaderProvider.overrideWithValue(
              (date, code) async => RadarData.fromEvents(date, code, []),
            ),
            radarAttentionLoaderProvider.overrideWithValue(
              (owner, day) async => data,
            ),
          ],
          child: CashRadarApp(auth: auth),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      final card = find.byType(RadarAttention);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -320));
      await tester.pumpAndSettle();
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: card, matching: find.text('3')),
        findsOneWidget,
      );
      await tap(find.text('Требуют внимания'));
      expect(find.textContaining('test.csv'), findsOneWidget);
      await tap(find.text('Сверить уведомления'));
      expect(find.byType(PendingNotificationsDialog), findsOneWidget);
      data = RadarAttentionData(
        notifications: 0,
        categories: 1,
        statements: data.statements,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.text('Требуют внимания'));
      expect(find.text('Сверить уведомления'), findsNothing);
      await tap(find.text('Уточнить категории'));
      expect(find.text('История операций · 1'), findsOneWidget);
      data = RadarAttentionData(
        notifications: 0,
        categories: 0,
        statements: data.statements,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.text('Требуют внимания'));
      expect(find.text('Уточнить категории'), findsNothing);
      await tap(find.text('Проверить выписку'));
      expect(find.text('Сверка выписки'), findsOneWidget);
      data = const RadarAttentionData(
        notifications: 0,
        categories: null,
        statements: [],
      );
      await tap(find.byTooltip('Назад'));
      expect(find.text('Повторить проверку'), findsOneWidget);
      data = const RadarAttentionData(
        notifications: 4,
        categories: null,
        statements: [],
      );
      await tap(find.text('Повторить проверку'));
      expect(find.text('4+'), findsOneWidget);
      await tap(find.text('Требуют внимания'));
      expect(find.text('Сверить уведомления'), findsOneWidget);
      expect(find.text('Часть данных не загрузилась'), findsOneWidget);
      data = const RadarAttentionData(
        notifications: 0,
        categories: 0,
        statements: [],
      );
      await tap(find.text('Повторить проверку'));
      expect(find.text('Всё разобрано'), findsOneWidget);
    },
  );
}
