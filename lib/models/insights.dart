import 'package:intl/intl.dart';

import '../data/db/daos/ledger_dao.dart' show titleKey;
import '../data/db/database.dart';
import '../l10n/tr.dart';
import 'dates.dart';
import 'money.dart';
import 'reports.dart';

/// Money and how many transactions made it up, under one heading.
class Slice<K> {
  Slice(this.key, this.label, this.total, this.count);
  final K key;

  /// How the newest transaction writes it. Only useful for titles.
  final String label;
  final int total, count;
}

/// Transactions of [type] summed by [keyOf] in the base currency, largest
/// first. Those without an exchange rate are left out: show them from
/// [Summary.missingRates]. [txns] are newest first.
List<Slice<K>> slices<K>(Iterable<Txn> txns, Rates rates, K Function(Txn) keyOf, {TxType type = TxType.expense}) {
  final out = <K, Slice<K>>{};
  final seen = <(K, int)>{};
  for (final t in txns) {
    if (t.type != type) continue;
    final amount = rates.toBase(t.amount, t.currency);
    if (amount == null) continue;
    final key = keyOf(t), old = out[key];
    out[key] = Slice(key, old?.label ?? t.title.trim(), (old?.total ?? 0) + amount, (old?.count ?? 0) + (seen.add((key, t.id)) ? 1 : 0));
  }
  return out.values.toList()..sort((a, b) => b.total.compareTo(a.total));
}

/// The largest payments, by what they come to in the base currency.
List<Txn> biggest(Iterable<Txn> txns, Rates rates, int count) => ([
      for (final t in wholeTxns(txns))
        if (t.type.isExpense) ?_valued(t, rates),
    ]..sort((a, b) => b.$2.compareTo(a.$2)))
        .take(count)
        .map((x) => x.$1)
        .toList();

(Txn, int)? _valued(Txn t, Rates rates) => switch (rates.toBase(t.amount, t.currency)) {
      final v? => (t, v),
      null => null,
    };

/// The day after [d], or [days] later. Counts days, not hours, so it survives daylight saving.
DateTime plusDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

/// "January 2027".
String monthYear(DateTime d) => '${DateFormat.MMMM().format(d).tr()} ${d.year}';

/// Days from [from] inclusive to [to] exclusive with no spending in any currency.
List<DateTime> noSpendDays(Iterable<Txn> txns, DateTime from, DateTime to) {
  final spent = {for (final t in txns) if (t.type.isExpense) dayOf(t.date)};
  return [
    for (var d = dayOf(from); d.isBefore(to); d = plusDays(d, 1))
      if (!spent.contains(d)) d,
  ];
}

/// The first and last day of the longest unbroken run in [days], which are in order.
({DateTime first, DateTime last, int length})? longestRun(List<DateTime> days) {
  ({DateTime first, DateTime last, int length})? best;
  var length = 0;
  for (final (i, d) in days.indexed) {
    length = i > 0 && daysBetween(days[i - 1], d) == 1 ? length + 1 : 1;
    if (best == null || length > best.length) best = (first: plusDays(d, 1 - length), last: d, length: length);
  }
  return best;
}

/// The seven days that end today against the seven before. Whole weeks on both
/// sides, so the comparison is fair on any day.
class WeekReview {
  WeekReview(Iterable<Txn> txns, Rates rates, this.today, {DateTime? firstDate})
      : start = plusDays(today, -6),
        previousStart = plusDays(today, -13) {
    final now = [for (final t in txns) if (!t.date.isBefore(start) && t.date.isBefore(plusDays(today, 1))) t];
    final before = [for (final t in txns) if (!t.date.isBefore(previousStart) && t.date.isBefore(start)) t];
    week = Summary(now, rates);
    previous = Summary(before, rates);
    top = slices(now, rates, (t) => t.categoryId).take(5).toList();
    payments = biggest(now, rates, 5);
    changes = [
      for (final c in {...week.byCategory.keys, ...previous.byCategory.keys})
        (category: c, now: week.byCategory[c] ?? 0, before: previous.byCategory[c] ?? 0),
    ].where((c) => c.now != c.before).toList()
      ..sort((a, b) => (b.now - b.before).abs().compareTo((a.now - a.before).abs()));
    // Days before Mint was used say nothing.
    final from = firstDate != null && firstDate.isAfter(start) ? dayOf(firstDate) : start;
    quietDays = firstDate == null ? const [] : noSpendDays(now, from, plusDays(today, 1));
  }

  final DateTime today, start, previousStart;
  late final Summary week, previous;
  late final List<Slice<int?>> top;
  late final List<({int? category, int now, int before})> changes;
  late final List<Txn> payments;
  late final List<DateTime> quietDays;
}

/// A calendar year, up to today.
class YearReview {
  /// [txns] may reach outside the year. [firstDate] is when Mint was first used.
  YearReview(Iterable<Txn> all, Rates rates, this.year, DateTime today,
      {DateTime? firstDate, Set<int> subscriptionRules = const {}, Set<int> subscriptionCategories = const {}}) {
    final start = DateTime(year), end = DateTime(year + 1);
    final txns = [for (final t in all) if (!t.date.isBefore(start) && t.date.isBefore(end)) t];
    total = Summary(txns, rates);
    months = [
      for (var m = 1; m <= 12; m++)
        (
          Period(DateTime(year, m), DateTime(year, m + 1)),
          Summary(txns.where((t) => t.date.month == m), rates),
        ),
    ];
    categories = slices(txns, rates, (t) => t.categoryId);
    shops = slices(txns.where((t) => t.title.trim().isNotEmpty), rates, (t) => titleKey(t.title));
    priciestDay = slices(txns, rates, (t) => dayOf(t.date)).firstOrNull;
    biggestPurchase = biggest(txns, rates, 1).firstOrNull;
    final perMonth = <int, int>{};
    for (final t in wholeTxns(txns).where((t) => t.type.isExpense)) {
      perMonth[t.date.month] = (perMonth[t.date.month] ?? 0) + 1;
    }
    busiestMonth = perMonth.entries.fold(null, (best, e) {
      return best == null || e.value > best.count ? (month: DateTime(year, e.key), count: e.value) : best;
    });
    final subscribed = txns.where((t) =>
        subscriptionRules.contains(t.recurringId) || subscriptionCategories.contains(t.categoryId));
    subscriptions = Summary(subscribed, rates).expense;
    if (firstDate != null) {
      final from = firstDate.isAfter(start) ? dayOf(firstDate) : start;
      final tomorrow = plusDays(today, 1);
      quietRun = longestRun(noSpendDays(txns, from, tomorrow.isBefore(end) ? tomorrow : end));
    }
  }

  final int year;
  late final Summary total;
  late final List<(Period, Summary)> months;
  late final List<Slice<int?>> categories;
  late final List<Slice<String>> shops;
  late final Slice<DateTime>? priciestDay;
  late final Txn? biggestPurchase;

  /// By number of payments.
  late final ({DateTime month, int count})? busiestMonth;
  late final int subscriptions;
  ({DateTime first, DateTime last, int length})? quietRun;

  int get saved => total.income - total.expense;
}

/// Any range of days against the range of the same length just before it.
class RangeReport {
  /// [to] is the last day, included. [txns] must reach back to [previousFrom].
  RangeReport(Iterable<Txn> txns, Rates rates, DateTime from, DateTime to)
      : from = dayOf(from),
        end = plusDays(to, 1),
        previousFrom = startBefore(from, to) {
    current = [for (final t in txns) if (!t.date.isBefore(this.from) && t.date.isBefore(end)) t];
    earlier = [for (final t in txns) if (!t.date.isBefore(previousFrom) && t.date.isBefore(this.from)) t];
    now = Summary(current, rates);
    before = Summary(earlier, rates);
  }

  static DateTime startBefore(DateTime from, DateTime to) => plusDays(from, -daysBetween(from, to) - 1);

  final DateTime from, end, previousFrom;
  late final List<Txn> current, earlier;
  late final Summary now, before;
}
