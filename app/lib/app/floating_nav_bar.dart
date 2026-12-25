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
            child: Stack(
              fit: StackFit.expand,
              children: [
                _SelectionPill(selected: selected),
                Row(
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectionPill extends StatelessWidget {
  const _SelectionPill({required this.selected});

  final AppTab selected;

  @override
  Widget build(BuildContext context) {
    final count = AppTab.values.length;
    return AnimatedAlign(
      alignment: AlignmentDirectional(2 * selected.index / (count - 1) - 1, 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      // A small overshoot softens the stop without stretching the pill.
      curve: const Cubic(.22, .80, .35, 1.05),
      child: FractionallySizedBox(
        widthFactor: 1 / count,
        heightFactor: 1,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: _yellow.withValues(alpha: .28),
            shape: StadiumBorder(
              side: BorderSide(color: _yellow.withValues(alpha: .45)),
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
          filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
          child: Material(
            color: (dark ? _graphite : Colors.white).withValues(alpha: .55),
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = selected ? (dark ? _yellow : _graphite) : _inactive;
    // Keep the icon stationary even when a bold label needs to scale down.
    final labelHeight =
        (MediaQuery.textScalerOf(context).scale(fontSize) * lineHeight)
            .ceilToDouble()
            .clamp(12.0, 20.0);

    return Semantics(
      label: tab.mobileLabel,
      button: true,
      selected: selected,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: tab.mobileLabel,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          enableFeedback: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(tab.mobileIcon, size: 22, color: foreground),
                const SizedBox(height: 3),
                SizedBox(
                  width: double.infinity,
                  height: labelHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        tab.mobileLabel,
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
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
