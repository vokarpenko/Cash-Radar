import 'package:flutter/material.dart';

import '../../shared/category_badge.dart';
import '../analytics/analytics_format.dart';
import 'radar_data.dart';

String _signed(BigInt value) =>
    '${value > BigInt.zero ? '+' : ''}${analyticsAmount(value)}';

Color _changeColor(ThemeData theme, BigInt delta) {
  final dark = theme.brightness == Brightness.dark;
  if (delta == BigInt.zero) return theme.colorScheme.onSurface;
  if (delta.isNegative) {
    return dark ? const Color(0xff76dba7) : const Color(0xff11734b);
  }
  return dark ? const Color(0xffffa18f) : const Color(0xffac3828);
}

class ExpenseChangesSheet extends StatelessWidget {
  const ExpenseChangesSheet({
    super.key,
    required this.data,
    required this.periods,
  });
  final RadarData data;
  final String periods;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rows = data.changes();
    final total = data.delta;
    final accent = _changeColor(theme, total);
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 10, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Что изменилось',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: [
                Text(
                  periods,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            total == BigInt.zero
                                ? Icons.trending_flat
                                : total.isNegative
                                ? Icons.trending_down_rounded
                                : Icons.trending_up_rounded,
                            color: accent,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              total == BigInt.zero
                                  ? 'Расходы не изменились'
                                  : total.isNegative
                                  ? 'Расходы снизились'
                                  : 'Расходы выросли',
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${data.ratesAsOf == null ? '' : '≈ '}${_signed(total)} ${data.currency}',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                if (rows.isEmpty)
                  const Text('По категориям изменений нет.')
                else ...[
                  Text(
                    'По категориям · ${data.currency}',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  for (final row in rows) _ChangeRow(row),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow(this.row);
  final CategoryChange row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          CategoryBadge.icon(row.name, kind: 'expense', categoryId: row.id),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(row.name, style: theme.textTheme.titleSmall),
                    Text(
                      _signed(row.delta),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: _changeColor(theme, row.delta),
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${analyticsAmount(row.previous)} → ${analyticsAmount(row.current)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
