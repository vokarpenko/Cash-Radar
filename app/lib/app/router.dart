import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/accounts/accounts_screen.dart';
import '../features/analytics/analytics_screen.dart';
import '../features/auth/auth_screen.dart';
import '../features/auth/fast_login.dart';
import '../features/auth/fast_login_screen.dart';
import '../features/auth/local_lock.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/imports/imports_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/transactions/transactions_screen.dart';
import 'app_navigation.dart';
import 'app_shell.dart';
import 'auth_navigation.dart';
import 'tab_storage.dart';

bool _protectedPath(String path) =>
    _protectedPaths.contains(path) ||
    path.startsWith('/settings/') ||
    path.startsWith('/imports/');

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
  final router = GoRouter(
    initialLocation: '/dashboard',
    refreshListenable: Listenable.merge([auth, fastLogin]),
    redirect: (context, state) {
      final path = state.uri.path;
      if (auth.hasSession && auth.recovery) {
        return path == '/auth/recovery' ? null : '/auth/recovery';
      }
      if (fastLogin?.locked == true) {
        if (path == '/fast-login') return null;
        final from =
            state.uri.queryParameters['from'] ??
            (_protectedPath(path) ? path : null);
        return Uri(
          path: '/fast-login',
          queryParameters: {
            if (from != null && _protectedPath(from)) 'from': from,
          },
        ).toString();
      }
      if (!auth.hasSession) {
        if (path == '/login') return null;
        if (path == '/fast-login') {
          final from = state.uri.queryParameters['from'];
          return Uri(
            path: '/login',
            queryParameters: {
              if (from != null && _protectedPath(from)) 'from': from,
            },
          ).toString();
        }
        final from = _protectedPath(path)
            ? '?from=${Uri.encodeQueryComponent(path)}'
            : '';
        return '/login$from';
      }
      if (path == '/login' || path == '/fast-login') {
        final from = state.uri.queryParameters['from'];
        return from != null && _protectedPath(from) ? from : '/dashboard';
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
                    ),
                  ],
                ),
            ],
          ),
          GoRoute(
            path: '/imports/:batchId',
            builder: (context, state) {
              final id = state.pathParameters['batchId']!;
              return DetailShell(
                child: ImportsScreen(key: ValueKey(id), batchId: id),
              );
            },
          ),
          GoRoute(
            path: '/settings',
            builder: (context, state) =>
                const DetailShell(child: SettingsScreen()),
            routes: [
              GoRoute(
                path: ':section',
                builder: (context, state) {
                  final section = state.pathParameters['section'];
                  if (!{
                    'general',
                    'categories',
                    'notifications',
                    'security',
                    'account',
                  }.contains(section)) {
                    return const DetailShell(child: SettingsScreen());
                  }
                  return DetailShell(
                    child: SettingsScreen(
                      key: ValueKey(section),
                      section: section,
                    ),
                  );
                },
              ),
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
