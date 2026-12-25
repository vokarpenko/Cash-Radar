part of 'radar_insights.dart';

typedef _AddInsight =
    void Function(
      InsightKind kind,
      double priority,
      String title,
      String body,
      List<RadarOperation> items, [
      Set<String>? topics,
    ]);

String _merchantKey(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
bool _knownMerchant(RadarOperation op) {
  final key = _merchantKey(op.merchant);
  return !op.isFee &&
      key.length >= 3 &&
      key.length <= 64 &&
      !{
        'снятие наличных',
        'перевод',
        'покупка',
        'оплата',
        'purchase',
        'payment',
        'неизвестно',
        'прочие расходы',
      }.contains(key) &&
      !RegExp(r'\d{4}|https?://|@|^atm\b').hasMatch(key);
}

BigInt _divide(BigInt total, int count) =>
    (total + BigInt.from(count ~/ 2)) ~/ BigInt.from(count);

bool monthCovered(Iterable<DateTime> dates) {
  final days = dates.map((d) => d.day).toSet();
  return days.length >= 8 &&
      days.any((d) => d <= 7) &&
      days.any((d) => d >= 24);
}

void _spendingPatterns({
  required DateTime today,
  required DateTime start,
  required List<RadarOperation> ledger,
  required List<RadarOperation> history,
  required List<RadarOperation> current,
  required Map<String, List<RadarOperation>> merchants,
  required Map<DateTime, BigInt> earlierMonths,
  required String Function(BigInt) money,
  required _AddInsight add,
}) {
  final fees = ledger
      .where(
        (e) => !e.isIncome && e.isFee && today.difference(e.date).inDays < 365,
      )
      .toList();
  if (fees.isNotEmpty) {
    add(
      InsightKind.fees,
      63,
      'Банковские комиссии',
      'За последние 365 дней на комиссии ушло ${money(_sum(fees))}.',
      fees,
      {},
    );
  }

  final previousStart = DateTime.utc(start.year, start.month - 1);
  final previous = history
      .where((e) => !e.date.isBefore(previousStart) && e.date.isBefore(start))
      .toList();
  final lastTotal = _sum(previous);
  final spent = _sum(current);
  final covered = monthCovered(previous.map((e) => e.date));
  final lastFive = [
    for (int i = 2; i <= 6; i++)
      earlierMonths[DateTime.utc(start.year, start.month - i)],
  ];
  if (covered && lastFive.every((sum) => sum != null && sum > lastTotal)) {
    const months = [
      'январь',
      'февраль',
      'март',
      'апрель',
      'май',
      'июнь',
      'июль',
      'август',
      'сентябрь',
      'октябрь',
      'ноябрь',
      'декабрь',
    ];
    add(
      InsightKind.record,
      83,
      'Самый экономный месяц',
      'За ${months[previousStart.month - 1]} потрачено ${money(lastTotal)}. Это минимум за 6 полных месяцев.',
      previous,
      {},
    );
  }
  final active = current.map((e) => e.date).toSet();
  if (covered &&
      today.day >= 10 &&
      active.length >= 6 &&
      today.difference(current.first.date).inDays <= 2) {
    final days = DateTime.utc(start.year, start.month + 1, 0).day;
    final projected = _divide(spent * BigInt.from(days), today.day);
    final increase = (projected - lastTotal) / lastTotal;
    if (increase >= .20) {
      add(
        InsightKind.pace,
        74,
        'Темп расходов',
        'При таком темпе за месяц выйдет ${money(projected)}. Это на ${_percent(increase)} больше прошлого месяца.',
        current,
        {},
      );
    }
  }

  final income = ledger
      .where((e) => e.isIncome && !e.date.isBefore(start))
      .toList();
  final earned = _sum(income);
  final net = earned - spent;
  if (today.day >= 7 &&
      active.length >= 3 &&
      net > BigInt.zero &&
      net / earned >= .05) {
    add(
      InsightKind.savings,
      68,
      'Доля сбережений',
      'С начала месяца после расходов осталось ${_percent(net / earned)} доходов — ${money(net)}.',
      ledger.where((e) => !e.date.isBefore(start)).toList(),
      {},
    );
  }

  final coffee = current
      .where(
        (e) =>
            !e.isFee &&
            (const {
                  'кофе',
                  'кофейня',
                  'кофейни',
                }.contains(e.category.toLowerCase()) ||
                RegExp(
                  r'(^|[^a-zа-яё])(coffee|coffeeshop|starbucks|кофе|кофейня|кофейни)([^a-zа-яё]|$)',
                  caseSensitive: false,
                ).hasMatch(e.merchant)),
      )
      .toList();
  if (coffee.map((e) => e.date).toSet().length >= 3) {
    add(
      InsightKind.coffee,
      77,
      'Эффект латте',
      'С начала месяца на кофе и покупки в кофейнях ушло ${money(_sum(coffee))}.',
      coffee,
    );
  }
  final taxi = current
      .where((e) => e.category.toLowerCase() == 'такси' && !e.isFee)
      .toList();
  if (today.day >= 7 && taxi.map((e) => e.date).toSet().length >= 4) {
    add(
      InsightKind.taxi,
      76,
      'Сколько стоит такси',
      'В среднем ${money(_divide(_sum(taxi), today.day))} в день. С начала месяца — ${money(_sum(taxi))}.',
      taxi,
    );
  }

  final night = current.where((e) {
    final time = e.bankTime;
    return time != null &&
        time.hour < 6 &&
        time.year == e.date.year &&
        time.month == e.date.month &&
        time.day == e.date.day;
  }).toList();
  if (night.length >= 2) {
    add(
      InsightKind.night,
      73,
      'Ночные покупки',
      'С начала месяца с 00:00 до 06:00 по местному времени — ${money(_sum(night))}. Только покупки со временем банка.',
      night,
      {},
    );
  }

  final sellers = merchants.values.expand((rows) => rows);
  final enoughHistory =
      sellers.map((e) => e.date).toSet().length >= 12 &&
      sellers.any((e) => today.difference(e.date).inDays >= 60);
  final totalHistory = _sum(history);
  final recentBySeller = <List<RadarOperation>>[];
  for (final rows in merchants.values) {
    final purchases = rows.where((e) => !e.date.isBefore(start)).toList();
    if (purchases.isNotEmpty) recentBySeller.add(purchases);
    if (enoughHistory && today.difference(rows.last.date).inDays < 7) {
      add(
        InsightKind.newMerchant,
        60 + rows.last.amount / totalHistory,
        'Новое место',
        '${rows.first.merchant} впервые за 90 дней. Первая покупка ${_shortDate(rows.last.date)} на ${money(rows.last.amount)}.',
        rows,
      );
    }
  }
  if (current.length >= 10 && recentBySeller.length >= 3) {
    final top = recentBySeller.reduce((a, b) => _sum(a) >= _sum(b) ? a : b);
    final share = _sum(top) / spent;
    if (share >= .15 && top.map((e) => e.date).toSet().length >= 3) {
      add(
        InsightKind.favorite,
        72 + share * 8,
        top.first.merchant,
        'На этого продавца приходится ${_percent(share)} расходов за месяц — ${money(_sum(top))}.',
        top,
      );
    }
  }

  // Equal numbers of each weekday, including days with zero spending.
  final prior = history.where((e) => e.date.isBefore(today)).toList();
  final fullWeeks = prior
      .where((e) => today.difference(e.date).inDays <= 56)
      .toList();
  final weekCount = fullWeeks
      .map((e) => (today.difference(e.date).inDays - 1) ~/ 7)
      .toSet()
      .length;
  if (weekCount == 8 && fullWeeks.map((e) => e.date).toSet().length >= 24) {
    final groups = List.generate(7, (_) => <RadarOperation>[]);
    for (final e in fullWeeks) {
      groups[e.date.weekday - 1].add(e);
    }
    final totals = groups.map(_sum).toList();
    final max = totals.reduce((a, b) => a > b ? a : b);
    final index = totals.indexOf(max);
    final days = groups[index];
    final rest = _sum(fullWeeks) - max;
    final largest = days.map((e) => e.amount).reduce((a, b) => a > b ? a : b);
    if (totals.where((v) => v == max).length == 1 &&
        days.map((e) => e.date).toSet().length >= 5 &&
        max * BigInt.from(4) >= rest &&
        largest * BigInt.two <= max) {
      const labels = [
        'понедельникам',
        'вторникам',
        'средам',
        'четвергам',
        'пятницам',
        'субботам',
        'воскресеньям',
      ];
      add(
        InsightKind.weekday,
        70,
        'Самый дорогой день',
        'За 8 недель по ${labels[index]} в среднем уходило ${money(_divide(max, 8))} — на ${_percent(max * BigInt.from(6) / rest - 1)} больше, чем в остальные дни.',
        days,
        {},
      );
    }
  }

  final baseline = prior
      .where((e) => today.difference(e.date).inDays <= 28)
      .toList();
  final now = current.where((e) => e.date == today).toList();
  if (baseline.map((e) => e.date).toSet().length >= 14 &&
      now.length >= 6 &&
      now.length * 28 >= baseline.length * 2) {
    final avg = (baseline.length / 28)
        .toStringAsFixed(1)
        .replaceFirst('.', ',');
    add(
      InsightKind.busyDay,
      86,
      'Много операций сегодня',
      'Уже ${now.length} ${_plural(now.length, "расход", "расхода", "расходов")}. За предыдущие 28 дней в среднем было $avg в день.',
      now,
      {},
    );
  }
}
