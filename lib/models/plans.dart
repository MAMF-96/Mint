import '../data/db/database.dart';
import '../l10n/tr.dart';
import 'dates.dart';
import 'money.dart';
import 'reports.dart';

/// How the payments of an installment plan change.
enum PlanKind {
  same('Same every time'),
  smaller('Gets smaller'),
  different('Different amounts');

  const PlanKind(this._label);
  final String _label;
  String get label => _label.tr();
}

/// The kind that shows [d] without losing anything.
PlanKind planKind(Debt d) {
  final plan = readSchedule(d.schedule);
  if (plan.isEmpty) return PlanKind.same;
  final steps = steppedPayments(plan.first.amount, plan.last.amount, plan.length, plan.first.due!, d.frequency);
  final even = plan.first.amount > plan.last.amount && plan.indexed.every((p) => p.$2 == steps[p.$1]);
  return even ? PlanKind.smaller : PlanKind.different;
}

int planTotal(Iterable<PlannedPayment> plan) => plan.fold(0, (s, p) => s + p.amount);

/// The date after [dates], which are [every] apart or were changed by hand.
DateTime nextPaymentDate(List<DateTime> dates, Frequency every) =>
    // From the first, so the 31st comes back after February.
    occurrenceDate(dates.first, every, dates.length - 1) == dates.last
        ? occurrenceDate(dates.first, every, dates.length)
        : occurrenceDate(dates.last, every, 1);

/// What counts toward [g]: money set aside, the assets chosen, and what was paid
/// into the gam'eyas chosen and has not come back yet.
({int total, Set<String> missing}) goalSaved(
  Goal g, {
  required Iterable<GoalContribution> contributions,
  required Iterable<GoalSource> sources,
  required Iterable<Asset> assets,
  required Iterable<CircleStatus> circles,
  required Rates rates,
}) {
  final (assetIds, circleIds) = goalSourceIds(g, sources);
  var total = contributions.where((c) => c.goalId == g.id).fold(0, (s, c) => s + c.amount);
  final missing = <String>{};
  for (final (amount, currency) in [
    for (final a in assets) if (assetIds.contains(a.id)) (assetValue(a), a.currency),
    for (final c in circles) if (circleIds.contains(c.circle.id) && c.balance > 0) (c.balance, c.circle.currency),
  ]) {
    final v = rates.convert(amount, currency, g.currency);
    v == null ? missing.add(currency) : total += v;
  }
  return (total: total, missing: missing);
}

/// The assets and gam'eyas that count toward [g], with the one asset of Mint 1.4.
(Set<int>, Set<int>) goalSourceIds(Goal g, Iterable<GoalSource> sources) {
  final mine = sources.where((s) => s.goalId == g.id);
  return ({?g.assetId, for (final s in mine) ?s.assetId}, {for (final s in mine) ?s.circleId});
}

/// What the bills calendar can show alone.
enum BillFilter {
  all('Everything'),
  bills('Bills & subscriptions'),
  debts('Installments & loans'),
  circles("Gam'eyas"),
  cards('Cards'),
  other('Income & other');

  const BillFilter(this._label);
  final String _label;
  String get label => _label.tr();

  /// Whether [u] moves money between the user's own accounts.
  static bool isMove(Upcoming u) => u.kind == UpcomingKind.recurring && !u.incoming && !u.isSpending;

  /// Whether [u] is in the total to pay. A card's charges count in its bill, in
  /// the month that is due. A filter leaves that bill out, so there they count.
  bool counts(Upcoming u) => u.isPaid || this != all && u.card != null && !isMove(u);

  bool shows(Upcoming u) => this == all || this == of(u);
  static BillFilter of(Upcoming u) => switch (u.kind) {
        UpcomingKind.debt => debts,
        UpcomingKind.circle => circles,
        UpcomingKind.card => cards,
        UpcomingKind.recurring when u.isSpending => bills,
        _ => other,
      };
}

/// What Coming up in Plan can show alone.
enum UpcomingType {
  income('Income'),
  interest('Interest & certificates'),
  subscriptions('Subscriptions'),
  bills('Bills'),
  cards('Cards'),
  debts('Installments & loans'),
  circles("Gam'eyas"),
  other('Other');

  const UpcomingType(this._label);
  final String _label;
  String get label => _label.tr();

  static UpcomingType of(Upcoming u) => switch (u.kind) {
        UpcomingKind.debt => debts,
        UpcomingKind.circle => circles,
        UpcomingKind.card => cards,
        UpcomingKind.maturity => interest,
        UpcomingKind.recurring when u.incoming => income,
        UpcomingKind.recurring when u.isSubscription => subscriptions,
        UpcomingKind.recurring when u.isSpending => bills,
        _ => other,
      };
}

/// One thing that pays [amount] again and again: a salary or a certificate.
class IncomeSource {
  IncomeSource.rule(RecurringRule this.rule, DateTime until)
      : asset = null,
        name = rule.title,
        amount = rule.amount,
        currency = rule.currency,
        every = rule.frequency,
        next = occurrenceDate(rule.startDate, rule.frequency, rule.occurrence),
        times = 0 {
    while (occurrenceDate(rule!.startDate, every, rule!.occurrence + times).isBefore(until)) {
      times++;
    }
  }
  IncomeSource.interest(Asset this.asset, this.next, DateTime until)
      : rule = null,
        name = asset.name,
        amount = certificatePayout(asset),
        currency = asset.currency,
        every = asset.payout!,
        times = payoutDates(asset, until: until).length;

  final RecurringRule? rule;
  final Asset? asset;
  final String name, currency;
  final int amount;
  final Frequency every;
  final DateTime next;

  /// How many payments are still to come this month, late ones included.
  int times;
}

/// Soonest first. A pot of a gam'eya and a loan paid back are the user's own money.
List<IncomeSource> incomeSources(Iterable<RecurringRule> rules, Iterable<Asset> assets, DateTime until) => [
      for (final r in rules) if (r.active && r.type.isIncome) IncomeSource.rule(r, until),
      for (final a in assets)
        if (a.accountId != null && a.quantity > 0)
          // Interest comes at least yearly.
          if (payoutDates(a, until: DateTime(until.year + 2, until.month)).firstOrNull case final next?)
            IncomeSource.interest(a, next, until),
    ]..sort((a, b) => a.next.compareTo(b.next));

/// What is due in the calendar month of [day] and not paid. What is late from
/// earlier months is not in it.
({int total, Set<String> missing}) leftToPay(Iterable<Upcoming> items, DateTime day, Rates rates) => sumInBase([
      for (final u in items)
        if (u.isPaid && u.date.year == day.year && u.date.month == day.month) (u.amount, u.currency),
    ], rates);
