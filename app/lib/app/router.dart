import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/accounts/accounts_screen.dart';
import '../features/analytics/analytics_screen.dart';
import '../features/auth/auth_screen.dart';
import '../features/auth/fast_login.dart';
import '../features/auth/fast_login_screen.dart';
import '../features/auth/local_lock.dart';
import '../features/categorization/rules_navigation.dart';
import '../features/categorization/rules_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/settings/categories_dialog.dart';
import '../features/imports/imports_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/transactions/transactions_screen.dart';
import '../shared/adaptive_dialog.dart';
import 'app_navigation.dart';
import 'app_shell.dart';
import 'auth_navigation.dart';
import 'main_scroll_area.dart';
import 'tab_storage.dart';

String? _returnLocation(Uri uri) {
  if (uri.path == '/login' || uri.path == '/fast-login') {
    final from = Uri.tryParse(uri.queryParameters['from'] ?? '');
    if (from == null || from.hasScheme || from.hasAuthority) return null;
    uri = from;
  }
  final path = uri.path;
  if (path == '/transactions' && uri.hasQuery) {
    // A report's "from" is a date, not the sign-in redirect parameter.
    return uri.removeFragment().toString();
  }
  if (_protectedPaths.contains(path) ||
      path.startsWith('/settings/') ||
      path.startsWith('/imports/')) {
    return path;
  }
  return null;
}

const _protectedPaths = {
  '/dashboard',
  '/analytics',
  '/accounts',
  '/transactions',
  '/imports',
  '/settings',
};

final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authNavigationProvider);
  final fastLogin = auth.fastLogin;
  final localLockEnabled = ref.watch(localLockEnabledProvider);
  final protectedNavigator = GlobalKey<NavigatorState>();
  final router = GoRouter(
    initialLocation: '/dashboard',
    refreshListenable: Listenable.merge([auth, fastLogin]),
    redirect: (context, state) {
      final path = state.uri.path;
      if (auth.hasSession && auth.recovery) {
        return path == '/auth/recovery' ? null : '/auth/recovery';
      }
      final locked = fastLogin?.locked == true;
      if (locked || !auth.hasSession) {
        final destination = locked ? '/fast-login' : '/login';
        if (path == destination) return null;
        final from = _returnLocation(state.uri);
        return Uri(
          path: destination,
          queryParameters: from == null ? null : {'from': from},
        ).toString();
      }
      if (path == '/login' || path == '/fast-login') {
        return _returnLocation(state.uri) ?? '/dashboard';
      }
      if (path == '/' || path == '/auth/recovery') return '/dashboard';
      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        builder: (context, state) => AuthScreen(
          auth: auth.auth,
          onFastLogin: fastLogin?.record != null && fastLoginEnabled
              ? fastLogin!.showFastLogin
              : null,
        ),
      ),
      if (fastLogin != null)
        GoRoute(
          path: '/fast-login',
          builder: (context, state) => FastLoginScreen(controller: fastLogin),
        ),
      GoRoute(
        path: '/auth/recovery',
        builder: (context, state) => AuthScreen(
          auth: auth.auth,
          initialMode: AuthMode.updatePassword,
          onPasswordUpdated: auth.finishRecovery,
        ),
      ),
      ShellRoute(
        navigatorKey: protectedNavigator,
        builder: (context, state, child) =>
            localLockEnabled && auth.userId != null && fastLogin?.record == null
            ? LocalLockGate(
                key: ValueKey(auth.userId),
                owner: auth.userId!,
                offerSetup: fastLogin == null || !fastLoginEnabled,
                signOut: auth.auth.signOut,
                child: child,
              )
            : child,
        routes: [
          StatefulShellRoute(
            builder: (context, state, shell) => shell,
            navigatorContainerBuilder: (context, shell, branches) =>
                AppShell(shell: shell, branches: branches),
            branches: [
              for (final tab in AppTab.values)
                StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: tab.path,
                      builder: (context, state) {
                        // Reports open a separate transaction list with its own filters.
                        if (tab == AppTab.transactions &&
                            state.uri.queryParameters.isNotEmpty) {
                          return TransactionsScreen(
                            key: ValueKey(state.uri.toString()),
                            initialFilters: state.uri.queryParameters,
                          );
                        }
                        return TabStorage(
                          child: switch (tab) {
                            AppTab.dashboard => const DashboardScreen(),
                            AppTab.accounts => const AccountsScreen(),
                            AppTab.transactions => const TransactionsScreen(),
                            AppTab.analytics => const AnalyticsScreen(),
                            AppTab.imports => const ImportsScreen(),
                          },
                        );
                      },
                      routes: [
                        if (tab == AppTab.imports)
                          GoRoute(
                            path: ':batchId',
                            builder: (context, state) {
                              final id = state.pathParameters['batchId']!;
                              return MainScrollArea(
                                key: ValueKey(id),
                                child: ImportsScreen(batchId: id),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              _settingsBranch(protectedNavigator),
            ],
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Страница не найдена.'),
            TextButton(
              onPressed: () => context.go('/dashboard'),
              child: const Text('На главную'),
            ),
          ],
        ),
      ),
    ),
  );
  ref.onDispose(router.dispose);
  return router;
}, dependencies: [authNavigationProvider, localLockEnabledProvider]);

StatefulShellBranch _settingsBranch(GlobalKey<NavigatorState> navigator) {
  return StatefulShellBranch(
    routes: [
      GoRoute(
        path: '/settings',
        builder: (context, state) =>
            const MainScrollArea(child: SettingsScreen()),
        routes: [
          for (final section in SettingsSection.values)
            GoRoute(
              path: section.name,
              pageBuilder: (context, state) {
                final content = MainScrollArea(
                  child: SettingsScreen(section: section),
                );
                return MediaQuery.sizeOf(context).width >= desktopBreakpoint
                    ? NoTransitionPage<void>(key: state.pageKey, child: content)
                    : MaterialPage<void>(key: state.pageKey, child: content);
              },
              routes: [
                if (section == SettingsSection.categories) ...[
                  GoRoute(
                    path: 'list',
                    parentNavigatorKey: navigator,
                    pageBuilder: (context, state) => AdaptiveActionPage(
                      key: state.pageKey,
                      child: const CategoriesDialog(),
                      singleStop: true,
                    ),
                  ),
                  GoRoute(
                    path: 'rules',
                    pageBuilder: (context, state) => _rulesPage(context, state),
                    routes: [
                      for (final item in RulesSection.values)
                        GoRoute(
                          path: item.path,
                          pageBuilder: (context, state) =>
                              _rulesPage(context, state, item),
                        ),
                    ],
                  ),
                ],
              ],
            ),
        ],
      ),
    ],
  );
}

Page<void> _rulesPage(
  BuildContext context,
  GoRouterState state, [
  RulesSection? section,
]) {
  final screen = MainScrollArea(child: RulesScreen(section: section));
  return MediaQuery.sizeOf(context).width >= desktopBreakpoint
      ? NoTransitionPage<void>(key: state.pageKey, child: screen)
      : MaterialPage<void>(key: state.pageKey, child: screen);
}
