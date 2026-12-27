import '../data/db/database.dart';
import 'dates.dart';
import 'money.dart';

/// Income and spending over a set of transactions, in the base currency.
class Summary {
  Summary(Iterable<Txn> txns, Rates rates) {
    for (final t in txns) {
      if (!t.type.isExpense && !t.type.isIncome) continue;
      final amount = rates.toBase(t.amount, t.currency);
      if (amount == null) {
        missingRates.add(t.currency);
      } else if (t.type.isIncome) {
        income += amount;
      } else {
        expense += amount;
        byCategory[t.categoryId] = (byCategory[t.categoryId] ?? 0) + amount;
      }
    }
  }

  int income = 0, expense = 0;
  final Map<int?, int> byCategory = {};

  /// Currencies left out of the totals because they have no rate.
  final Set<String> missingRates = {};
}

/// Sum of (amount, currency) pairs in the base currency.
({int total, Set<String> missing}) sumInBase(Iterable<(int, String)> amounts, Rates rates) {
  var total = 0;
  final missing = <String>{};
  for (final (amount, currency) in amounts) {
    final v = rates.toBase(amount, currency);
    if (v != null) {
      total += v;
    } else if (amount != 0) {
      missing.add(currency);
    }
  }
  return (total: total, missing: missing);
}

/// End-of-day balance of [accounts] together, in the base currency, from [from]
/// to [today]. Works back from today's [balances] through [txns], which must
/// reach back to [from]. Starts at the first transaction if that is later.
List<(DateTime, int)> balanceHistory({
  required List<Account> accounts,
  required Map<int, int> balances,
  required Iterable<Txn> txns,
  required Rates rates,
  required DateTime from,
  required DateTime today,
}) {
  final currency = {for (final a in accounts) a.id: a.currency};
  final change = <DateTime, int>{};
  DateTime? first;
  void add(DateTime day, int? account, int amount) {
    if (currency[account] case final c?) change[day] = (change[day] ?? 0) + (rates.toBase(amount, c) ?? 0);
  }

  for (final t in txns) {
    // The balance already counts transactions dated ahead.
    final day = t.date.isAfter(today) ? today : dayOf(t.date);
    if (first == null || day.isBefore(first)) first = day;
    add(day, t.accountId, t.type.isOut ? -t.accountAmount : t.accountAmount);
    add(day, t.toAccountId, t.toAmount ?? 0);
  }
  if (first == null) return const [];
  final start = first.isAfter(from) ? first : from;
  var balance = sumInBase([for (final a in accounts) (balances[a.id] ?? 0, a.currency)], rates).total;
  final out = <(DateTime, int)>[];
  for (var d = today; !d.isBefore(start); d = DateTime(d.year, d.month, d.day - 1)) {
    out.add((d, balance));
    balance -= change[d] ?? 0;
  }
  return out.reversed.toList();
}

enum BudgetState { ok, near, over }

class BudgetStatus {
  BudgetStatus(this.budget, this.spent);
  final Budget budget;
  final int spent;

  int get remaining => budget.amount - spent;
  double get ratio => spent / budget.amount;
  BudgetState get state => spent > budget.amount
      ? BudgetState.over
      : ratio * 100 >= budget.alertPercent
          ? BudgetState.near
          : BudgetState.ok;
}

List<BudgetStatus> budgetStatuses(List<Budget> budgets, Summary month) => [
      for (final b in budgets)
        BudgetStatus(b, b.categoryId == null ? month.expense : month.byCategory[b.categoryId] ?? 0),
    ]..sort((a, b) => b.ratio.compareTo(a.ratio));

/// What is left to spend each day until [end], today included, once bills still
/// due in the budget month are set aside. Negative when the bills do not fit.
///
/// Card bills are skipped: what they pay for already counts as spent.
int safeToSpend({
  required BudgetStatus overall,
  required Iterable<Upcoming> upcoming,
  required Rates rates,
  required DateTime today,
  required DateTime end,
}) =>
    (overall.remaining - billsBefore(end, upcoming, rates)) ~/ daysBetween(today, end);

int billsBefore(DateTime end, Iterable<Upcoming> upcoming, Rates rates) => sumInBase([
      for (final u in upcoming)
        if (u.isSpending && u.date.isBefore(end)) (u.amount, u.currency),
    ], rates).total;

/// Where a debt stands, derived from the transactions linked to it.
class DebtStatus {
  DebtStatus(this.debt, Iterable<Txn> linked) : payments = [for (final t in linked) if (_isPayment(debt, t)) t];

  static bool _isPayment(Debt d, Txn t) =>
      t.debtId == d.id && (d.direction == DebtDirection.owedToMe ? !t.type.isOut : t.type.isOut);

  final Debt debt;
  final List<Txn> payments;

  /// Payments are stored in the debt's currency.
  int get paid => payments.fold(0, (s, t) => s + t.amount);
  int get remaining => debt.principal - paid;
  bool get isSettled => remaining <= 0;

  int get _perInstallment => (debt.principal / debt.installments).ceil();
  int get paidInstallments => isSettled ? debt.installments : paid ~/ _perInstallment;

  /// What is still due on the next installment.
  int get nextAmount {
    final due = _perInstallment * (paidInstallments + 1) - paid;
    return due > remaining ? remaining : due;
  }

  DateTime? get nextDue => isSettled || debt.firstDue == null ? null : addMonths(debt.firstDue!, paidInstallments);
}

class StaffEntryStatus {
  StaffEntryStatus(this.entry, Iterable<Settlement> all) : settlements = [for (final s in all) if (s.entryId == entry.id) s];
  final StaffEntry entry;
  final List<Settlement> settlements;

  int get outstanding =>
      entry.kind == StaffEntryKind.note ? 0 : entry.amount - settlements.fold(0, (s, x) => s + x.amount);
}

/// Positive: the employee owes the company. Negative: the company owes them.
int staffBalance(Iterable<StaffEntryStatus> entries) =>
    entries.fold(0, (s, e) => s + e.outstanding * e.entry.kind.sign);

enum UpcomingKind { recurring, debt, card, maturity }

class Upcoming {
  Upcoming(this.kind, this.id, this.title, this.date, this.amount, this.currency, {this.incoming = false, this.isSpending = false});
  final UpcomingKind kind;
  final int id;
  final String title;
  final DateTime date;
  final int amount;
  final String currency;
  final bool incoming;

  /// Paying it will count as spending in reports. A transfer or loan will not.
  final bool isSpending;
}

/// How far ahead the app looks for bills.
const upcomingWindow = Duration(days: 45);

/// Everything due before [until], overdue items included, soonest first.
List<Upcoming> upcomingItems({
  required DateTime now,
  required DateTime until,
  required List<RecurringRule> rules,
  required List<DebtStatus> debts,
  required List<Account> accounts,
  required Map<int, int> balances,
  required List<Asset> assets,
}) {
  final out = <Upcoming>[];
  for (final r in rules.where((r) => r.active)) {
    for (var n = r.occurrence;; n++) {
      final date = occurrenceDate(r.startDate, r.frequency, n);
      if (!date.isBefore(until)) break;
      out.add(Upcoming(UpcomingKind.recurring, r.id, r.title, date, r.amount, r.currency,
          incoming: r.type == TxType.income, isSpending: r.type.isExpense));
    }
  }
  for (final d in debts) {
    if (d.nextDue case final due? when due.isBefore(until)) {
      out.add(Upcoming(UpcomingKind.debt, d.debt.id, d.debt.title, due, d.nextAmount, d.debt.currency,
          incoming: d.debt.direction == DebtDirection.owedToMe, isSpending: d.debt.isInstallment));
    }
  }
  for (final a in accounts.where((a) => !a.archived)) {
    final balance = balances[a.id] ?? 0;
    if (a.dueDay == null || balance >= 0) continue;
    final due = nextDayOfMonth(a.dueDay!, now);
    if (due.isBefore(until)) out.add(Upcoming(UpcomingKind.card, a.id, '${a.name} bill', due, -balance, a.currency));
  }
  for (final a in assets) {
    if (a.maturity case final m? when !m.isBefore(dayOf(now)) && m.isBefore(until)) {
      out.add(Upcoming(UpcomingKind.maturity, a.id, '${a.name} matures', m, assetValue(a), a.currency, incoming: true));
    }
  }
  return out..sort((a, b) => a.date.compareTo(b.date));
}

int assetValue(Asset a) => (a.unitPrice * a.quantity).round();

class RecurringSuggestion {
  RecurringSuggestion(this.last, this.frequency, this.next);
  final Txn last;
  final Frequency frequency;
  final DateTime next;
}

/// Finds charges that repeat: the last three with the same title and currency,
/// evenly spaced, with amounts within 15% of the latest.
List<RecurringSuggestion> detectRecurring(List<Txn> txns, List<RecurringRule> rules, DateTime now) {
  final known = {for (final r in rules) r.title.toLowerCase()};
  final groups = <String, List<Txn>>{};
  for (final t in txns) {
    final title = t.title.trim().toLowerCase();
    if (t.type != TxType.expense || t.accountId == null || title.isEmpty) continue;
    if (t.recurringId != null || t.debtId != null || known.contains(title)) continue;
    groups.putIfAbsent('$title|${t.currency}', () => []).add(t);
  }
  final out = <RecurringSuggestion>[];
  for (final g in groups.values) {
    if (g.length < 3) continue;
    g.sort((a, b) => b.date.compareTo(a.date));
    final [a, b, c, ...] = g;
    if ([b, c].any((t) => (t.amount - a.amount).abs() > a.amount * 0.15)) continue;
    final gaps = [daysBetween(b.date, a.date), daysBetween(c.date, b.date)];
    bool all(int lo, int hi) => gaps.every((g) => g >= lo && g <= hi);
    final f = all(6, 8)
        ? Frequency.weekly
        : all(26, 35)
            ? Frequency.monthly
            : all(355, 375)
                ? Frequency.yearly
                : null;
    if (f == null) continue;
    final next = occurrenceDate(a.date, f, 1);
    // A charge that already missed its date has probably been cancelled.
    if (daysBetween(next, now) > 10) continue;
    out.add(RecurringSuggestion(a, f, next));
  }
  return out;
}
