import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../analytics/analytics_format.dart';
import '../analytics/period_report.dart';
import 'calendar_day_sheet.dart';
import 'radar_data.dart';

/// Pairs of months share the same query as the spending chart.
DateTime calendarReportEnd(DateTime today, DateTime month) {
  final offset = (today.year - month.year) * 12 + today.month - month.month;
  if (offset < 2) return today;
  return DateTime.utc(today.year, today.month - 2 * (offset ~/ 2) + 1, 0);
}

/// Rank distinct daily totals so equal expenses have one color and an
/// unusually large day cannot flatten the rest of the scale.
List<int> expenseLevels(List<BigInt> amounts) {
  final sorted = amounts.where((a) => a > BigInt.zero).toSet().toList()..sort();
  final levels = <BigInt, int>{
    for (final (i, value) in sorted.indexed)
      value: sorted.length == 1 ? 4 : 1 + (3 * i / (sorted.length - 1)).round(),
  };
  return [for (final amount in amounts) levels[amount] ?? 0];
}

class FinancialCalendar extends ConsumerStatefulWidget {
  const FinancialCalendar({
    super.key,
    required this.owner,
    required this.today,
    required this.currency,
  });
  final String owner;
  final DateTime today;
  final String? currency;

  @override
  ConsumerState<FinancialCalendar> createState() => _FinancialCalendarState();
}

class _FinancialCalendarState extends ConsumerState<FinancialCalendar>
    with AutomaticKeepAliveClientMixin {
  DateTime? selected;
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final today = widget.today;
    final current = DateTime.utc(today.year, today.month);
    final month = selected ?? current;
    final end = calendarReportEnd(today, month);
    final currency = widget.currency;
    final query = currency == null
        ? null
        : radarDataProvider((widget.owner, end, currency));
    final state = query == null
        ? const AsyncLoading<RadarData>()
        : ref.watch(query);
    final theme = Theme.of(context);
    final label = MaterialLocalizations.of(context).formatMonthYear(month);
    void move(int count) {
      final next = DateTime.utc(month.year, month.month + count);
      setState(() => selected = next == current ? null : next);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  'Календарь расходов',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Цвета календаря',
                icon: const Icon(Icons.info_outline_rounded),
                iconSize: 20,
                color: theme.colorScheme.onSurfaceVariant,
                onPressed: () =>
                    _showCalendarSheet(context, const _CalendarLegend()),
              ),
            ],
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${label[0].toUpperCase()}${label.substring(1)}',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    if (month != current)
                      IconButton(
                        tooltip: 'К текущему месяцу',
                        onPressed: () => setState(() => selected = null),
                        icon: const Icon(Icons.today_outlined),
                      ),
                    IconButton(
                      tooltip: 'Предыдущий месяц',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: month.isAfter(DateTime.utc(1900))
                          ? () => move(-1)
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Следующий месяц',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: month.isBefore(current) ? () => move(1) : null,
                    ),
                  ],
                ),
                if (state.hasError && !state.hasValue)
                  TextButton.icon(
                    onPressed: () => ref.invalidate(query!),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Загрузить календарь ещё раз'),
                  )
                else
                  _MonthGrid(month: month, today: today, report: state.value),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.today,
    required this.report,
  });
  final DateTime month, today;
  final RadarData? report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _calendarColors(theme);
    final data = report;
    final source = month == data?.current.start
        ? data?.current
        : data?.previous;
    final totals = [
      for (final row in source?.daily ?? const <Map<String, BigInt>>[])
        row.values.fold(BigInt.zero, (s, v) => s + v),
    ];
    final levels = expenseLevels(totals);
    final offset = month.weekday - 1;
    final days = DateTime.utc(month.year, month.month + 1, 0).day;
    final weeks = (offset + days + 6) ~/ 7;
    final locale = MaterialLocalizations.of(context);

    Widget cell(int day) {
      if (day < 1 || day > days) return const SizedBox.shrink();
      final date = DateTime.utc(month.year, month.month, day);
      final future = date.isAfter(today);
      final isToday = date == today;
      final available = !future && data != null && day <= totals.length;
      final fill = available
          ? colors[levels[day - 1]]
          : future
          ? Colors.transparent
          : colors.first;
      final foreground = future
          ? scheme.onSurface.withValues(alpha: .38)
          : fill.computeLuminance() > .18
          ? AppColors.ink
          : Colors.white;
      final radius = BorderRadius.circular(9);
      void openDay() {
        if (data == null) return;
        _showCalendarSheet(
          context,
          CalendarDaySheet(
            date: date,
            currency: data.currency,
            rates: data.rates,
          ),
        );
      }

      return Semantics(
        key: ValueKey('calendar-${dateKey(date)}'),
        label: locale.formatFullDate(date),
        value: available
            ? 'Расходы ${analyticsAmount(totals[day - 1])} ${data.currency}'
            : future
            ? 'Будущий день'
            : 'Загрузка',
        button: available,
        enabled: available,
        selected: isToday,
        onTap: available ? openDay : null,
        excludeSemantics: true,
        child: InkWell(
          onTap: available ? openDay : null,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.all(2.5),
            child: Ink(
              decoration: BoxDecoration(
                color: fill,
                borderRadius: radius,
                border: isToday
                    ? Border.all(color: foreground, width: 2)
                    : null,
              ),
              child: Center(
                child: _dayLabel(day, available || future, foreground, isToday),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            for (final name in const ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'])
              Expanded(
                child: Center(
                  child: Text(
                    name,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, box) {
            final height = (box.maxWidth / 7).clamp(40.0, 54.0);
            return Column(
              children: [
                for (int week = 0; week < weeks; week++)
                  SizedBox(
                    height: height,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (int i = 0; i < 7; i++)
                          Expanded(child: cell(week * 7 + i - offset + 1)),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _dayLabel(int day, bool visible, Color foreground, bool today) =>
      visible
      ? FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$day',
            style: TextStyle(
              fontSize: 13,
              fontWeight: today ? FontWeight.w800 : FontWeight.w600,
              color: foreground,
            ),
          ),
        )
      : const SizedBox.shrink();
}

void _showCalendarSheet(BuildContext context, Widget content) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: double.infinity),
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (_) => content,
  );
}

List<Color> _calendarColors(ThemeData theme) {
  final dark = theme.brightness == Brightness.dark;
  return dark
      ? [
          theme.colorScheme.surfaceContainerHighest,
          const Color(0xff514921),
          const Color(0xff766416),
          const Color(0xffc7a512),
          AppColors.yellow,
        ]
      : [
          theme.colorScheme.surfaceContainerHighest,
          const Color(0xfffff1bd),
          const Color(0xffffe478),
          AppColors.yellow,
          const Color(0xffb58b00),
        ];
}

class _CalendarLegend extends StatelessWidget {
  const _CalendarLegend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Цвета календаря',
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
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text('Меньше', style: theme.textTheme.bodySmall),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final color in _calendarColors(theme))
                      Container(
                        width: 18,
                        height: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
                Text('Больше', style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Серым отмечены дни без расходов. Четыре оттенка жёлтого показывают уровень трат по сравнению с другими днями выбранного месяца.',
            ),
            const SizedBox(height: 8),
            Text(
              'Сегодняшний день обведён рамкой. Будущие даты остаются без заливки.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
