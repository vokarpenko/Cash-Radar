import 'package:flutter/material.dart';

import '../features/accounts/money.dart';

class CurrencySelector extends StatelessWidget {
  const CurrencySelector({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String? value;
  final ValueChanged<String>? onChanged;

  static const _names = {
    'AMD': 'Армянский драм',
    'RUB': 'Российский рубль',
    'USD': 'Доллар США',
    'EUR': 'Евро',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = supportedCurrencies.contains(value) ? value : null;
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
        for (final code in supportedCurrencies)
          MenuItemButton(
            autofocus: code == (selected ?? supportedCurrencies.first),
            onPressed: onChanged == null ? null : () => onChanged!(code),
            style: MenuItemButton.styleFrom(minimumSize: const Size(0, 56)),
            leadingIcon: SizedBox(
              width: MediaQuery.textScalerOf(context).scale(42),
              child: Text(code, style: codeStyle),
            ),
            trailingIcon: code == selected
                ? Icon(Icons.check_circle, size: 20, color: scheme.primary)
                : null,
            child: Text(
              _names[code] ?? code,
              style: theme.textTheme.bodyMedium,
            ),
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
                  selected ?? 'Валюта',
                  semanticsLabel: 'Валюта: ${selected ?? 'не выбрана'}',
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
