import '../analytics/analytics_format.dart';
import 'radar_data.dart';

part 'radar_patterns.dart';

enum InsightKind {
  budget,
  recurring,
  large,
  category,
  frequent,
  average,
  small,
  weekly,
  pause,
  delivery,
  coffee,
  favorite,
  weekday,
  night,
  taxi,
  savings,
  record,
  newMerchant,
  pace,
  fees,
  subscriptions,
  busyDay,
}

class RadarOperation {
  const RadarOperation({
    required this.date,
    required this.categoryId,
    required this.category,
    required this.merchant,
    required this.amount,
    required this.original,
    required this.currency,
    this.isIncome = false,
    this.isFee = false,
    this.bankTime,
  });

  final DateTime date;
  final bool isIncome, isFee;
  final DateTime? bankTime;
  final String categoryId, category, merchant, currency;
  final BigInt amount, original;
}

class RadarInsight {
  const RadarInsight(
    this.kind,
    this.title,
    this.body,
    this.operations, {
    this.topics = const {},
  });
  final Set<String> topics;
  final InsightKind kind;
  final String title, body;
  final List<RadarOperation> operations;
}

typedef _Candidate = ({RadarInsight card, double priority});

BigInt _sum(Iterable<RadarOperation> items) =>
    items.fold(BigInt.zero, (sum, item) => sum + item.amount);

Map<String, List<RadarOperation>> _groups(
  Iterable<RadarOperation> items,
  String Function(RadarOperation) key,
) {
  final result = <String, List<RadarOperation>>{};
  for (final item in items) {
    (result[key(item)] ??= []).add(item);
  }
  return result;
}

String _plural(int n, String one, String few, String many) {
  if (n % 100 >= 11 && n % 100 <= 14) return many;
  return switch (n % 10) {
    1 => one,
    2 || 3 || 4 => few,
    _ => many,
  };
}

String _shortDate(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}';
String _percent(double change) => '${(change * 100).round()}%';

/// All comparisons use calendar days in UTC, as in the spending chart.
List<RadarInsight> buildRadarInsights({
  required RadarData chart,
  required List<RadarOperation> operations,
  required Map<String, BigInt> limits,
  bool approximate = false,
  Map<DateTime, BigInt> earlierMonths = const {},
}) {
  final start = chart.current.start;
  final today = DateTime.utc(
    start.year,
    start.month,
    chart.current.daily.length,
  );
  final since = today.subtract(const Duration(days: 89));
  final ledger =
      operations
          .where((e) => !e.date.isAfter(today) && e.amount > BigInt.zero)
          .toList()
        ..sort((a, b) => b.date.compareTo(a.date));
  final history = ledger
      .where((e) => !e.isIncome && !e.date.isBefore(since))
      .toList();
  final current = history.where((e) => !e.date.isBefore(start)).toList();
  final currency = chart.currency;
  String money(BigInt amount) =>
      '${approximate ? '≈ ' : ''}${analyticsAmount(amount)} $currency';
  final candidates = <_Candidate>[];
  void add(
    InsightKind kind,
    double priority,
    String title,
    String body,
    List<RadarOperation> items, [
    Set<String>? topics,
  ]) {
    candidates.add((
      card: RadarInsight(
        kind,
        title,
        body,
        items,
        topics: topics ?? {for (final e in items) e.categoryId},
      ),
      priority: priority,
    ));
  }

  final byCategory = _groups(current, (e) => e.categoryId);
  final totals = <String, BigInt>{};
  for (final day in chart.current.daily) {
    for (final entry in day.entries) {
      totals[entry.key] = (totals[entry.key] ?? BigInt.zero) + entry.value;
    }
  }
  for (final entry in limits.entries) {
    final limit = entry.value;
    final spent = totals[entry.key] ?? BigInt.zero;
    final items = byCategory[entry.key];
    if (limit <= BigInt.zero || spent / limit < .8 || items == null) continue;
    final excess = spent - limit;
    final progress = spent / limit;
    final status = excess > BigInt.zero
        ? 'Сверх лимита ${money(excess)}'
        : excess == BigInt.zero
        ? 'Лимит исчерпан'
        : 'Осталось ${money(-excess)}';
    add(
      InsightKind.budget,
      100 + progress.clamp(0, 2).toDouble(),
      items.first.category,
      '$status. Потрачено ${_percent(progress)} бюджета на месяц.',
      items,
    );
  }

  final compared = history.where(
    (e) =>
        !e.date.isBefore(chart.previous.start) &&
        e.date.day <= chart.commonDays,
  );
  final matching = _groups(compared, (e) => e.categoryId);
  final through = chart.commonDays;
  final period = 'с 1 по $through';
  final currentTotal = chart.current.cumulative[through - 1];
  final previousTotal = chart.previous.cumulative[through - 1];
  if (through >= 5 &&
      previousTotal > BigInt.zero &&
      currentTotal > BigInt.zero) {
    for (final entry in matching.entries) {
      final items = entry.value;
      final now = items.where((e) => !e.date.isBefore(start)).toList();
      final prior = items.length - now.length;
      if (now.length < 3 || prior < 3) continue;
      final amount = _sum(now);
      final before = _sum(items) - amount;
      final shift = (amount - before) / before;
      final impact = (amount - before).abs() / (currentTotal + previousTotal);
      if (shift.abs() >= .25 && impact >= .015) {
        add(
          InsightKind.category,
          66 + impact * 35,
          items.first.category,
          'С 1 по $through число на ${_percent(shift.abs())} ${shift > 0 ? 'больше' : 'меньше'}, чем месяц назад. Разница ${money((amount - before).abs())}.',
          items,
        );
      }
      final avg =
          (amount + BigInt.from(now.length ~/ 2)) ~/ BigInt.from(now.length);
      final old = (before + BigInt.from(prior ~/ 2)) ~/ BigInt.from(prior);
      final change = (avg - old) / old;
      if (now.length >= 5 &&
          prior >= 5 &&
          change.abs() >= .2 &&
          amount / currentTotal >= .02) {
        add(
          InsightKind.average,
          65 + change.abs().clamp(0, 1) * 10,
          items.first.category,
          'Средний чек $period число ${change > 0 ? 'вырос' : 'снизился'} на ${_percent(change.abs())}. Сейчас ${money(avg)}.',
          items,
        );
      }
    }
  }

  final merchants = _groups(
    history.where(_knownMerchant),
    (e) => _merchantKey(e.merchant),
  );
  final recurring = <List<RadarOperation>>[];
  for (final items in merchants.values) {
    final now = items.where((e) => !e.date.isBefore(start)).toList();
    if (now.isEmpty) continue;
    final name = now.first.merchant;
    if (now.length >= 5 && now.map((e) => e.date).toSet().length >= 3) {
      add(
        InsightKind.frequent,
        62 + now.length.clamp(0, 16).toDouble(),
        name,
        'За месяц уже ${now.length} ${_plural(now.length, "платёж", "платежа", "платежей")} на ${money(_sum(now))}.',
        now,
      );
    }
    if (now.length != 1 || items.length < 3) continue;
    final recent = items.take(3).toList();
    final latest = recent.first;
    final regular = recent.indexed.every((pair) {
      final (i, e) = pair;
      final expected = DateTime.utc(start.year, start.month - i);
      return e.date.year == expected.year &&
          e.date.month == expected.month &&
          (latest.date.day - e.date.day).abs() <= 3 &&
          latest.currency == e.currency &&
          latest.original == e.original;
    });
    if (regular) recurring.add(recent);
  }
  if (recurring.length == 1) {
    final recent = recurring.single;
    final latest = recent.first;
    final name = latest.merchant;
    add(
      InsightKind.recurring,
      88,
      name,
      'Похоже на подписку. Три месяца подряд списывается ${analyticsAmount(latest.original)} ${latest.currency}.',
      recent,
    );
  } else if (recurring.length > 1) {
    final charges = [for (final group in recurring) group.first]
      ..sort((a, b) => b.date.compareTo(a.date));
    add(
      InsightKind.subscriptions,
      89,
      'Регулярные списания',
      'За месяц — ${money(_sum(charges))}. У ${charges.length} продавцов суммы повторяются третий месяц подряд.',
      charges,
    );
  }

  if (history.length >= 10) {
    final sorted = history.toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));
    final top = sorted.first;
    if (today.difference(top.date).inDays < 7 &&
        top.amount > sorted[1].amount &&
        top.amount >= sorted[sorted.length ~/ 2].amount * BigInt.from(4)) {
      add(
        InsightKind.large,
        84,
        'Крупный расход',
        '${_shortDate(top.date)} · ${top.category}. Самый большой расход за 90 дней — ${money(top.amount)}.',
        [top],
      );
    }
  }

  final threshold = const {
    'AMD': 2000,
    'RUB': 500,
    'USD': 5,
    'EUR': 5,
  }[currency];
  if (threshold != null && current.isNotEmpty) {
    final cap = BigInt.from(threshold * 100);
    final small = current.where((e) => e.amount < cap).toList();
    if (small.length >= 10 && _sum(small) / _sum(current) >= .03) {
      add(
        InsightKind.small,
        58,
        'Мелкие расходы',
        'С начала месяца ${small.length} ${_plural(small.length, 'операция', 'операции', 'операций')} до $threshold $currency. Вместе это ${money(_sum(small))}.',
        small,
        {},
      );
    }
  }

  final grocery = current.where((e) => e.category == 'Продукты').toList();
  final delivery = current.where((e) => e.category == 'Доставка еды').toList();
  if (grocery.length >= 2 &&
      delivery.length >= 3 &&
      _sum(delivery) > _sum(grocery)) {
    add(
      InsightKind.delivery,
      81,
      'Доставка обогнала продукты',
      'В этом месяце на доставку еды ушло на ${money(_sum(delivery) - _sum(grocery))} больше, чем на продукты.',
      [...delivery, ...grocery]..sort((a, b) => b.date.compareTo(a.date)),
    );
  }

  // Twelve complete seven-day windows, excluding today.
  final weeks = List.generate(12, (_) => <RadarOperation>[]);
  for (final e in history) {
    final age = today.difference(e.date).inDays;
    if (age >= 1 && age <= 84) weeks[(age - 1) ~/ 7].add(e);
  }
  if (weeks.every((w) => w.map((e) => e.date).toSet().length >= 2)) {
    final recent = _sum(weeks.first);
    final others = weeks.skip(1).map(_sum).toList();
    if (others.every((total) => recent < total)) {
      add(
        InsightKind.weekly,
        79,
        'Самая экономная неделя',
        'За последние 7 полных дней потрачено ${money(recent)}. Это минимум за 12 недель.',
        weeks.first,
        {},
      );
    }
  }

  // Only report a gap bounded by recorded expenses, never a stale import tail.
  final dates = history.map((e) => e.date).toSet().toList();
  for (var i = 1; i < dates.length; i++) {
    final end = dates[i - 1];
    if (today.difference(end).inDays >= 7) break;
    final gap = end.difference(dates[i]).inDays - 1;
    if (gap >= 3 && gap <= 10 && history.length >= 10) {
      final first = _shortDate(dates[i].add(const Duration(days: 1)));
      final last = _shortDate(end.subtract(const Duration(days: 1)));
      add(
        InsightKind.pause,
        55,
        'Пауза в расходах',
        'С $first по $last — $gap ${_plural(gap, 'день', 'дня', 'дней')} без подтверждённых расходов.',
        const [],
        {},
      );
      break;
    }
  }

  _spendingPatterns(
    today: today,
    start: start,
    ledger: ledger,
    history: history,
    current: current,
    merchants: merchants,
    earlierMonths: earlierMonths,
    money: money,
    add: add,
  );
  candidates.sort((a, b) {
    final byScore = b.priority.compareTo(a.priority);
    return byScore != 0 ? byScore : a.card.title.compareTo(b.card.title);
  });
  return [for (final candidate in candidates) candidate.card];
}

/// Keep the carousel varied without discarding lower-ranked observations.
List<RadarInsight> featuredRadarInsights(List<RadarInsight> ranked) {
  final selected = <RadarInsight>[];
  final topics = <String>{};
  for (final card in ranked) {
    if (card.topics.any(topics.contains) ||
        selected.any((s) => s.kind == card.kind)) {
      continue;
    }
    selected.add(card);
    topics.addAll(card.topics);
    if (selected.length == 5) break;
  }
  return selected;
}
