import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import 'ledger_repository.dart';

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

  /// Records occurrence [n] and advances the rule, atomically.
  Future<void> payOccurrence(RecurringRule r, int n, Rates rates, {DateTime? date}) => db.transaction(() async {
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

  Future<List<Upcoming>> upcomingEverywhere(DateTime now) async => [
        for (final w in await db.select(db.workspaces).get())
          ...upcomingItems(
            now: now,
            until: now.add(upcomingWindow),
            rules: await db.planningDao.watchRules(w.id).first,
            debts: await () async {
              final linked = await db.planningDao.watchDebtTransactions(w.id).first;
              return [for (final d in await db.planningDao.watchDebts(w.id).first) DebtStatus(d, linked)];
            }(),
            accounts: await db.ledgerDao.watchAccounts(w.id).first,
            balances: await db.ledgerDao.watchBalances(w.id).first,
            assets: await db.planningDao.watchAssets(w.id).first,
          ),
      ]..sort((a, b) => a.date.compareTo(b.date));

  Future<void> saveRule(RecurringRulesCompanion row) => row.id.present
      ? (db.update(db.recurringRules)..where((r) => r.id.equals(row.id.value))).write(row)
      : db.into(db.recurringRules).insert(row);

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

  Future<void> _linked({
    required int ws,
    required int debtId,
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
        ));
  }
}
