import 'dart:math';

import 'dates.dart';
import 'reports.dart';

/// What the dial on Home can be about, in the order they are swiped through.
enum DialView { budget, income, usual, lasts, spending }

/// The income the month is measured against. Last month's until this month's
/// comes: a small gift before the salary does not count as the salary.
({int amount, bool last}) dialIncome(int current, int last) =>
    current * 2 >= last ? (amount: current, last: false) : (amount: last, last: true);

/// Spending in a usual month, and by this day of it, over the last three budget
/// months. Null until Mint has seen most of one whole month.
({int month, int byToday})? usualSpending({
  /// In the base currency.
  required Iterable<(DateTime, int)> spent,
  required DateTime? first,
  required Period period,
  required DateTime today,
}) {
  if (first == null) return null;
  final months = [
    for (var i = 1; i <= 3; i++)
      if (daysBetween(period.shift(-i).start, first) <= 7) period.shift(-i),
  ];
  if (months.isEmpty) return null;
  final day = daysBetween(period.start, today);
  var month = 0, byToday = 0;
  for (final (date, amount) in spent) {
    final p = months.where((m) => m.contains(date)).firstOrNull;
    if (p == null) continue;
    month += amount;
    if (daysBetween(p.start, date) <= day) byToday += amount;
  }
  return month < months.length ? null : (month: month ~/ months.length, byToday: byToday ~/ months.length);
}

/// How many days of [line] pass before the money runs out. [more] when it does not.
({int days, bool more}) moneyLasts(List<(DateTime, int)> line) {
  final out = line.indexWhere((d) => d.$2 < 0);
  return out < 0 ? (days: line.length, more: true) : (days: out, more: false);
}

/// The next income that is not late, which the money has to last until.
Upcoming? nextIncome(Iterable<Upcoming> upcoming, DateTime today) =>
    upcoming.where((u) => u.incoming && u.amount > 0 && u.date.isAfter(today)).firstOrNull;

/// [part] of [whole], from 0 to 1.
double shareOf(int part, int whole) => whole <= 0 ? (part > 0 ? 1 : 0) : max(0, min(1, part / whole));
