import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
  final _areas = [
    for (final _ in AppTab.values) GlobalKey<MainScrollAreaState>(),
  ];

  void _select(AppTab tab) {
    final reselected = tab.index == widget.shell.currentIndex;
    if (!reselected || MediaQuery.sizeOf(context).width < desktopBreakpoint) {
      HapticFeedback.selectionClick();
    }
    if (reselected) {
      _areas[tab.index].currentState?.scrollToStart();
      return;
    }
    // A report drill-down must not replace the user's normal transaction list.
    widget.shell.goBranch(
      tab.index,
      initialLocation: tab == AppTab.transactions,
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final showBottomBar = !wide && MediaQuery.viewInsetsOf(context).bottom == 0;
    final darkMode = ref.watch(appDarkModeProvider);
    void openSettings() => context.push('/settings');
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
    final selected = AppTab.values[widget.shell.currentIndex];
    final auth = ref.watch(authNavigationProvider);
    return Scaffold(
      extendBody: true,
      appBar: wide
          ? null
          : AppBar(title: const Text('CashRadar'), actions: actions),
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
                      index: selected.index,
                      children: [
                        for (final tab in AppTab.values)
                          TickerMode(
                            enabled: tab == selected,
                            child: MainScrollArea(
                              key: _areas[tab.index],
                              child: _PageContent(
                                fullWidth: wide && tab == AppTab.accounts,
                                child: widget.branches[tab.index],
                              ),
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
          ? FloatingNavBar(selected: selected, onSelected: _select)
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

class DetailShell extends StatelessWidget {
  const DetailShell({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final path = GoRouterState.of(context).uri.path;
    final statement = path.startsWith('/imports/');
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;

    void openSettings() {
      if (statement) {
        context.push('/settings');
      } else if (path != '/settings') {
        context.go('/settings');
      }
    }

    final page = Scaffold(
      appBar: wide && path == '/settings'
          ? null
          : AppBar(
              title: statement
                  ? const Text('Сверка выписки')
                  : wide
                  ? null
                  : const Text('CashRadar'),
              leading: IconButton(
                tooltip: 'Назад',
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else if (statement) {
                    context.go('/imports');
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
        child: SafeArea(child: _PageContent(child: child)),
      ),
    );

    return Row(
      children: [
        if (wide)
          DesktopSidebar(
            selected: statement ? AppTab.imports : null,
            onSelected: (tab) => context.go(tab.path),
            onSettings: openSettings,
          ),
        Expanded(child: page),
      ],
    );
  }
}
