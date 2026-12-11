import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'auth_navigation.dart';
import 'main_scroll_area.dart';
import 'theme_preference.dart';

const _destinations = [
  (
    path: '/dashboard',
    label: 'Обзор',
    icon: Icons.space_dashboard_outlined,
    selected: Icons.space_dashboard,
  ),
  (
    path: '/analytics',
    label: 'Аналитика',
    icon: Icons.pie_chart_outline,
    selected: Icons.pie_chart,
  ),
  (
    path: '/accounts',
    label: 'Счета',
    icon: Icons.account_balance_wallet_outlined,
    selected: Icons.account_balance_wallet,
  ),
  (
    path: '/transactions',
    label: 'Операции',
    icon: Icons.receipt_long_outlined,
    selected: Icons.receipt_long,
  ),
  (
    path: '/imports',
    label: 'Импорт',
    icon: Icons.file_upload_outlined,
    selected: Icons.file_upload,
  ),
  (
    path: '/settings',
    label: 'Настройки',
    icon: Icons.settings_outlined,
    selected: Icons.settings,
  ),
];

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = GoRouterState.of(context).uri.path;
    final index = _destinations.indexWhere((item) => item.path == path);
    final selected = index < 0 ? 0 : index;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final fullWidthAccounts = wide && path == '/accounts';
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final darkMode = ref.watch(appDarkModeProvider);
    final themeToggle = IconButton(
      tooltip: darkMode ? 'Светлая тема' : 'Тёмная тема',
      onPressed: () => ref.read(appDarkModeProvider.notifier).toggle(),
      icon: Icon(
        darkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
      ),
    );
    final auth = ref.watch(authNavigationProvider);
    void navigate(int value) {
      if (_destinations[value].path == '/settings') {
        context.push('/settings');
      } else {
        context.go(_destinations[value].path);
      }
    }

    const mobileIndexes = [0, 2, 3, 1];
    final mobileSelected = mobileIndexes.indexOf(selected);

    Future<void> openMore() async {
      final destination = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetContext) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Text(
                    'Ещё',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
                for (final i in [4, 5])
                  ListTile(
                    leading: Icon(_destinations[i].icon),
                    title: Text(_destinations[i].label),
                    trailing: i == selected
                        ? const Icon(Icons.check_rounded)
                        : const Icon(Icons.chevron_right),
                    selected: i == selected,
                    onTap: () => Navigator.of(sheetContext).pop(i),
                  ),
              ],
            ),
          ),
        ),
      );
      if (destination != null && context.mounted) navigate(destination);
    }

    if (path == '/settings' || path.startsWith('/settings/')) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('CashRadar'),
          leading: IconButton(
            tooltip: 'Назад',
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else if (path != '/settings') {
                context.go('/settings');
              } else {
                context.go('/dashboard');
              }
            },
          ),
        ),
        body: MainScrollArea(
          key: ValueKey(path),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 40 : 20,
                    wide ? 36 : 24,
                    wide ? 40 : 20,
                    0,
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final content = SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: fullWidthAccounts ? double.infinity : 1200,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              fullWidthAccounts ? 0 : (wide ? 40 : 20),
              wide ? 36 : 24,
              fullWidthAccounts ? 0 : (wide ? 40 : 20),
              0,
            ),
            child: Column(
              children: [
                ListenableBuilder(
                  listenable: auth,
                  builder: (context, _) => auth.hasError
                      ? const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text(
                            'Не удалось обновить сессию. Проверьте подключение.',
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );

    return Scaffold(
      appBar: wide
          ? null
          : AppBar(title: const Text('CashRadar'), actions: [themeToggle]),
      body: wide
          ? Row(
              children: [
                SafeArea(
                  right: false,
                  child: NavigationRail(
                    selectedIndex: selected,
                    onDestinationSelected: navigate,
                    scrollable: true,
                    extended: MediaQuery.sizeOf(context).width >= 1000,
                    leading: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 22),
                      child: Image(
                        image: AssetImage('assets/brand/icon.png'),
                        width: 36,
                        height: 36,
                      ),
                    ),
                    trailing: Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: themeToggle,
                    ),
                    destinations: [
                      for (final item in _destinations)
                        NavigationRailDestination(
                          icon: Icon(item.icon),
                          selectedIcon: Icon(item.selected),
                          label: Text(item.label),
                        ),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: MainScrollArea(key: ValueKey(path), child: content),
                ),
              ],
            )
          : content,
      bottomNavigationBar: wide || keyboardVisible
          ? null
          : NavigationBar(
              selectedIndex: mobileSelected < 0 ? 4 : mobileSelected,
              onDestinationSelected: (index) {
                if (index == 4) {
                  openMore();
                } else {
                  navigate(mobileIndexes[index]);
                }
              },
              destinations: [
                for (final index in mobileIndexes)
                  NavigationDestination(
                    icon: Icon(_destinations[index].icon),
                    selectedIcon: Icon(_destinations[index].selected),
                    label: _destinations[index].label,
                  ),
                const NavigationDestination(
                  icon: Icon(Icons.more_horiz),
                  selectedIcon: Icon(Icons.more_horiz),
                  label: 'Ещё',
                ),
              ],
            ),
    );
  }
}
