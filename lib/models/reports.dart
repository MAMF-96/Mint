import 'dart:math';

import 'package:drift/drift.dart' show Value;

import '../data/db/database.dart';
import '../l10n/tr.dart';
import 'brands.dart';
import 'dates.dart';
import 'money.dart';

/// [txns] as they count in reports: without those the user left out, and with
/// each refund taken off what it paid back instead of being income. Balances
/// need the transactions as they are.
///
/// With [parts], one split between categories comes back once for each, with the
/// same id and its part of the amount. [wholeTxns] undoes that.
///
/// What InstaPay took for money that does not count, such as a transfer between the user's
/// accounts, was spent all the same: it comes as spending with the same id.
List<Txn> countedTxns(Iterable<Txn> txns, Iterable<Refund> refunds, [Iterable<TxnPart> parts = const []]) {
  final split = <int, List<TxnPart>>{};
  for (final p in parts) {
    (split[p.txnId] ??= []).add(p);
  }

  final back = <int, int>{};
  for (final r in refunds) {
    for (final id in [r.refundId, r.expenseId]) {
      back[id] = (back[id] ?? 0) + r.amount;
    }
  }
  return [
    for (final t in txns) ...[
      if (t.fee > 0 && (t.uncounted || !t.type.isExpense))
        t.copyWith(type: TxType.expense, amount: t.fee, title: instapayFeeTitle, toAccountId: const Value(null), uncounted: false),
      if (!t.type.isExpense && !t.type.isIncome)
        t
      else if (!t.uncounted && t.amount > (back[t.id] ?? 0))
        ..._split(t, t.amount - (back[t.id] ?? 0), split[t.id] ?? const []),
    ],
  ];
}

/// [t] with only [counted] of its amount left, shared between its categories in
/// the same proportions.
Iterable<Txn> _split(Txn t, int counted, List<TxnPart> parts) sync* {
  var rest = counted;
  for (final p in parts) {
    final part = min(rest, (p.amount * counted / t.amount).round());
    if (part <= 0) continue;
    rest -= part;
    yield t.copyWith(amount: part, categoryId: Value(p.categoryId));
  }
  if (rest > 0) yield rest == t.amount ? t : t.copyWith(amount: rest);
}

/// [counted] with the parts of each transaction added up again.
List<Txn> wholeTxns(Iterable<Txn> counted) {
  final out = <(int, TxType), Txn>{};
  for (final t in counted) {
    // The last one has the transaction's own category.
    out[(t.id, t.type)] = switch (out[(t.id, t.type)]) { final other? => t.copyWith(amount: t.amount + other.amount), _ => t };
  }
  return out.values.toList();
}

extension SentAmount on Txn {
  /// Without what InstaPay took: the amount in the bank's message.
  int get sent => amount - fee;
}

extension TxnValue on Rates {
  /// What [t] came to in the base currency at the time. Null when a rate is missing.
  int? valueOf(Txn t) => switch (t.baseRate) {
        final rate? when t.currency != base => (t.amount * rate).round(),
        _ => toBase(t.amount, t.currency),
      };
}

/// Income and spending over a set of transactions, in the base currency.
/// [txns] come from [countedTxns].
class Summary {
  Summary(Iterable<Txn> txns, Rates rates) {
    for (final t in txns) {
      if (!t.type.isExpense && !t.type.isIncome) continue;
      final amount = rates.valueOf(t);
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

/// Whether the balance of [a] is in the user's totals.
bool isCounted(Account a) => !a.archived && !a.excluded;

/// End-of-day balance of the counted [accounts] together, in the base currency, from [from]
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
  final open = accounts.where(isCounted);
  final currency = {for (final a in open) a.id: a.currency};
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
  var balance = sumInBase([for (final a in open) (balances[a.id] ?? 0, a.currency)], rates).total;
  final out = <(DateTime, int)>[];
  for (var d = today; !d.isBefore(start); d = DateTime(d.year, d.month, d.day - 1)) {
    out.add((d, balance));
    balance -= change[d] ?? 0;
  }
  return out.reversed.toList();
}

enum BudgetState { ok, near, over }

class BudgetStatus {
  BudgetStatus(this.budget, this.spent, {this.carry = 0, this.window, this.missingRates = const {}});
  final Budget budget;
  final int spent;

  /// What was left over from the months before, on top of the budget's own amount.
  final int carry;

  /// The dates of a budget that is not for a month.
  final Period? window;

  /// Currencies left out of [spent] because they have no rate.
  final Set<String> missingRates;

  /// The limit for the whole month. A group has no category either, but it has a name.
  bool get isOverall => budget.categoryId == null && budget.name == null;

  int get limit => budget.amount + carry;
  int get remaining => limit - spent;
  double get ratio => spent / limit;
  BudgetState get state => spent > limit
      ? BudgetState.over
      : ratio * 100 >= budget.alertPercent
          ? BudgetState.near
          : BudgetState.ok;
}

/// The monthly budgets that hold in [period]: one set only for that month stands
/// in for the usual one. Those for other dates are never among them.
List<Budget> budgetsFor(List<Budget> all, Period period) {
  final budgets = [for (final b in all) if (b.start == null) b];
  final only = [for (final b in budgets) if (b.month != null && period.contains(b.month!)) b];
  return [
    ...only,
    for (final b in budgets)
      if (b.month == null && (b.name != null || !only.any((o) => o.categoryId == b.categoryId))) b,
  ];
}

/// [groups] has the categories of each budget group, by budget id. [carry] is
/// what each budget has left over from the months before.
List<BudgetStatus> budgetStatuses(List<Budget> budgets, Summary month,
        [Map<int, Set<int>> groups = const {}, int Function(Budget)? carry]) =>
    [
      for (final b in budgets) BudgetStatus(b, spentOn(b, month, groups), carry: carry?.call(b) ?? 0),
    ]..sort((a, b) => b.ratio.compareTo(a.ratio));

/// The part of [spending] that [b] covers.
int spentOn(Budget b, Summary spending, Map<int, Set<int>> groups) {
  final members = groups[b.id] ?? const <int>{};
  if (b.name != null && (b.start == null || members.isNotEmpty)) {
    return members.fold(0, (s, c) => s + (spending.byCategory[c] ?? 0));
  }
  return b.categoryId == null ? spending.expense : spending.byCategory[b.categoryId] ?? 0;
}

/// What [b] has left over from the months before [period]. Spending too much
/// takes nothing off the next month.
///
/// A month with a limit of its own in [all] passes on what is left of that one.
int carryInto(Budget b, Period period, {required int startDay, required int Function(Period) spent, List<Budget> all = const []}) {
  if (b.rolloverFrom == null) return 0;
  var month = Period.containing(b.rolloverFrom!, startDay);
  if (month.start.isAfter(period.start)) return 0;
  var carry = b.carried;
  for (; month.start.isBefore(period.start); month = month.shift(1)) {
    final own = b.name != null
        ? null
        : all.where((o) => o.name == null && o.categoryId == b.categoryId && o.month != null && month.contains(o.month!)).firstOrNull;
    carry = max(0, (own?.amount ?? b.amount + carry) - spent(month));
  }
  return carry;
}

/// The dates [b] is about on [day]: its only ones, or the round it is in or
/// will start with. Null for a monthly budget.
Period? budgetWindow(Budget b, DateTime day) {
  if (b.start == null) return null;
  final start = dayOf(b.start!), every = b.every;
  if (every == null) {
    final last = b.lastDay ?? start;
    return Period(start, DateTime(last.year, last.month, last.day + 1));
  }
  var n = 0;
  while (!occurrenceDate(start, every, n + 1).isAfter(day)) {
    n++;
  }
  return Period(occurrenceDate(start, every, n), occurrenceDate(start, every, n + 1));
}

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

typedef PlannedPayment = ({DateTime? due, int amount});

/// [total] in [count] equal payments. The last is smaller when it does not divide evenly.
List<PlannedPayment> equalPayments(int total, int count, DateTime? first, Frequency every) {
  final each = (total / count).ceil();
  return [
    for (var n = 0; n == 0 || n < count && total > each * n; n++)
      (due: first == null ? null : occurrenceDate(first, every, n), amount: min(each, total - each * n)),
  ];
}

/// Payments that go from [first] down to [last] in equal steps, as when a bank
/// takes the same part of the loan each time and interest on what is left.
List<PlannedPayment> steppedPayments(int first, int last, int count, DateTime start, Frequency every) => [
      for (var n = 0; n < count; n++)
        (
          due: occurrenceDate(start, every, n),
          amount: count == 1 ? first : (first + (last - first) * n / (count - 1)).round(),
        ),
    ];

/// The text in [Debts.schedule].
String writeSchedule(Iterable<PlannedPayment> plan) =>
    [for (final p in plan) '${p.due!.toIso8601String().substring(0, 10)}:${p.amount}'].join(',');

/// Empty when any part cannot be read, as after an edited backup, so the plan
/// falls back to equal payments.
List<PlannedPayment> readSchedule(String text) {
  final plan = <PlannedPayment>[];
  for (final p in text.split(',')) {
    final parts = p.split(':'), due = DateTime.tryParse(parts.first), amount = int.tryParse(parts.last);
    if (parts.length != 2 || due == null || amount == null) return const [];
    plan.add((due: due, amount: amount));
  }
  return plan;
}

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

  /// What was let off for paying an installment plan early. It is stored as a
  /// loan movement without an account, so it is not spending.
  static bool isDiscount(Debt d, Txn t) => d.isInstallment && t.type == TxType.debtOut && t.accountId == null;
  int get discount => payments.fold(0, (s, t) => isDiscount(debt, t) ? s + t.amount : s);

  /// What the plan costs above the cash price.
  int get extraCost => max(0, debt.fees - discount);

  /// Every payment in order. They add up to the principal.
  late final List<PlannedPayment> plan = switch (readSchedule(debt.schedule)) {
    [] => equalPayments(debt.principal, debt.installments, debt.firstDue, debt.frequency),
    final typed => typed,
  };

  /// How many of [plan] are paid in full.
  late final int paidInstallments = () {
    if (isSettled) return debt.installments;
    var n = 0;
    for (var due = 0; n < plan.length - 1 && (due += plan[n].amount) <= paid; n++) {}
    return n;
  }();

  /// What is still due on the next installment.
  int get nextAmount =>
      isSettled ? 0 : min(remaining, plan.take(paidInstallments + 1).fold(0, (s, p) => s + p.amount) - paid);

  DateTime? get nextDue => isSettled ? null : plan[paidInstallments].due;
}

/// Where a gam'eya stands, derived from the transactions linked to it.
class CircleStatus {
  CircleStatus(this.circle, Iterable<Txn> linked) : moves = [for (final t in linked) if (t.circleId == circle.id) t];
  final Circle circle;
  final List<Txn> moves;

  /// The months I take a pot, in order: one for each share I hold.
  late final List<int> turns = {
    circle.myTurn,
    for (final t in circle.extraTurns.split(',')) ?int.tryParse(t.trim()),
  }.toList()
    ..sort();

  /// What I pay each month for all my shares.
  int get monthly => circle.share * turns.length;

  /// One pot. I take one for each of [turns].
  int get pot => circle.share * circle.members;

  /// All I pay, which is also all I receive.
  int get total => pot * turns.length;
  int get paid => moves.fold(0, (s, t) => t.type == TxType.circleOut ? s + t.amount : s);
  int get received => moves.fold(0, (s, t) => t.type == TxType.circleIn ? s + t.amount : s);

  /// Months paid in full, for all my shares.
  int get sharesPaid => paid ~/ monthly;
  bool get isPaid => paid >= total;
  bool get isReceived => received >= total;
  bool get isDone => isPaid && isReceived;

  /// Positive: the group holds my money. Negative: I took the pot and still owe shares.
  int get balance => paid - received;

  /// Less than [monthly] when more than was due came in before.
  int get nextAmount => monthly * (sharesPaid + 1) - paid;
  DateTime? get nextDue => isPaid ? null : addMonths(circle.startDate, sharesPaid);

  int get potsReceived => received ~/ pot;

  /// The turn whose pot comes next, or the last one once all have come.
  int get nextTurn => turns[min(potsReceived, turns.length - 1)];
  DateTime get payoutDate => addMonths(circle.startDate, nextTurn - 1);

  /// What is still to come of the next pot.
  int get potLeft => isReceived ? 0 : pot - received % pot;
}

/// When a card whose statement closes on this day of the month last closed.
DateTime lastClosing(int day, DateTime today) {
  final next = nextDayOfMonth(day, today);
  return dayInMonth(next.year, next.month - 1, day);
}

/// Where a credit card stands. With a statement day, what is owed splits into
/// the closed statement and what was spent since. Amounts are in the card's
/// currency.
class CardStatus {
  /// [txns] must reach back to the last statement, at most 31 days. The
  /// statement closes at the end of its day.
  CardStatus(this.card, this.balance, Iterable<Txn> txns, DateTime today, {this.held = 0}) {
    final day = card.statementDay;
    if (day == null) return;
    final nextClose = nextDayOfMonth(day, today);
    closed = lastClosing(day, today);
    DateTime after(DateTime d) => DateTime(d.year, d.month, d.day + 1);
    var owed = -balance, atClose = -balance;
    for (final t in txns) {
      final change = (t.accountId == card.id ? (t.type.isOut ? -t.accountAmount : t.accountAmount) : 0) +
          (t.toAccountId == card.id ? t.toAmount ?? 0 : 0);
      if (!t.date.isBefore(after(closed!))) atClose += change;
      // Dated ahead, past the next statement.
      if (!t.date.isBefore(after(nextClose))) {
        owed += change;
      } else if (!t.date.isBefore(after(closed!)) && change > 0) {
        _paidSince += change;
      }
    }
    // The bank's own figure wins, until the next bill.
    if (card.billAmount case final bill? when card.billClosed == closed) {
      atClose = bill;
      statementTold = true;
    }
    statement = max(0, atClose);
    statementLeft = max(0, atClose - _paidSince);
    nextStatement = max(0, owed - statementLeft);
    if (card.minPercent case final percent?) {
      minimumLeft = min(statementLeft, max(0, (statement * percent / 100).ceil() - _paidSince));
    }
    if (card.dueDay case final due?) {
      // Due in the month the statement closes, or in the next if that day came first.
      dueDate = dayInMonth(closed!.year, closed!.month + (due > day ? 0 : 1), due);
      nextDueDate = dueAfter(today);
    }
  }

  /// When something bought on [date] has to be paid. The card must have a due day.
  DateTime dueAfter(DateTime date) {
    final due = card.dueDay!, day = card.statementDay;
    if (day == null) return nextDayOfMonth(due, DateTime(date.year, date.month, date.day + 1));
    final close = nextDayOfMonth(day, date);
    return dayInMonth(close.year, close.month + (due > day ? 0 : 1), due);
  }

  final Account card;
  final int balance;

  /// Installments not charged yet. The bank holds them out of the limit.
  final int held;

  /// Payments and refunds since the statement closed. They reduce it first.
  int _paidSince = 0;

  /// When the last statement closed. Null without a statement day.
  DateTime? closed;

  /// The closed statement: its total, what is still to pay, and by when.
  int statement = 0, statementLeft = 0;

  /// Whether [statement] was typed in from the bank.
  bool statementTold = false;
  DateTime? dueDate;

  /// What is left of the least the bank accepts. Null if that is not set.
  int? minimumLeft;

  /// Spent since [closed], less any credit. It is due on [nextDueDate].
  int nextStatement = 0;
  DateTime? nextDueDate;

  int get owed => max(0, -balance);
  int get available => (card.creditLimit ?? 0) + balance - held;
  double get used => (card.creditLimit ?? 0) <= 0 ? 0 : (owed + held) / card.creditLimit!;
}

/// What installment plans still have to charge to [card], in its currency.
int heldOn(Account card, Iterable<DebtStatus> debts, Rates rates) => [
      for (final d in debts)
        if (d.debt.cardId == card.id && !d.isSettled) rates.convert(d.remaining, d.debt.currency, card.currency) ?? 0,
    ].fold(0, (s, v) => s + v);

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
    this.paid = 0,
  }) : nisab = goldPrice == null ? null : goldPrice * 85 {
    void add(ZakatPart part, int amount, String currency) {
      if (amount <= 0) return;
      final v = rates.toBase(amount, currency);
      v == null ? missing.add(currency) : parts[part] = (parts[part] ?? 0) + v;
    }

    // Also those left out of the totals: zakat may be due on them. A credit card is the bank's money.
    for (final a in accounts.where((a) => !a.archived && a.creditLimit == null && a.dueDay == null)) {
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
        AssetKind.property || AssetKind.vehicle || AssetKind.business || AssetKind.item => null,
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

  /// Already paid for this year, which is no longer in [total].
  final int paid;

  bool get reached => nisab != null && total + paid >= nisab!;
  int get due => reached ? max(0, ((total + paid) / 40).round() - paid) : 0;
}

const zakatTitle = 'Zakat';

/// A transaction's title on screen: those Mint gives itself are stored in English.
String shownTitle(String title) => const {zakatTitle, adjustmentTitle, instapayFeeTitle}.contains(title) ? title.tr() : title;

const adjustmentTitle = 'Balance adjustment';
const instapayFeeTitle = 'InstaPay fee';

/// Whether [t] only brought its account to the balance the user or the bank gave.
bool isAdjustment(Txn t) => t.uncounted && t.title == adjustmentTitle;

/// Expected money in every account but credit cards, for each day from [today]
/// until [until]: known bills and income, plus everyday spending at the pace of
/// the last 60 days. Null with under two weeks of history.
({List<(DateTime, int)> line, int daily})? forecast({
  required Iterable<Account> accounts,
  required Map<int, int> balances,
  required Iterable<Upcoming> upcoming,
  required Iterable<RecurringRule> rules,
  required Iterable<Txn> txns,
  Iterable<Asset> assets = const [],
  required Rates rates,
  required DateTime today,
  required DateTime until,
}) {
  // A debit card has neither. A credit card's bill is in [upcoming].
  final liquid = {for (final a in accounts) if (a.creditLimit == null && a.dueDay == null && isCounted(a)) a.id: a.currency};
  final outside = {for (final a in accounts) if (a.excluded) a.id};
  final start = DateTime(today.year, today.month, today.day - 60);
  final recent = txns.where((t) => liquid.containsKey(t.accountId) && !t.date.isBefore(start) && t.date.isBefore(today));
  if (recent.isEmpty) return null;
  final first = recent.map((t) => t.date).reduce((a, b) => a.isBefore(b) ? a : b);
  final days = daysBetween(first, today);
  if (days < 14) return null;
  // Payments typed in by hand before their bill was tracked are in [upcoming] too.
  final tracked = {zakatTitle.toLowerCase(), for (final r in rules) if (r.active) r.title.trim().toLowerCase()};
  final everyday = [
    for (final t in recent)
      if (t.type.isExpense && t.recurringId == null && t.debtId == null && !tracked.contains(t.title.trim().toLowerCase()))
        rates.valueOf(t) ?? 0,
  ].fold(0, (s, v) => s + v);
  final daily = everyday ~/ days;

  final change = <DateTime, int>{};
  for (final u in upcoming) {
    final late = u.date.isBefore(today);
    // Late income may never come. A repeating transfer stays in the accounts.
    // What a card pays for leaves with the card's bill.
    if (late && u.incoming || u.card != null) continue;
    if (u.kind == UpcomingKind.maturity && outside.contains(assets.where((a) => a.id == u.id).firstOrNull?.accountId)) continue;
    var incoming = u.incoming;
    if (u.kind == UpcomingKind.recurring) {
      final rule = rules.where((r) => r.id == u.id).firstOrNull;
      final from = outside.contains(rule?.accountId), to = outside.contains(rule?.toAccountId);
      if (!u.incoming && !u.isSpending) {
        if (from == to) continue;
        incoming = from;
      } else if (from) {
        continue;
      }
    }
    final day = late ? today : dayOf(u.date);
    final amount = rates.toBase(u.amount, u.currency) ?? 0;
    change[day] = (change[day] ?? 0) + (incoming ? amount : -amount);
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
  Upcoming(this.kind, this.id, this._name, this.date, this.amount, this.currency,
      {this.incoming = false, this.isSpending = false, this.isSubscription = false, this.step, this.card, this.categoryId, this._title = '{name}'});
  final UpcomingKind kind;
  final int id;
  final String _name, _title;
  final DateTime date;

  /// Translated when read, so a new language shows at once.
  String get title => _title.tr({'name': _name});

  /// Zero when there is nothing to pay, as when a warranty ends.
  final int amount;
  final String currency;
  final bool incoming;

  /// The credit card it will be charged to, by name, when that card's bill here
  /// has it too. Null for what is paid with money.
  final String? card;
  final int? categoryId;

  /// Whether the user's money goes down by [amount] on [date]. It does not when
  /// a card is charged or money moves between own accounts.
  bool get isPaid => !incoming && card == null && !(kind == UpcomingKind.recurring && !isSpending);

  /// Which payment of a plan this is.
  final ({int n, int of})? step;

  /// Paying it will count as spending in reports. A transfer or loan will not.
  final bool isSpending;
  final bool isSubscription;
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

  /// At least the last 31 days, to split card statements.
  required Iterable<Txn> txns,
  required List<Asset> assets,
  List<CircleStatus> circles = const [],
  List<Warranty> warranties = const [],
  ({DateTime date, int amount, String currency})? zakat,

  /// For what is charged to a card in another currency. Without it that is
  /// listed as paid with money.
  Rates? rates,
}) {
  final out = <Upcoming>[];
  final cards = {for (final a in accounts) if (!a.archived && a.dueDay != null) a.id: a};
  final charges = <int, List<(DateTime, int)>>{};
  // Puts a payment on its card's bill, and returns the card's name.
  String? charge(int? id, DateTime date, int amount, String currency) {
    final card = cards[id];
    if (card == null) return null;
    final v = currency == card.currency ? amount : rates?.convert(amount, currency, card.currency);
    if (v == null) return null;
    // A late one can only be charged from today on.
    (charges[card.id] ??= []).add((date.isBefore(now) ? dayOf(now) : date, v));
    return card.name;
  }

  for (final c in circles) {
    final Circle(:id, :name, :members, :startDate, :currency) = c.circle;
    for (var n = c.sharesPaid; n < members; n++) {
      final due = addMonths(startDate, n);
      if (!due.isBefore(until)) break;
      out.add(Upcoming(UpcomingKind.circle, id, name, due, n == c.sharesPaid ? c.nextAmount : c.monthly, currency,
          step: (n: n + 1, of: members)));
    }
    for (final (i, turn) in c.turns.indexed.skip(c.potsReceived)) {
      final date = addMonths(startDate, turn - 1);
      if (!date.isBefore(until)) break;
      out.add(Upcoming(UpcomingKind.circle, id, name, date, i == c.potsReceived ? c.potLeft : c.pot, currency,
          incoming: true, title: '{name} payout'));
    }
  }
  for (final w in warranties) {
    if (!w.expires.isBefore(dayOf(now)) && w.expires.isBefore(until)) {
      out.add(Upcoming(UpcomingKind.warranty, w.id, w.name, w.expires, 0, '', title: '{name} warranty ends'));
    }
  }
  if (zakat != null && zakat.date.isBefore(until)) {
    out.add(Upcoming(UpcomingKind.zakat, 0, '', zakat.date, zakat.amount, zakat.currency, isSpending: true, title: zakatTitle));
  }
  for (final r in rules.where((r) => r.active)) {
    for (var n = r.occurrence;; n++) {
      final date = occurrenceDate(r.startDate, r.frequency, n);
      if (!date.isBefore(until)) break;
      out.add(Upcoming(UpcomingKind.recurring, r.id, r.title, date, r.amount, r.currency,
          incoming: r.type == TxType.income,
          isSpending: r.type.isExpense,
          isSubscription: r.isSubscription,
          categoryId: r.categoryId,
          card: r.type.isOut ? charge(r.accountId, date, r.amount, r.currency) : null));
    }
  }
  for (final d in debts) {
    if (d.isSettled || d.debt.firstDue == null) continue;
    for (var n = d.paidInstallments; n < d.plan.length; n++) {
      final due = d.plan[n].due!;
      final amount = n == d.paidInstallments ? d.nextAmount : d.plan[n].amount;
      if (!due.isBefore(until)) break;
      out.add(Upcoming(UpcomingKind.debt, d.debt.id, d.debt.title, due, amount, d.debt.currency,
          incoming: d.debt.direction == DebtDirection.owedToMe,
          isSpending: d.debt.isInstallment,
          card: charge(d.debt.cardId, due, amount, d.debt.currency),
          step: d.plan.length > 1 ? (n: n + 1, of: d.plan.length) : null));
    }
  }
  for (final a in cards.values) {
    final balance = balances[a.id] ?? 0;
    final card = CardStatus(a, balance, txns, now);
    final bills = <DateTime, int>{
      if (balance < 0 || a.billAmount != null)
        if (card.closed == null)
          nextDayOfMonth(a.dueDay!, now): -balance
        else ...{card.dueDate!: card.statementLeft, card.nextDueDate!: card.nextStatement},
    };
    var credit = max(0, balance);
    for (final (date, amount) in (charges[a.id] ?? const <(DateTime, int)>[]).toList()..sort((a, b) => a.$1.compareTo(b.$1))) {
      final left = max(0, amount - credit);
      credit -= amount - left;
      bills.update(card.dueAfter(date), (v) => v + left, ifAbsent: () => left);
    }
    for (final MapEntry(key: due, value: amount) in bills.entries) {
      if (amount > 0 && due.isBefore(until)) {
        out.add(Upcoming(UpcomingKind.card, a.id, a.name, due, amount, a.currency, title: '{name} bill'));
      }
    }
  }
  for (final a in assets.where((a) => a.quantity > 0)) {
    if (a.accountId != null) {
      for (final date in payoutDates(a, until: until)) {
        out.add(Upcoming(UpcomingKind.maturity, a.id, a.name, date, certificatePayout(a), a.currency,
            incoming: true, title: '{name} interest'));
      }
    }
    // One that ended stays, as late, until its money is recorded.
    if (a.maturity case final m? when m.isBefore(until)) {
      out.add(Upcoming(UpcomingKind.maturity, a.id, a.name, m, assetValue(a), a.currency, incoming: true, title: '{name} matures'));
    }
  }
  return out..sort((a, b) => a.date.compareTo(b.date));
}

/// Money to spend: what is in open accounts that count. A credit card that owes is a debt,
/// so it is in [owed] and does not lower [money]. An overdrawn account does, by [below].
({int money, int below, int owed, int overpaid, Set<String> missing}) moneyIn(Iterable<Account> accounts, Map<int, int> balances, Rates rates) {
  final open = [for (final a in accounts) if (isCounted(a)) (a, balances[a.id] ?? 0)];
  bool owes((Account, int) x) => x.$1.type == AccountType.card && x.$2 < 0;
  bool credit((Account, int) x) => x.$1.creditLimit != null;
  final money = sumInBase([for (final x in open) if (!owes(x) && !credit(x)) (x.$2, x.$1.currency)], rates);
  // What a bank owes back on a credit card is owned, but is no money to spend from an account.
  final overpaid = sumInBase([for (final x in open) if (!owes(x) && credit(x)) (x.$2, x.$1.currency)], rates);
  final owed = sumInBase([for (final x in open) if (owes(x)) (-x.$2, x.$1.currency)], rates);
  return (
    money: money.total,
    below: sumInBase([for (final x in open) if (!owes(x) && x.$2 < 0) (-x.$2, x.$1.currency)], rates).total,
    owed: owed.total,
    overpaid: overpaid.total,
    missing: {...money.missing, ...owed.missing, ...overpaid.missing},
  );
}

/// How often a certificate can pay interest, and how many times a year that is.
const payoutsPerYear = {Frequency.monthly: 12, Frequency.quarterly: 4, Frequency.halfYearly: 2, Frequency.yearly: 1};

/// One interest payment of a certificate, zero if it pays none.
int certificatePayout(Asset a) => interestOf(assetValue(a), a.rate, a.payout);
int interestOf(int amount, double? rate, Frequency? payout) =>
    rate == null || !payoutsPerYear.containsKey(payout) ? 0 : (amount * rate / 100 / payoutsPerYear[payout]!).round();

/// The interest dates of a certificate not recorded yet, before [until] and up to its maturity.
Iterable<DateTime> payoutDates(Asset a, {required DateTime until}) sync* {
  final Asset(:start, :payout, :maturity) = a;
  if (a.kind != AssetKind.certificate || start == null || payout == null || certificatePayout(a) <= 0) return;
  for (var n = a.payouts;; n++) {
    final date = occurrenceDate(start, payout, n + 1);
    if (!date.isBefore(until) || maturity != null && date.isAfter(maturity)) return;
    yield date;
  }
}

/// A certificate that reached its end, with its money not recorded as back yet.
bool isMatured(Asset a, DateTime today) =>
    a.kind == AssetKind.certificate && a.quantity > 0 && a.maturity != null && !a.maturity!.isAfter(today);

int assetValue(Asset a) => (a.unitPrice * a.quantity).round();

class RecurringSuggestion {
  RecurringSuggestion(this.key, this.last, this.frequency, this.next);

  /// What it is remembered by when the user turns it down.
  final String key;
  final Txn last;
  final Frequency frequency;
  final DateTime next;
}

/// The same for every payment to one company or for one title.
String repeatKey(String title) => billerOf(title) ?? title.trim().toLowerCase();

/// Finds charges that repeat, bills before the rest and then latest first: the last three with the same title and
/// currency, evenly spaced, with amounts within 15% of the latest. Two are enough in
/// a category of bills, by its icon in [icons], and one for a company that bills
/// every month: there the amount may change. [declined] holds the keys to leave out,
/// and [links] those that are payments of one of [rules].
List<RecurringSuggestion> detectRecurring(List<Txn> txns, List<RecurringRule> rules, DateTime now,
    {Map<int, String> icons = const {}, Set<String> declined = const {}, Map<String, int> links = const {}}) {
  final known = {...declined, for (final r in rules) ...[repeatKey(r.title), for (final l in links.entries) if (l.value == r.id) l.key]};
  final groups = <(String, String), List<Txn>>{};
  for (final t in txns) {
    final key = repeatKey(t.title);
    if (t.type != TxType.expense || t.accountId == null || key.isEmpty || t.title == instapayFeeTitle) continue;
    if (t.recurringId != null || t.debtId != null || known.contains(key)) continue;
    groups.putIfAbsent((key, t.currency), () => []).add(t);
  }
  bool isBill(Txn t) => const {'subscription', 'phone', 'bills'}.contains(icons[t.categoryId]);
  int rank(RecurringSuggestion s) => billerOf(s.last.title) != null || isBill(s.last) ? 0 : 1;
  final out = <RecurringSuggestion>[];
  for (final MapEntry(key: (key, _), value: g) in groups.entries) {
    g.sort((a, b) => b.date.compareTo(a.date));
    final a = g.first;
    final gaps = [for (var i = 0; i < 2 && i + 1 < g.length; i++) daysBetween(g[i + 1].date, g[i].date)];
    final steady = gaps.length == 2 && g.take(3).every((t) => (t.amount - a.amount).abs() <= a.amount * 0.15);
    var f = steady ? _frequencyOf(gaps) : null;
    if (f == null && gaps.every((d) => d >= 26)) {
      final last = gaps.isEmpty ? null : _frequencyOf([gaps.first]);
      if (billerOf(a.title) != null) {
        f = last ?? Frequency.monthly;
      } else if (isBill(a)) {
        f = last;
      }
    }
    if (f == null) continue;
    final next = occurrenceDate(a.date, f, 1);
    // A charge that already missed its date has probably been cancelled.
    if (daysBetween(next, now) > 10) continue;
    out.add(RecurringSuggestion(key, a, f, next));
  }
  return out..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : b.last.date.compareTo(a.last.date));
}

Frequency? _frequencyOf(List<int> gaps) {
  for (final (f, low, high) in const [
    (Frequency.weekly, 6, 8), (Frequency.biweekly, 13, 15), (Frequency.monthly, 26, 35), (Frequency.bimonthly, 56, 65), //
    (Frequency.quarterly, 85, 97), (Frequency.halfYearly, 176, 190), (Frequency.yearly, 355, 375),
  ]) {
    if (gaps.every((g) => g >= low && g <= high)) return f;
  }
  return null;
}

/// How many days before or after its date a bill can be paid.
int paidWithin(Frequency f) => f == Frequency.weekly ? 2 : 6;

/// The rule that [t], recorded from a bank message, is this time's payment of. Null
/// when none is due then or several are. Those that Mint adds by itself are left out.
/// [links] tells which bill a title pays when the bill has another name.
RecurringRule? ruleOf(Txn t, List<RecurringRule> rules, {Map<String, int> links = const {}}) {
  final key = repeatKey(t.title);
  final link = rules.where((r) => r.id == links[key]).firstOrNull?.id;
  final fits = [
    for (final r in rules)
      if (r.active && !r.autoPost && r.type == t.type && r.currency == t.currency && (link == null ? repeatKey(r.title) == key : r.id == link) &&
          t.amount * 2 >= r.amount && t.amount <= r.amount * 2 &&
          daysBetween(occurrenceDate(r.startDate, r.frequency, r.occurrence), t.date).abs() <= paidWithin(r.frequency))
        r,
  ];
  return key.isEmpty || fits.length != 1 ? null : fits.single;
}
