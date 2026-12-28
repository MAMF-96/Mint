import 'dart:math';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import 'dates.dart';
import 'money.dart';
import 'reports.dart';

/// Which debt gets the extra money first.
enum PayoffOrder {
  smallest('Smallest first'),
  interest('Highest interest first');

  const PayoffOrder(this._label);
  final String _label;
  String get label => _label.tr();
}

/// The least a card asks for, in percent of what it owes, when its account does not say.
const usualMinPercent = 5;

/// Past this the plan counts as never ending.
const payoffMonths = 600;

/// Something owed, in the base currency.
class PayoffDebt {
  PayoffDebt({required this.name, required this.owed, this.asks = const {}, this.freed = 0, this.rate = 0, this.minPercent = 0, this.floor = 0, this.status, this.card});

  factory PayoffDebt.plan(DebtStatus d, Rates rates, DateTime today) {
    final currency = d.debt.currency;
    int base(int v) => rates.toBase(v, currency)!;
    final asks = <int, int>{};
    var paid = d.paid;
    for (final p in d.plan) {
      final covered = min(paid, p.amount);
      paid -= covered;
      if (p.due case final due? when covered < p.amount) {
        // Late ones are due now.
        asks.update(max(0, _month(due) - _month(today)), (v) => v + base(p.amount - covered), ifAbsent: () => base(p.amount - covered));
      }
    }
    final owed = base(d.remaining);
    // Each payment rounds on its own when it is converted, so the last one takes the difference.
    if (asks.isNotEmpty) asks[asks.keys.reduce(max)] = asks[asks.keys.reduce(max)]! + owed - asks.values.fold(0, (s, v) => s + v);
    return PayoffDebt(name: d.debt.title, owed: owed, asks: asks, freed: base(_perMonth(d)), status: d);
  }

  /// [owed] is above zero, in the card's currency. Installments not charged yet
  /// are not in it: they are owed on their own plan until then.
  factory PayoffDebt.card(Account a, int owed, Rates rates) => PayoffDebt(
      name: a.name.tr(),
      owed: rates.toBase(owed, a.currency)!,
      rate: a.rate ?? 0,
      minPercent: a.minPercent ?? usualMinPercent,
      // A percentage of what is left alone would never reach zero.
      floor: rates.toBase(max(a.creditLimit! ~/ 100, minorUnits(a.currency)), a.currency)!,
      card: a);

  final String name;
  final int owed;

  /// What a plan asks for, by the number of months from now.
  final Map<int, int> asks;

  /// What a plan leaves free each month once it is paid.
  final int freed;

  /// Percent a year.
  final double rate;
  final int minPercent, floor;

  /// One of these is where it comes from.
  final DebtStatus? status;
  final Account? card;

  /// Nothing says when to pay it.
  bool get isUndated => card == null && asks.isEmpty;

  /// Can be more than what is left.
  int askedIn(int month, int left) =>
      card == null ? asks[month] ?? 0 : max(floor, (left * minPercent / 100).ceil());

  static int _month(DateTime d) => d.year * 12 + d.month;

  /// What the plan costs a month, by its dates. A single payment is no monthly cost.
  static int _perMonth(DebtStatus d) {
    final plan = d.plan, first = plan.first.due, last = plan.last;
    if (plan.length < 2 || first == null) return 0;
    if (d.debt.schedule.isEmpty) return perMonth(plan.first.amount, d.debt.frequency);
    final span = _month(last.due!) - _month(first);
    // The average, but not more than the last payment: some plans get smaller.
    return span == 0 ? 0 : min(last.amount, d.debt.principal * (plan.length - 1) ~/ (plan.length * span));
  }
}

/// What the user owes, and the currencies left out because they have no rate.
/// Plans and loans I owe, and what credit cards owe. Gam'eyas are not debts.
({List<PayoffDebt> debts, Set<String> missing}) payoffDebts({
  required Iterable<DebtStatus> debts,
  required Iterable<Account> accounts,
  required Map<int, int> balances,
  required Rates rates,
  required DateTime today,
}) {
  final out = <PayoffDebt>[], missing = <String>{};
  void add(String currency, PayoffDebt Function() read) =>
      rates.rateOf(currency) == null ? missing.add(currency) : out.add(read());
  for (final d in debts) {
    if (!d.isSettled && d.debt.direction == DebtDirection.owedByMe) add(d.debt.currency, () => PayoffDebt.plan(d, rates, today));
  }
  // shortcut: the minimum is a share of all that is owed, use CardStatus if this month's payment should lower it.
  for (final a in accounts) {
    final owed = -(balances[a.id] ?? 0);
    if (a.creditLimit != null && !a.archived && owed > 0) add(a.currency, () => PayoffDebt.card(a, owed, rates));
  }
  return (debts: out..removeWhere((d) => d.owed <= 0), missing: missing);
}

/// Pays [debts] month by month, this month first. In [end] and [ends] a month
/// is the number of months from now.
class Payoff {
  /// Without [extra] each debt gets only what it asks for. With it, the extra
  /// and the payments of finished debts go to the first debt in [order].
  Payoff(Iterable<PayoffDebt> debts, {int extra = 0, PayoffOrder order = PayoffOrder.smallest})
      : debts = [...debts]..sort((a, b) {
            final byRate = order == PayoffOrder.interest ? b.rate.compareTo(a.rate) : 0;
            return byRate != 0 ? byRate : a.owed.compareTo(b.owed);
          }) {
    final left = {for (final d in this.debts) d: d.owed}, freed = <PayoffDebt, int>{};
    for (var month = 0; month < payoffMonths && ends.length < left.length; month++) {
      int spare = extra <= 0 ? 0 : extra + freed.values.fold<int>(0, (s, v) => s + v);
      final paid = <PayoffDebt, int>{};
      void pay(PayoffDebt d, int amount) {
        left[d] = left[d]! - amount;
        paid[d] = (paid[d] ?? 0) + amount;
      }

      final open = [for (final d in this.debts) if (left[d]! > 0) d];
      for (final d in open) {
        final asked = d.askedIn(month, left[d]!), amount = min(asked, left[d]!);
        pay(d, amount);
        if (extra > 0) spare += asked - amount;
        freed[d] = d.card == null ? d.freed : asked;
      }
      for (final d in open) {
        final amount = min(spare, left[d]!);
        pay(d, amount);
        spare -= amount;
      }
      if (month == 0) now.addAll(paid);
      for (final d in open) {
        if (left[d]! == 0) {
          ends[d] = month;
          continue;
        }
        freed.remove(d);
        final cost = (left[d]! * d.rate / 1200).round();
        interest += cost;
        left[d] = left[d]! + cost;
      }
      // It only grows from here, and would outgrow a whole number.
      if (interest > 1 << 50) break;
    }
  }

  /// In the order they get the extra money.
  final List<PayoffDebt> debts;

  /// When each debt ends. One that never does is not in it.
  final ends = <PayoffDebt, int>{};

  /// What to pay for each debt this month.
  final now = <PayoffDebt, int>{};
  int interest = 0;

  /// The month all is paid. Null if that never comes.
  int? get end => ends.length < debts.length ? null : ends.values.fold<int>(0, max);
}
