import 'package:flutter/material.dart';

/// Bank names come from the shared bank directory, not user-defined account names.
class BankIcon extends StatelessWidget {
  const BankIcon({
    super.key,
    this.bankName,
    this.isBank = true,
    this.size = 40,
  });

  final String? bankName;
  final bool isBank;
  final double size;

  static const _assets = <String, String>{
    'ACBA Bank': 'assets/banks/acba.png',
    'Ameria Bank': 'assets/banks/ameria.png',
    'Альфа-Банк': 'assets/banks/alfa.png',
    'Сбербанк': 'assets/banks/sber.png',
    'Райффайзенбанк': 'assets/banks/raiffeisen.png',
  };

  @override
  Widget build(BuildContext context) {
    final asset = isBank ? _assets[bankName] : null;
    Widget fallback() => SizedBox.square(
      dimension: size,
      child: Icon(
        isBank
            ? Icons.account_balance_outlined
            : Icons.account_balance_wallet_outlined,
        size: size <= 20 ? size : size * .6,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    if (asset == null) return fallback();
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .23),
      child: Image.asset(
        asset,
        width: size,
        height: size,
        fit: BoxFit.cover,
        color: bankName == 'Сбербанк' ? const Color(0xffe8f5e9) : null,
        colorBlendMode: bankName == 'Сбербанк' ? BlendMode.multiply : null,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }
}

class BankLabel extends StatelessWidget {
  const BankLabel({
    super.key,
    required this.label,
    this.bankName,
    this.isBank = true,
  });
  final String label;
  final String? bankName;
  final bool isBank;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      BankIcon(bankName: bankName, isBank: isBank, size: 24),
      const SizedBox(width: 10),
      Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
    ],
  );
}
