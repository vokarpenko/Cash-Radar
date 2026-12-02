import 'package:flutter/material.dart';

class CategoryBadge extends StatelessWidget {
  const CategoryBadge(this.name, {super.key});

  static const _palette = [
    Color(0xff2d9466),
    Color(0xffb4721b),
    Color(0xff517ac6),
    Color(0xffac5739),
    Color(0xff198d96),
    Color(0xff8457c5),
    Color(0xffb75088),
    Color(0xff6e8a32),
    Color(0xffbc554e),
    Color(0xff735ea4),
    Color(0xff4978a0),
  ];

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    // Keep the same color for a category across runs and platforms.
    var hash = 5381;
    for (final unit in name.trim().toLowerCase().codeUnits) {
      hash = (33 * hash + unit) & 0xffffff;
    }
    final accent = _palette[hash % _palette.length];
    final background = Color.alphaBlend(
      accent.withValues(alpha: dark ? .37 : .25),
      theme.colorScheme.surface,
    );
    final foreground = Color.alphaBlend(
      accent.withValues(alpha: dark ? .24 : .42),
      dark ? Colors.white : Colors.black,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: foreground,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
