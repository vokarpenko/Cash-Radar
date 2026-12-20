import 'package:flutter/material.dart';

/// A compact code button and a menu with descriptive option labels.
class CompactOptionSelector extends StatelessWidget {
  const CompactOptionSelector({
    required this.value,
    required this.options,
    required this.label,
    required this.onChanged,
    super.key,
  });

  final String? value;
  final Map<String, String> options;
  final String label;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = options.containsKey(value) ? value : null;
    final codeStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
    );
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surface),
        minimumSize: const WidgetStatePropertyAll(Size(240, 0)),
        maximumSize: const WidgetStatePropertyAll(Size(280, double.infinity)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
      ),
      menuChildren: [
        for (final entry in options.entries)
          MenuItemButton(
            autofocus: entry.key == (selected ?? options.keys.first),
            onPressed: onChanged == null ? null : () => onChanged!(entry.key),
            style: MenuItemButton.styleFrom(minimumSize: const Size(0, 56)),
            leadingIcon: SizedBox(
              width: MediaQuery.textScalerOf(context).scale(42),
              child: Text(entry.key.toUpperCase(), style: codeStyle),
            ),
            trailingIcon: entry.key == selected
                ? Icon(Icons.check_circle, size: 20, color: scheme.primary)
                : null,
            child: Text(entry.value, style: theme.textTheme.bodyMedium),
          ),
      ],
      builder: (context, controller, child) {
        void toggleMenu() {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        }

        return PopScope(
          canPop: !controller.isOpen,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && controller.isOpen) controller.close();
          },
          child: OutlinedButton(
            onPressed: onChanged == null ? null : toggleMenu,
            style: OutlinedButton.styleFrom(
              backgroundColor: scheme.surface,
              foregroundColor: scheme.onSurface,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle: codeStyle,
              splashFactory: NoSplash.splashFactory,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  selected?.toUpperCase() ?? label,
                  semanticsLabel:
                      '$label: ${selected == null ? 'не выбрана' : options[selected]}',
                ),
                const SizedBox(width: 10),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
              ],
            ),
          ),
        );
      },
    );
  }
}
