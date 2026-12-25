import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../shared/loading_skeleton.dart';
import '../analytics/analytics_format.dart';
import 'expense_changes_sheet.dart';
import 'radar_data.dart';

const _months = [
  'января',
  'февраля',
  'марта',
  'апреля',
  'мая',
  'июня',
  'июля',
  'августа',
  'сентября',
  'октября',
  'ноября',
  'декабря',
];
String _period(ExpenseMonth month, int day) =>
    '${day == 1 ? '1' : '1–$day'} ${_months[month.start.month - 1]}';

/// The plot takes the available space after the labels, legend and actions.
/// Let unusually long text grow the card instead of clipping its contents.
class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, box) {
            // Reserve space for wrapped labels using the actual font metrics.
            final heading = TextPainter(
              text: TextSpan(
                text: 'Расходы за 1–30 сентября',
                style: text.titleSmall,
              ),
              textDirection: Directionality.of(context),
              textScaler: scaler,
            )..layout();
            final titleWidth = heading.width;
            heading.dispose();
            final scale = scaler.scale(14) / 14;
            final extraLines = titleWidth > box.maxWidth
                ? 7
                : titleWidth + 100 * scale > box.maxWidth
                ? 3
                : 0;
            final height = 180 + (248 + extraLines * 20) * scale;
            return ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: IntrinsicHeight(child: child),
            );
          },
        ),
      ),
    );
  }
}

class ExpenseChartSkeleton extends StatelessWidget {
  const ExpenseChartSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return _ChartCard(
      child: Semantics(
        label: 'Загрузка расходов',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Expanded(child: SkeletonLine(height: 14)),
                SizedBox(width: 36),
                SkeletonLine(width: 62, height: 26),
              ],
            ),
            const SizedBox(height: 12),
            const FractionallySizedBox(
              widthFactor: .72,
              child: SkeletonLine(height: 28),
            ),
            const SizedBox(height: 14),
            const SkeletonLine(),
            const SizedBox(height: 8),
            const FractionallySizedBox(widthFactor: .45, child: SkeletonLine()),
            const SizedBox(height: 18),
            Expanded(
              child: SizedBox(
                height: 84,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: .06),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            for (var i = 0; i < 2; i++)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(child: SkeletonLine(width: 104)),
                    SizedBox(width: 16),
                    Flexible(child: SkeletonLine(width: 80)),
                  ],
                ),
              ),
            const SizedBox(height: 20),
            const SkeletonLine(height: 44),
            const SizedBox(height: 14),
            const FractionallySizedBox(
              widthFactor: .84,
              child: SkeletonLine(height: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class ExpenseChart extends StatefulWidget {
  const ExpenseChart({super.key, required this.data});
  final RadarData data;
  @override
  State<ExpenseChart> createState() => _ExpenseChartState();
}

class _ExpenseChartState extends State<ExpenseChart> {
  int? selected;
  RadarData get data => widget.data;

  void _breakdown() {
    final days = data.commonDays;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      builder: (_) => ExpenseChangesSheet(
        data: data,
        periods:
            '${_period(data.previous, days)} → ${_period(data.current, days)}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final gold = theme.brightness == Brightness.dark
        ? AppColors.yellow
        : const Color(0xffac7800);
    final muted = scheme.onSurfaceVariant;
    final current = data.current;
    final previous = data.previous;
    final end = current.daily.length;
    final days = data.commonDays;
    final day = selected ?? end;
    final before = previous.cumulative[days - 1];
    final delta = data.delta;
    final diff =
        'На ${analyticsAmount(delta.abs())} ${delta.isNegative ? 'меньше' : 'больше'}';
    final compared = _period(previous, days);
    final change = delta == BigInt.zero
        ? 'Столько же, сколько за $compared'
        : '$diff, чем за $compared';
    final label = days == end ? change : '${_period(current, days)} · $change';
    final pct = before == BigInt.zero
        ? null
        : ((delta / before) * 100).toStringAsFixed(1).replaceFirst('.', ',');
    final empty = current.cumulative.last == BigInt.zero && !data.hasHistory;
    return _ChartCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(
                'Расходы за ${_period(current, end)}',
                style: theme.textTheme.titleSmall,
              ),
              if (pct != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: gold.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      '${delta > BigInt.zero ? '+' : ''}$pct%',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text:
                      '${data.ratesAsOf != null ? '≈ ' : ''}${analyticsAmount(current.cumulative.last)}',
                ),
                TextSpan(
                  text: ' ${data.currency}',
                  style: theme.textTheme.titleMedium?.copyWith(color: muted),
                ),
              ],
            ),
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -.7,
            ),
          ),
          if (empty)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.show_chart_rounded, size: 48, color: muted),
                  const SizedBox(height: 12),
                  const Text(
                    'Пока нет подтверждённых расходов за этот и прошлый месяц.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else ...[
            const SizedBox(height: 6),
            if (data.hasHistory)
              InkWell(
                onTap: _breakdown,
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              )
            else
              Text(
                'В прошлом месяце нет расходов для сравнения.',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 14),
            Expanded(
              child: SizedBox(
                height: 84,
                child: LayoutBuilder(
                  builder: (context, box) {
                    void pick(double x) {
                      final next =
                          1 +
                          ((x - 6) / (box.maxWidth - 12) * (end - 1))
                              .round()
                              .clamp(0, end - 1);
                      if (next != selected) setState(() => selected = next);
                    }

                    String description(int d) =>
                        '${_period(current, d)} · ${analyticsAmount(current.cumulative[d - 1])} ${data.currency}';
                    return Semantics(
                      label: 'Накопленные расходы',
                      value: description(day),
                      increasedValue: day < end ? description(day + 1) : null,
                      decreasedValue: day > 1 ? description(day - 1) : null,
                      onIncrease: day < end
                          ? () => setState(() => selected = day + 1)
                          : null,
                      onDecrease: day > 1
                          ? () => setState(() => selected = day - 1)
                          : null,
                      child: GestureDetector(
                        key: const ValueKey('radar-chart'),
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (e) => pick(e.localPosition.dx),
                        onHorizontalDragStart: (e) => pick(e.localPosition.dx),
                        onHorizontalDragUpdate: (e) => pick(e.localPosition.dx),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          curve: Curves.easeOutCubic,
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 500),
                          builder: (_, progress, _) => CustomPaint(
                            size: box.biggest,
                            painter: _Lines(
                              data,
                              gold,
                              muted,
                              selected,
                              selected == null ? progress : 1,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Row(
              mainAxisAlignment: end == 1
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.spaceBetween,
              children: [
                for (final d in <int>{
                  1,
                  if (end > 5) ...[
                    1 + ((end - 1) / 3).round(),
                    1 + ((end - 1) * 2 / 3).round(),
                  ],
                  end,
                })
                  Text(
                    '$d',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            for (final month in [current, if (data.hasHistory) previous])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Row(
                        children: [
                          for (var i = 0; i < (month == current ? 1 : 3); i++)
                            Expanded(
                              child: Container(
                                height: 2.5,
                                margin: const EdgeInsets.only(right: 2),
                                color: month == current ? gold : muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _period(month, math.min(day, month.daily.length)),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          analyticsAmount(
                            month.cumulative[math.min(day, month.daily.length) -
                                1],
                          ),
                          style: theme.textTheme.labelLarge,
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (selected != null && selected != end)
              TextButton(
                onPressed: () => setState(() => selected = null),
                child: const Text('К сегодняшнему дню'),
              ),
            if (data.hasHistory) ...[
              const SizedBox(height: 12),
              TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: gold.withValues(alpha: .11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _breakdown,
                child: const Row(
                  children: [
                    Icon(Icons.insights, size: 20),
                    SizedBox(width: 10),
                    Expanded(child: Text('Что изменилось по категориям')),
                    Icon(Icons.chevron_right, size: 20),
                  ],
                ),
              ),
            ],
            if (data.ratesAsOf != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Часть сумм пересчитана по текущему курсу.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Lines extends CustomPainter {
  const _Lines(this.data, this.gold, this.muted, this.selected, this.progress);
  final RadarData data;
  final Color gold, muted;
  final int? selected;
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - 12;
    final h = size.height - 18;
    final count = data.current.daily.length;
    final last = data.commonDays;
    final maxValue = [
      data.current.cumulative.last,
      data.previous.cumulative[last - 1],
      BigInt.one,
    ].reduce((a, b) => a > b ? a : b);
    double x(int index) => count == 1 ? w / 2 : w * index / (count - 1);
    Offset point(ExpenseMonth series, int index) =>
        Offset(x(index), h * (1 - series.cumulative[index] / maxValue));
    canvas.save();
    canvas.translate(6, 9);
    final grid = Paint()..color = muted.withValues(alpha: .14);
    for (final y in [0.0, h / 2, h]) {
      canvas.drawLine(Offset(0, y), Offset(w, y), grid);
    }
    canvas.clipRect(Rect.fromLTRB(-6, -9, (w + 12) * progress - 6, h + 9));
    if (selected != null) {
      final dx = x(selected! - 1);
      canvas.drawLine(
        Offset(dx, 0),
        Offset(dx, h),
        Paint()..color = muted.withValues(alpha: .6),
      );
    }
    for (final series in [if (data.hasHistory) data.previous, data.current]) {
      final active = series == data.current;
      final length = active ? count : last;
      final color = active ? gold : muted;
      final line = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? 3 : 1.8
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      final path = Path()
        ..addPolygon([
          for (var i = 0; i < length; i++) point(series, i),
        ], false);
      if (active && length > 1) {
        final area = Path.from(path)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
        canvas.drawPath(
          area,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [gold.withValues(alpha: .20), gold.withValues(alpha: 0)],
            ).createShader(Rect.fromLTWH(0, 0, w, h)),
        );
        canvas.drawPath(path, line);
      } else if (!active) {
        for (final metric in path.computeMetrics()) {
          for (double i = 0; i < metric.length; i += 9) {
            canvas.drawPath(metric.extractPath(i, i + 4), line);
          }
        }
      }
      final idx = (selected ?? length) - 1;
      if (idx < length) {
        final pos = point(series, idx);
        canvas.drawCircle(
          pos,
          7,
          Paint()..color = color.withValues(alpha: .18),
        );
        canvas.drawCircle(pos, 4, Paint()..color = color);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Lines old) =>
      old.data != data ||
      old.gold != gold ||
      old.muted != muted ||
      old.selected != selected ||
      old.progress != progress;
}
