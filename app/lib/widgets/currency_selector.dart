import 'package:flutter/material.dart';

import '../features/accounts/money.dart';
import 'compact_option_selector.dart';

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
  Widget build(BuildContext context) => CompactOptionSelector(
    value: value,
    label: 'Валюта',
    options: {
      for (final code in supportedCurrencies) code: _names[code] ?? code,
    },
    onChanged: onChanged,
  );
}
