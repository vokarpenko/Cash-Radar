import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/accounts/accounts_repository.dart';
import '../features/analytics/analytics_repository.dart';
import '../features/analytics/period_report.dart';
import '../features/dashboard/radar_data.dart';
import '../features/auth/auth_service.dart';
import '../features/auth/fast_login.dart';
import '../features/categorization/ai_rules_repository.dart';
import '../features/categorization/rules_repository.dart';
import '../features/imports/import_repository.dart';
import '../features/notifications/notification_bridge.dart';
import '../features/settings/currency_repository.dart';
import '../features/transactions/notification_matches_repository.dart';
import '../features/transactions/transactions_repository.dart';
import 'tab_storage.dart';

final authServiceProvider = Provider<AuthService>(
  (ref) => throw StateError('AuthService is not configured'),
  dependencies: const [],
);
final initialRecoveryProvider = Provider<bool>(
  (ref) => false,
  dependencies: const [],
);

class AuthNavigation extends ChangeNotifier {
  AuthNavigation(
    this.auth, {
    required bool initialRecovery,
    required this.onIdentityChanged,
    this.fastLogin,
  }) : hasSession = auth.hasSession,
       userId = auth.userId,
       recovery = initialRecovery && auth.hasSession {
    unawaited(
      NotificationBridge.syncOwner(
        userId ?? fastLogin?.record?.owner,
      ).catchError((_) {}),
    );
    _subscription = auth.changes.listen(
      _onChange,
      onError: (Object error, StackTrace stack) {
        hasError = true;
        notifyListeners();
      },
    );
  }

  final AuthService auth;
  final FastLoginController? fastLogin;
  final VoidCallback onIdentityChanged;
  late final StreamSubscription<AuthState> _subscription;
  bool hasSession;
  String? userId;
  bool recovery;
  bool hasError = false;

  void _onChange(AuthState state) {
    final valid = state.session != null && !state.session!.isExpired;
    final nextId = valid ? state.session!.user.id : null;
    if (userId != nextId) {
      userId = nextId;
      unawaited(
        NotificationBridge.syncOwner(
          nextId ?? fastLogin?.record?.owner,
        ).catchError((_) {}),
      );
      onIdentityChanged();
    }
    hasSession = valid;
    if (state.event == AuthChangeEvent.passwordRecovery) recovery = true;
    if (state.event == AuthChangeEvent.signedOut) recovery = false;
    hasError = false;
    notifyListeners();
  }

  void finishRecovery() {
    recovery = false;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

final authNavigationProvider = Provider<AuthNavigation>(
  (ref) {
    final controller = AuthNavigation(
      ref.watch(authServiceProvider),
      initialRecovery: ref.watch(initialRecoveryProvider),
      fastLogin: ref.watch(fastLoginProvider),
      onIdentityChanged: () {
        ref.invalidate(tabStorageProvider);
        ref.invalidate(accountsProvider, asReload: true);
        ref.invalidate(monthlyAnalyticsProvider, asReload: true);
        ref.invalidate(periodReportProvider, asReload: true);
        ref.invalidate(radarDataProvider, asReload: true);
        ref.invalidate(baseCurrencyProvider, asReload: true);
        ref.invalidate(transactionsProvider, asReload: true);
        ref.invalidate(pendingNotificationsProvider);
        ref.invalidate(matchedNotificationsProvider);
        ref.invalidate(notificationMatchCandidatesProvider);
        ref.invalidate(transactionCategoriesProvider);
        ref.invalidate(importBatchesProvider, asReload: true);
        ref.invalidate(importDetailProvider, asReload: true);
        ref.invalidate(gmailActivityProvider);
        ref.invalidate(rulesProvider, asReload: true);
        ref.invalidate(aiMerchantsProvider, asReload: true);
      },
    );
    ref.onDispose(controller.dispose);
    return controller;
  },
  dependencies: [
    authServiceProvider,
    initialRecoveryProvider,
    fastLoginProvider,
    tabStorageProvider,
    accountsProvider,
    monthlyAnalyticsProvider,
    periodReportProvider,
    radarDataProvider,
    baseCurrencyProvider,
    transactionsProvider,
    pendingNotificationsProvider,
    matchedNotificationsProvider,
    notificationMatchCandidatesProvider,
    transactionCategoriesProvider,
    importBatchesProvider,
    importDetailProvider,
    gmailActivityProvider,
    rulesProvider,
    aiMerchantsProvider,
  ],
);
