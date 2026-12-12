import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_navigation.dart';
import 'theme_preference.dart';

const _yellow = Color(0xffffd600);
const _ink = Color(0xff1c1c1e);

class DesktopSidebar extends ConsumerWidget {
  const DesktopSidebar({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.onSettings,
  });

  // Settings is outside the five main branches.
  final AppTab? selected;
  final ValueChanged<AppTab> onSelected;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final border = dark ? const Color(0xff2c2c2e) : const Color(0xffe5e5ea);
    return SizedBox(
      width: 240,
      height: double.infinity,
      child: Material(
        color: dark ? const Color(0xff18181a) : Colors.white,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: border)),
          ),
          child: SafeArea(
            right: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: CustomScrollView(
                primary: false,
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _Brand(),
                        const SizedBox(height: 32),
                        for (final tab in AppTab.values) ...[
                          if (tab != AppTab.dashboard)
                            const SizedBox(height: 6),
                          _SidebarItem(
                            icon: tab.icon,
                            label: tab.label,
                            selected: tab == selected,
                            onTap: () => onSelected(tab),
                          ),
                        ],
                        const Spacer(),
                        Divider(height: 24, thickness: 1, color: border),
                        _SidebarItem(
                          icon: CupertinoIcons.gear_alt,
                          label: 'Настройки',
                          selected: selected == null,
                          onTap: onSettings,
                        ),
                        const SizedBox(height: 6),
                        _SidebarItem(
                          icon: dark
                              ? CupertinoIcons.sun_max
                              : CupertinoIcons.moon,
                          label: dark ? 'Светлая тема' : 'Тёмная тема',
                          onTap: () =>
                              ref.read(appDarkModeProvider.notifier).toggle(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Center the 36 dp mark on the same axis as the 22 dp menu icons.
      padding: const EdgeInsets.only(left: 5),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _yellow,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'CR',
                  style: TextStyle(
                    color: _ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'CashRadar',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? const Color(0xfff5f5f7) : _ink;
    final muted = dark ? const Color(0xff8e8e93) : const Color(0xff6e6e73);
    final radius = BorderRadius.circular(14);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? _yellow : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          mouseCursor: SystemMouseCursors.click,
          borderRadius: radius,
          hoverColor: selected
              ? Colors.transparent
              : dark
              ? Colors.white.withValues(alpha: .06)
              : Colors.black.withValues(alpha: .04),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(icon, size: 22, color: selected ? _ink : muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: selected ? _ink : foreground,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
