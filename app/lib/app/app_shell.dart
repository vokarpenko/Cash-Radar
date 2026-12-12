import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/categorization/rules_navigation.dart';
import 'app_navigation.dart';
import 'auth_navigation.dart';
import 'desktop_sidebar.dart';
import 'floating_nav_bar.dart';
import 'main_scroll_area.dart';
import 'theme_preference.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell, required this.branches});

  final StatefulNavigationShell shell;
  final List<Widget> branches;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  String _settingsOrigin = '/dashboard';
  final _areas = [
    for (final _ in AppTab.values) GlobalKey<MainScrollAreaState>(),
  ];

  void _select(AppTab tab) {
    final path = GoRouterState.of(context).uri.path;
    final reselected =
        tab.index == widget.shell.currentIndex && path == tab.path;
    if (!reselected || MediaQuery.sizeOf(context).width < desktopBreakpoint) {
      HapticFeedback.selectionClick();
    }
    if (reselected) {
      _areas[tab.index].currentState?.scrollToStart();
      return;
    }
    // The sidebar always opens the list, even after visiting a statement or report.
    widget.shell.goBranch(tab.index, initialLocation: true);
  }

  Widget _settingsNavigator(BuildContext context, bool wide) {
    final navigator = widget.branches.last;
    final theme = Theme.of(context);
    if (wide || theme.platform != TargetPlatform.android) return navigator;

    // Predictive back rounds the nested viewport, clipping the settings title.
    return Theme(
      data: theme.copyWith(
        pageTransitionsTheme: PageTransitionsTheme(
          builders: {
            ...theme.pageTransitionsTheme.builders,
            TargetPlatform.android: const FadeForwardsPageTransitionsBuilder(),
          },
        ),
      ),
      child: navigator,
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final index = widget.shell.currentIndex;
    final path = GoRouterState.of(context).uri.path;
    final settings = path == '/settings' || path.startsWith('/settings/');
    final selected = settings ? null : AppTab.values[index];
    final statement = path.startsWith('/imports/');
    final showBottomBar =
        !wide &&
        !settings &&
        !statement &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    final darkMode = ref.watch(appDarkModeProvider);
    void openSettings() {
      if (settings) {
        if (RulesSection.pageTitle(path) != null) context.go('/settings');
        return;
      }
      _settingsOrigin = GoRouterState.of(context).uri.toString();
      if (wide) {
        context.go('/settings');
      } else {
        context.openDetail('/settings');
      }
    }

    final actions = [
      IconButton(
        tooltip: 'Настройки',
        icon: const Icon(Icons.settings_outlined),
        onPressed: openSettings,
      ),
      IconButton(
        tooltip: darkMode ? 'Светлая тема' : 'Тёмная тема',
        onPressed: () => ref.read(appDarkModeProvider.notifier).toggle(),
        icon: Icon(
          darkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
        ),
      ),
    ];
    final auth = ref.watch(authNavigationProvider);
    return Scaffold(
      extendBody: true,
      appBar: wide
          ? null
          : AppBar(
              title: Text(
                statement
                    ? 'Сверка выписки'
                    : RulesSection.pageTitle(path) ?? 'CashRadar',
              ),
              leading: settings || statement
                  ? IconButton(
                      tooltip: 'Назад',
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go(switch (path) {
                            '/settings' => _settingsOrigin,
                            _ when statement => '/imports',
                            _ => '/settings',
                          });
                        }
                      },
                    )
                  : null,
              actions: settings || statement ? null : actions,
            ),
      body: Row(
        children: [
          if (wide)
            DesktopSidebar(
              selected: selected,
              onSelected: _select,
              onSettings: openSettings,
            ),
          Expanded(
            child: SafeArea(
              bottom: !showBottomBar,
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
                  Expanded(
                    child: IndexedStack(
                      index: index,
                      children: [
                        for (final tab in AppTab.values)
                          TickerMode(
                            enabled: tab.index == index,
                            child: MainScrollArea(
                              key: _areas[tab.index],
                              child: _PageContent(
                                fullWidth: wide && tab == AppTab.accounts,
                                child: widget.branches[tab.index],
                              ),
                            ),
                          ),
                        TickerMode(
                          enabled: index == AppTab.values.length,
                          child: _PageContent(
                            child: _settingsNavigator(context, wide),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: showBottomBar
          ? FloatingNavBar(selected: selected!, onSelected: _select)
          : null,
    );
  }
}

class _PageContent extends StatelessWidget {
  const _PageContent({required this.child, this.fullWidth = false});

  final Widget child;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final horizontal = fullWidth ? 0.0 : (wide ? 40.0 : 20.0);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: fullWidth ? double.infinity : 1200,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            wide ? 36 : 24,
            horizontal,
            0,
          ),
          child: child,
        ),
      ),
    );
  }
}
