import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import 'ledger_repository.dart';
import 'settings_repository.dart';

class PlanningRepository {
  PlanningRepository(this.db, this.ledger);
  final MintDatabase db;
  final LedgerRepository ledger;

  /// Posts every automatic occurrence that is due, catching up on days the app
  /// was closed. Returns how many were posted.
  Future<int> postDue(DateTime now, Rates rates) async {
    var posted = 0;
    final rules = await (db.select(db.recurringRules)..where((r) => r.active & r.autoPost)).get();
    for (final r in rules) {
      try {
        for (var n = r.occurrence; !occurrenceDate(r.startDate, r.frequency, n).isAfter(now); n++) {
          await payOccurrence(r, n, rates);
          posted++;
        }
      } on RuleException {
        // A rate is missing: the bill stays in Upcoming, where paying it says so.
      }
    }
    return posted;
  }

  /// Records occurrence [n] and advances the rule, atomically. Does nothing if
  /// [n] was already dealt with, as on a double tap.
  Future<void> payOccurrence(RecurringRule r, int n, Rates rates, {DateTime? date}) => db.transaction(() async {
        final now = await (db.select(db.recurringRules)..where((x) => x.id.equals(r.id))).getSingle();
        if (now.occurrence != n) return;
        await ledger.saveTxn(
          workspaceId: r.workspaceId,
          type: r.type,
          amount: r.amount,
          currency: r.currency,
          account: await db.ledgerDao.account(r.accountId),
          toAccount: r.toAccountId == null ? null : await db.ledgerDao.account(r.toAccountId!),
          categoryId: r.categoryId,
          date: date ?? occurrenceDate(r.startDate, r.frequency, n),
          title: r.title,
          note: r.note,
          recurringId: r.id,
          rates: rates,
        );
        await setOccurrence(r, n + 1);
      });

  Future<void> setOccurrence(RecurringRule r, int n) =>
      (db.update(db.recurringRules)..where((x) => x.id.equals(r.id))).write(RecurringRulesCompanion(occurrence: Value(n)));

  /// What to remind about.
  Future<List<Upcoming>> upcoming(DateTime now) async {
    final ws = (await db.ledgerDao.watchWorkspace().first).id;
    final linked = await db.planningDao.watchDebtTransactions(ws).first;
    final circleMoves = await db.planningDao.watchCircleTransactions(ws).first;
    final zakatDue = AppSettings(await db.settingsDao.readSettings()).zakatDue;
    return upcomingItems(
      now: now,
      until: now.add(upcomingWindow),
      rules: await db.planningDao.watchRules(ws).first,
      debts: [for (final d in await db.planningDao.watchDebts(ws).first) DebtStatus(d, linked)],
      accounts: await db.ledgerDao.watchAccounts(ws).first,
      balances: await db.ledgerDao.watchBalances(ws).first,
      assets: await db.planningDao.watchAssets(ws).first,
      circles: [for (final c in await db.planningDao.watchCircles(ws).first) CircleStatus(c, circleMoves)],
      warranties: await db.planningDao.watchWarranties(ws).first,
      // Reminders never show an amount.
      zakat: zakatDue == null ? null : (date: zakatDue, amount: 0, currency: ''),
    );
  }

  /// A paused rule that is turned on again continues from [today]: what fell due
  /// in between is not charged.
  Future<void> saveRule(RecurringRulesCompanion row, {DateTime? today}) => db.transaction(() async {
        if (!row.id.present) {
          await db.into(db.recurringRules).insert(row);
          return;
        }
        final old = await (db.select(db.recurringRules)..where((r) => r.id.equals(row.id.value))).getSingle();
        var n = old.occurrence;
        if (!old.active && row.active.present && row.active.value) {
          final from = dayOf(today ?? DateTime.now());
          while (occurrenceDate(old.startDate, old.frequency, n).isBefore(from)) {
            n++;
          }
        }
        await (db.update(db.recurringRules)..where((r) => r.id.equals(old.id))).write(row.copyWith(occurrence: Value(n)));
      });

  /// Turns a detected repeat into a rule. It asks before each charge, because
  /// the real charge may also arrive by SMS or be typed in.
  Future<void> trackSuggestion(RecurringSuggestion s) => saveRule(RecurringRulesCompanion.insert(
        workspaceId: s.last.workspaceId,
        title: s.last.title,
        type: TxType.expense,
        amount: s.last.amount,
        currency: s.last.currency,
        accountId: s.last.accountId!,
        categoryId: Value(s.last.categoryId),
        frequency: s.frequency,
        startDate: s.next,
        autoPost: const Value(false),
        isSubscription: const Value(true),
      ));

  /// Creates a debt and, when [account] is given, the money movement that opened it.
  Future<void> addDebt(DebtsCompanion debt, {Account? account, required DateTime date, required Rates rates}) =>
      db.transaction(() async {
        final id = await db.into(db.debts).insert(debt);
        if (account == null) return;
        await _linked(
          ws: debt.workspaceId.value,
          debtId: id,
          type: debt.direction.value == DebtDirection.owedToMe ? TxType.debtOut : TxType.debtIn,
          amount: debt.principal.value,
          currency: debt.currency.value,
          account: account,
          title: debt.title.value,
          date: date,
          rates: rates,
        );
      });

  Future<void> payDebt(Debt d, int amount, {Account? account, int? categoryId, required DateTime date, required Rates rates}) =>
      _linked(
        ws: d.workspaceId,
        debtId: d.id,
        type: d.direction == DebtDirection.owedToMe
            ? TxType.debtIn
            : d.isInstallment
                ? TxType.expense
                : TxType.debtOut,
        amount: amount,
        currency: d.currency,
        account: account,
        categoryId: d.isInstallment ? categoryId : null,
        title: d.title,
        date: date,
        rates: rates,
      );

  /// Creates a gam'eya. One that already runs starts with [sharesPaid] and, if
  /// [received], the pot. Those happened before, so no balance changes.
  Future<void> addCircle(CirclesCompanion row, {int sharesPaid = 0, bool received = false, required Rates rates}) async {
    if (row.myTurn.value < 1 || row.myTurn.value > row.members.value) {
      throw RuleException('Your turn must be between 1 and ${row.members.value}.');
    }
    if (sharesPaid < 0 || sharesPaid > row.members.value) throw RuleException('Check how many shares you have paid.');
    await db.transaction(() async {
      final id = await db.into(db.circles).insert(row);
      final circle = await (db.select(db.circles)..where((c) => c.id.equals(id))).getSingle();
      for (var n = 0; n < sharesPaid; n++) {
        await moveCircle(circle, TxType.circleOut, circle.share, date: addMonths(circle.startDate, n), rates: rates);
      }
      if (received) {
        await moveCircle(circle, TxType.circleIn, circle.share * circle.members,
            date: addMonths(circle.startDate, circle.myTurn - 1), rates: rates);
      }
    });
  }

  /// A share paid or the pot received.
  Future<void> moveCircle(Circle c, TxType type, int amount, {Account? account, required DateTime date, required Rates rates}) =>
      _linked(
        ws: c.workspaceId,
        circleId: c.id,
        type: type,
        amount: amount,
        currency: c.currency,
        account: account,
        title: c.name,
        date: date,
        rates: rates,
      );

  /// Starts a season's goal over for its next year, with nothing saved.
  Future<void> restartSeason(Goal g, DateTime today) => db.transaction(() async {
        await (db.delete(db.goalContributions)..where((c) => c.goalId.equals(g.id))).go();
        await (db.update(db.goals)..where((x) => x.id.equals(g.id)))
            .write(GoalsCompanion(deadline: Value(nextSeason(g.season!, today))));
      });

  /// Records zakat as spending. [yearDone] moves the date to the next Islamic year.
  Future<void> payZakat(int ws, int amount, String currency, Account account,
          {required DateTime date, required bool yearDone, required DateTime? due, required Rates rates}) =>
      db.transaction(() async {
        await ledger.saveTxn(
            workspaceId: ws, type: TxType.expense, amount: amount, currency: currency, account: account,
            date: date, title: zakatTitle, rates: rates);
        if (yearDone) {
          final from = due ?? date;
          final next = DateTime(from.year, from.month, from.day + hijriYearDays);
          await db.settingsDao.put('zakatDue', next.toIso8601String());
        }
      });

  Future<void> _linked({
    required int ws,
    int? debtId,
    int? circleId,
    required TxType type,
    required int amount,
    required String currency,
    Account? account,
    int? categoryId,
    required String title,
    required DateTime date,
    required Rates rates,
  }) async {
    if (amount <= 0) throw RuleException('Enter an amount above zero.');
    await db.into(db.transactions).insert(TransactionsCompanion.insert(
          workspaceId: ws,
          type: type,
          amount: amount,
          currency: currency,
          accountId: Value(account?.id),
          accountAmount: account == null ? amount : LedgerRepository.inCurrencyOf(account, amount, currency, rates),
          categoryId: Value(categoryId),
          date: date,
          title: Value(title),
          debtId: Value(debtId),
          circleId: Value(circleId),
        ));
  }
}
