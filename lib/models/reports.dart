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

  /// The limit for the whole month. A group has no category either, but it has a name.
  bool get isOverall => budget.categoryId == null && budget.name == null;

  int get remaining => budget.amount - spent;
  double get ratio => spent / budget.amount;
  BudgetState get state => spent > budget.amount
      ? BudgetState.over
      : ratio * 100 >= budget.alertPercent
          ? BudgetState.near
          : BudgetState.ok;
}

/// [groups] has the categories of each budget group, by budget id.
List<BudgetStatus> budgetStatuses(List<Budget> budgets, Summary month, [Map<int, Set<int>> groups = const {}]) => [
      for (final b in budgets)
        BudgetStatus(
            b,
            b.name != null
                ? (groups[b.id] ?? const {}).fold(0, (s, c) => s + (month.byCategory[c] ?? 0))
                : b.categoryId == null
                    ? month.expense
                    : month.byCategory[b.categoryId] ?? 0),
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

  int get perInstallment => (debt.principal / debt.installments).ceil();
  int get paidInstallments => isSettled ? debt.installments : paid ~/ perInstallment;

  /// What is still due on the next installment.
  int get nextAmount {
    final due = perInstallment * (paidInstallments + 1) - paid;
    return due > remaining ? remaining : due;
  }

  DateTime? get nextDue => isSettled || debt.firstDue == null ? null : addMonths(debt.firstDue!, paidInstallments);
}

/// Where a gam'eya stands, derived from the transactions linked to it.
class CircleStatus {
  CircleStatus(this.circle, Iterable<Txn> linked) : moves = [for (final t in linked) if (t.circleId == circle.id) t];
  final Circle circle;
  final List<Txn> moves;

  int get pot => circle.share * circle.members;
  int get paid => moves.fold(0, (s, t) => t.type == TxType.circleOut ? s + t.amount : s);
  int get received => moves.fold(0, (s, t) => t.type == TxType.circleIn ? s + t.amount : s);
  int get sharesPaid => paid ~/ circle.share;
  bool get isPaid => paid >= pot;
  bool get isReceived => received >= pot;
  bool get isDone => isPaid && isReceived;

  /// Positive: the group holds my money. Negative: I took the pot and still owe shares.
  int get balance => paid - received;

  int get nextAmount => circle.share * (sharesPaid + 1) - paid;
  DateTime? get nextDue => isPaid ? null : addMonths(circle.startDate, sharesPaid);
  DateTime get payoutDate => addMonths(circle.startDate, circle.myTurn - 1);
}

/// Zakat at 2.5% of [total] once it reaches [nisab]: the value of 85 grams of
/// 24 karat gold. Amounts are in the base currency.
class Zakat {
  Zakat({
    required Iterable<Account> accounts,
    required Map<int, int> balances,
    required Iterable<Asset> assets,
    required Iterable<DebtStatus> debts,
    required Iterable<CircleStatus> circles,
    required Rates rates,
    required int? goldPrice,
    required Set<ZakatPart> skip,
  }) : nisab = goldPrice == null ? null : goldPrice * 85 {
    void add(ZakatPart part, int amount, String currency) {
      if (amount <= 0) return;
      final v = rates.toBase(amount, currency);
      v == null ? missing.add(currency) : parts[part] = (parts[part] ?? 0) + v;
    }

    for (final a in accounts) {
      final balance = balances[a.id] ?? 0;
      add(ZakatPart.accounts, balance, a.currency);
      add(ZakatPart.owedByMe, -balance, a.currency);
    }
    for (final a in assets) {
      final part = switch (a.kind) {
        AssetKind.gold => ZakatPart.gold,
        AssetKind.silver => ZakatPart.silver,
        AssetKind.certificate => ZakatPart.certificates,
        AssetKind.investment => ZakatPart.investments,
        // Things for personal use are not counted.
        AssetKind.item => null,
      };
      if (part != null) add(part, assetValue(a), a.currency);
    }
    for (final d in debts) {
      add(d.debt.direction == DebtDirection.owedToMe ? ZakatPart.owedToMe : ZakatPart.owedByMe, d.remaining,
          d.debt.currency);
    }
    for (final c in circles) {
      add(ZakatPart.owedToMe, c.balance, c.circle.currency);
      add(ZakatPart.owedByMe, -c.balance, c.circle.currency);
    }
    for (final e in parts.entries) {
      if (!skip.contains(e.key)) total += e.key == ZakatPart.owedByMe ? -e.value : e.value;
    }
  }

  final Map<ZakatPart, int> parts = {};
  final Set<String> missing = {};
  final int? nisab;
  int total = 0;

  bool get reached => nisab != null && total >= nisab!;
  int get due => reached ? (total / 40).round() : 0;
}

/// Prices noted for one item, oldest first.
class PriceStatus {
  PriceStatus(this.item, Iterable<PricePoint> all, DateTime today)
      : points = [for (final p in all) if (p.itemId == item.id) p] {
    final yearAgo = DateTime(today.year - 1, today.month, today.day);
    from = points.where((p) => !p.date.isBefore(yearAgo)).firstOrNull;
  }
  final PriceItem item;
  final List<PricePoint> points;

  /// The oldest price of the last 12 months, which [change] compares with.
  late final PricePoint? from;

  /// 0.25 is 25% dearer. Null until there are two prices to compare.
  double? get change => from == null || from == points.last ? null : points.last.amount / from!.amount - 1;
}

/// How much dearer the tracked items got on average. Null with nothing to compare.
double? averageChange(Iterable<PriceStatus> prices) {
  final changes = [for (final p in prices) ?p.change];
  return changes.isEmpty ? null : changes.reduce((a, b) => a + b) / changes.length;
}

const zakatTitle = 'Zakat';

/// Expected money in every account but credit cards, for each day from [today]
/// until [until]: known bills and income, plus everyday spending at the pace of
/// the last 60 days. Null with under two weeks of history.
({List<(DateTime, int)> line, int daily})? forecast({
  required Iterable<Account> accounts,
  required Map<int, int> balances,
  required Iterable<Upcoming> upcoming,
  required Iterable<RecurringRule> rules,
  required Iterable<Txn> txns,
  required Rates rates,
  required DateTime today,
  required DateTime until,
}) {
  final liquid = {for (final a in accounts) if (a.creditLimit == null && !a.archived) a.id: a.currency};
  final start = DateTime(today.year, today.month, today.day - 60);
  final recent = txns.where((t) => liquid.containsKey(t.accountId) && !t.date.isBefore(start) && t.date.isBefore(today));
  if (recent.isEmpty) return null;
  final first = recent.map((t) => t.date).reduce((a, b) => a.isBefore(b) ? a : b);
  final days = daysBetween(first, today);
  if (days < 14) return null;
  // Payments typed in by hand before their bill was tracked are in [upcoming] too.
  final tracked = {zakatTitle.toLowerCase(), for (final r in rules) if (r.active) r.title.trim().toLowerCase()};
  final everyday = sumInBase([
    for (final t in recent)
      if (t.type.isExpense && t.recurringId == null && t.debtId == null && !tracked.contains(t.title.trim().toLowerCase()))
        (t.amount, t.currency),
  ], rates).total;
  final daily = everyday ~/ days;

  final change = <DateTime, int>{};
  for (final u in upcoming) {
    final late = u.date.isBefore(today);
    // Late income may never come. A repeating transfer stays in the accounts.
    // shortcut: a subscription paid by card is taken out on its own date, not
    // with the card's bill; carry the account in Upcoming if that matters.
    if (late && u.incoming || u.kind == UpcomingKind.recurring && !u.incoming && !u.isSpending) continue;
    final day = late ? today : dayOf(u.date);
    final amount = rates.toBase(u.amount, u.currency) ?? 0;
    change[day] = (change[day] ?? 0) + (u.incoming ? amount : -amount);
  }
  var balance = sumInBase([for (final a in liquid.entries) (balances[a.key] ?? 0, a.value)], rates).total;
  final line = <(DateTime, int)>[];
  for (var d = today; d.isBefore(until); d = DateTime(d.year, d.month, d.day + 1)) {
    if (d != today) balance -= daily;
    balance += change[d] ?? 0;
    line.add((d, balance));
  }
  return (line: line, daily: daily);
}

enum UpcomingKind { recurring, debt, card, maturity, circle, zakat, warranty }

class Upcoming {
  Upcoming(this.kind, this.id, this.title, this.date, this.amount, this.currency, {this.incoming = false, this.isSpending = false});
  final UpcomingKind kind;
  final int id;
  final String title;
  final DateTime date;

  /// Zero when there is nothing to pay, as when a warranty ends.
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
  List<CircleStatus> circles = const [],
  List<Warranty> warranties = const [],
  ({DateTime date, int amount, String currency})? zakat,
}) {
  final out = <Upcoming>[];
  for (final c in circles) {
    final Circle(:id, :name, :share, :members, :startDate, :currency) = c.circle;
    for (var n = c.sharesPaid; n < members; n++) {
      final due = addMonths(startDate, n);
      if (!due.isBefore(until)) break;
      out.add(Upcoming(UpcomingKind.circle, id, name, due, n == c.sharesPaid ? c.nextAmount : share, currency));
    }
    if (!c.isReceived && c.payoutDate.isBefore(until)) {
      out.add(Upcoming(UpcomingKind.circle, id, '$name payout', c.payoutDate, c.pot - c.received, currency, incoming: true));
    }
  }
  for (final w in warranties) {
    if (!w.expires.isBefore(dayOf(now)) && w.expires.isBefore(until)) {
      out.add(Upcoming(UpcomingKind.warranty, w.id, '${w.name} warranty ends', w.expires, 0, ''));
    }
  }
  if (zakat != null && zakat.date.isBefore(until)) {
    out.add(Upcoming(UpcomingKind.zakat, 0, zakatTitle, zakat.date, zakat.amount, zakat.currency, isSpending: true));
  }
  for (final r in rules.where((r) => r.active)) {
    for (var n = r.occurrence;; n++) {
      final date = occurrenceDate(r.startDate, r.frequency, n);
      if (!date.isBefore(until)) break;
      out.add(Upcoming(UpcomingKind.recurring, r.id, r.title, date, r.amount, r.currency,
          incoming: r.type == TxType.income, isSpending: r.type.isExpense));
    }
  }
  for (final d in debts) {
    if (d.isSettled || d.debt.firstDue == null) continue;
    for (var n = d.paidInstallments; n < d.debt.installments; n++) {
      final due = addMonths(d.debt.firstDue!, n);
      // The last one is smaller when the total does not divide evenly.
      final left = d.debt.principal - d.perInstallment * n;
      final amount = n == d.paidInstallments ? d.nextAmount : (left < d.perInstallment ? left : d.perInstallment);
      if (!due.isBefore(until) || amount <= 0) break;
      out.add(Upcoming(UpcomingKind.debt, d.debt.id, d.debt.title, due, amount, d.debt.currency,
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
