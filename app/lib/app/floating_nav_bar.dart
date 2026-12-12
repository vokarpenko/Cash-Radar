import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'app_navigation.dart';

const _yellow = Color(0xffffd600);
const _graphite = Color(0xff1c1c1e);
const _inactive = Color(0xff8e8e93);

class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final AppTab selected;
  final ValueChanged<AppTab> onSelected;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: SizedBox(
          height: 66,
          child: _GlassSurface(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final tab in AppTab.values)
                  Expanded(
                    child: _NavItem(
                      tab: tab,
                      selected: selected == tab,
                      onTap: () => onSelected(tab),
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

class _GlassSurface extends StatelessWidget {
  const _GlassSurface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const radius = BorderRadius.all(Radius.circular(100));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Material(
            color: (dark ? _graphite : Colors.white).withValues(alpha: .82),
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(
                color: dark ? const Color(0xff2c2c2e) : const Color(0xffe5e5ea),
              ),
            ),
            child: Padding(padding: const EdgeInsets.all(4), child: child),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final AppTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const fontSize = 10.5;
    const lineHeight = 1.1;
    final foreground = selected ? _graphite : _inactive;
    // Keep the icon stationary even when a bold label needs to scale down.
    final labelHeight =
        (MediaQuery.textScalerOf(context).scale(fontSize) * lineHeight)
            .ceilToDouble()
            .clamp(12.0, 20.0);

    return Semantics(
      label: tab.label,
      button: true,
      selected: selected,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: tab.label,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          enableFeedback: false,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: _yellow.withValues(alpha: selected ? 1 : 0),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(tab.icon, size: 22, color: foreground),
                const SizedBox(height: 3),
                SizedBox(
                  width: double.infinity,
                  height: labelHeight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tab.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                      style: TextStyle(
                        color: foreground,
                        fontSize: fontSize,
                        height: lineHeight,
                        letterSpacing: -0.2,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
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
