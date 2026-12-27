import 'package:drift/drift.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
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
  /// [n] was already dealt with, as on a double tap. An [amount] is for this
  /// time only.
  Future<void> payOccurrence(RecurringRule r, int n, Rates rates, {DateTime? date, int? amount}) => db.transaction(() async {
        final now = await (db.select(db.recurringRules)..where((x) => x.id.equals(r.id))).getSingle();
        if (now.occurrence != n) return;
        await ledger.saveTxn(
          workspaceId: r.workspaceId,
          type: r.type,
          amount: amount ?? r.amount,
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
      txns: await db.ledgerDao.watchTransactions(ws, TxFilter(from: DateTime(now.year, now.month, now.day - 35))).first,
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
        _checkFees(debt);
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

  static void _checkFees(DebtsCompanion row) {
    final fees = row.fees.present ? row.fees.value : 0;
    if (fees < 0 || fees > row.principal.value) {
      throw RuleException('The cash price must be between zero and the total.'.tr());
    }
  }

  Future<DebtStatus> _debtStatus(Debt d) async =>
      DebtStatus(d, await (db.select(db.transactions)..where((t) => t.debtId.equals(d.id))).get());

  Future<CircleStatus> _circleStatus(Circle c) async =>
      CircleStatus(c, await (db.select(db.transactions)..where((t) => t.circleId.equals(c.id))).get());

  /// Changes a debt. What was paid stays as it is, so its currency, direction
  /// and kind cannot change.
  Future<void> saveDebt(Debt old, {required String title, required int principal, required int installments,
          required DateTime? firstDue, required int fees, required String note}) =>
      db.transaction(() async {
        final row = DebtsCompanion(
            title: Value(title), principal: Value(principal), installments: Value(installments),
            firstDue: Value(firstDue), fees: Value(fees), note: Value(note));
        _checkFees(row);
        final linked = await (db.select(db.transactions)..where((t) => t.debtId.equals(old.id))).get();
        final status = DebtStatus(old, linked);
        if (principal < status.paid) {
          throw RuleException('{amount} is already paid, so the total cannot be less.'
              .tr({'amount': formatMoney(status.paid, old.currency)}));
        }
        if (principal != old.principal && linked.length > status.payments.length) {
          throw RuleException('This amount moved money in an account. Delete the debt and add it again to change it.'.tr());
        }
        await (db.update(db.debts)..where((d) => d.id.equals(old.id))).write(row);
      });

  /// Closes an installment plan with [amount], which may be less than what is
  /// left. The difference is let off, not spent.
  Future<void> payOffDebt(Debt d, int amount, {Account? account, int? categoryId, required DateTime date, required Rates rates}) =>
      db.transaction(() async {
        final left = (await _debtStatus(d)).remaining;
        if (!d.isInstallment || amount > left) throw _onlyLeft(left, d.currency);
        await payDebt(d, amount, account: account, categoryId: categoryId, date: date, rates: rates);
        if (amount == left) return;
        await _linked(
          ws: d.workspaceId,
          debtId: d.id,
          type: TxType.debtOut,
          amount: left - amount,
          currency: d.currency,
          title: '{name}: let off for paying early'.tr({'name': d.title}),
          date: date,
          rates: rates,
        );
      });

  static RuleException _onlyLeft(int left, String currency) =>
      RuleException('Only {amount} is left.'.tr({'amount': formatMoney(left, currency)}));

  /// Turns income or spending already in the list into a payment of [debt] or a
  /// share or pot of [circle]. The category stays, so [unlinkTxn] can undo it.
  Future<void> linkTxn(Txn txn, {Debt? debt, Circle? circle}) => db.transaction(() async {
        final t = await (db.select(db.transactions)..where((x) => x.id.equals(txn.id))).getSingle();
        final plain = (t.type.isExpense || t.type.isIncome) && t.debtId == null && t.circleId == null;
        final fits = debt == null || t.type.isIncome == (debt.direction == DebtDirection.owedToMe);
        if (!plain || !fits || t.currency != (debt?.currency ?? circle!.currency)) {
          throw RuleException('This transaction cannot be used here.'.tr());
        }
        final int left;
        final TxType type;
        if (debt != null) {
          left = (await _debtStatus(debt)).remaining;
          type = t.type.isIncome ? TxType.debtIn : debt.isInstallment ? TxType.expense : TxType.debtOut;
        } else {
          final c = await _circleStatus(circle!);
          left = c.total - (t.type.isIncome ? c.received : c.paid);
          type = t.type.isIncome ? TxType.circleIn : TxType.circleOut;
        }
        if (t.amount > left) throw _onlyLeft(left, t.currency);
        await (db.update(db.transactions)..where((x) => x.id.equals(t.id)))
            .write(TransactionsCompanion(type: Value(type), debtId: Value(debt?.id), circleId: Value(circle?.id)));
      });

  /// Makes a payment plain income or spending again.
  Future<void> unlinkTxn(Txn t) async {
    // Without an account it only exists for its debt or gam'eya.
    if (t.accountId == null) throw RuleException('This payment did not use an account, so it can only be deleted.'.tr());
    await db.transaction(() async {
      await ledger.dropDiscounts({t.id});
      await (db.update(db.transactions)..where((x) => x.id.equals(t.id))).write(TransactionsCompanion(
          type: Value(t.type.isOut ? TxType.expense : TxType.income),
          debtId: const Value(null),
          circleId: const Value(null)));
    });
  }

  /// Adds or changes an asset, and notes when its price was typed in.
  Future<int> saveAsset(AssetsCompanion row, {int? karat, required DateTime now}) => db.transaction(() async {
        final int id;
        var priced = true;
        if (row.id.present) {
          id = row.id.value;
          final old = await (db.select(db.assets)..where((a) => a.id.equals(id))).getSingle();
          priced = old.unitPrice != row.unitPrice.value;
          await (db.update(db.assets)..where((a) => a.id.equals(id))).write(row);
        } else {
          id = await db.into(db.assets).insert(row);
        }
        await db.settingsDao.put('karat.$id', '${karat ?? ''}');
        if (priced) await db.settingsDao.put('priced.$id', now.toIso8601String());
        return id;
      });

  /// Sets today's price of each asset in [prices] and, with [gold24], the gram
  /// of 24 karat gold that zakat uses.
  Future<void> updatePrices(Map<int, int> prices, {Map<int, int> karats = const {}, int? gold24, required DateTime now}) =>
      db.transaction(() async {
        for (final MapEntry(key: id, value: price) in prices.entries) {
          await (db.update(db.assets)..where((a) => a.id.equals(id))).write(AssetsCompanion(unitPrice: Value(price)));
          await db.settingsDao.put('priced.$id', now.toIso8601String());
        }
        for (final MapEntry(key: id, value: karat) in karats.entries) {
          await db.settingsDao.put('karat.$id', '$karat');
        }
        if (gold24 != null) await db.settingsDao.put('goldPrice', '$gold24');
      });

  /// Records [units] of [asset] bought or sold for [total] in its currency.
  /// Selling keeps the average cost. With an [account] the money moves too, as a
  /// transfer with one side: owning something else is not spending or income.
  Future<void> tradeAsset(Asset asset, {required bool buying, required double units, required int total,
          Account? account, required DateTime date, required Rates rates}) =>
      db.transaction(() async {
        final a = await (db.select(db.assets)..where((x) => x.id.equals(asset.id))).getSingle();
        if (units <= 0 || !units.isFinite) throw RuleException('Enter how many.'.tr());
        if (total <= 0) throw RuleException('Enter an amount above zero.'.tr());
        if (!buying && units > a.quantity) throw RuleException('You do not own that many.'.tr());
        // Rounded, so 0.1 + 0.2 is 0.3.
        final quantity = double.parse((buying ? a.quantity + units : a.quantity - units).toStringAsFixed(8));
        // A cost of zero means it is not known, unless there was nothing yet.
        final known = a.cost > 0 || a.quantity == 0;
        final cost = !known
            ? 0
            : buying
                ? a.cost + total
                : (a.cost * quantity / a.quantity).round();
        await (db.update(db.assets)..where((x) => x.id.equals(a.id)))
            .write(AssetsCompanion(quantity: Value(quantity), cost: Value(cost)));
        if (account == null) return;
        final moved = LedgerRepository.inCurrencyOf(account, total, a.currency, rates);
        await db.into(db.transactions).insert(TransactionsCompanion.insert(
              workspaceId: a.workspaceId,
              type: TxType.transfer,
              amount: total,
              currency: a.currency,
              accountId: Value(buying ? account.id : null),
              accountAmount: buying ? moved : total,
              toAccountId: Value(buying ? null : account.id),
              toAmount: Value(buying ? null : moved),
              date: date,
              title: Value((buying ? 'Bought: {name}' : 'Sold: {name}').tr({'name': a.name})),
            ));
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
  /// [potsReceived] pots. Those happened before, so no balance changes.
  /// [sharesPaid] counts months, each for all the shares held.
  Future<void> addCircle(CirclesCompanion row, {int sharesPaid = 0, int potsReceived = 0, required Rates rates}) async {
    if (row.myTurn.value < 1 || row.myTurn.value > row.members.value) {
      throw RuleException('Your turn must be between 1 and {n}.'.tr({'n': row.members.value}));
    }
    final seen = {row.myTurn.value};
    for (final t in row.extraTurns.present ? row.extraTurns.value.split(',') : const <String>[]) {
      final turn = int.tryParse(t.trim());
      if (t.trim().isNotEmpty && (turn == null || turn < 1 || turn > row.members.value || !seen.add(turn))) {
        throw RuleException('Your other turns must be different months between 1 and {n}.'.tr({'n': row.members.value}));
      }
    }
    if (sharesPaid < 0 || sharesPaid > row.members.value) throw RuleException('Check how many shares you have paid.'.tr());
    await db.transaction(() async {
      final id = await db.into(db.circles).insert(row);
      final circle = await (db.select(db.circles)..where((c) => c.id.equals(id))).getSingle();
      final CircleStatus(:monthly, :pot, :turns) = CircleStatus(circle, const []);
      if (potsReceived < 0 || potsReceived > turns.length) {
        throw RuleException('Check how many pots you have taken.'.tr());
      }
      for (var n = 0; n < sharesPaid; n++) {
        await moveCircle(circle, TxType.circleOut, monthly, date: addMonths(circle.startDate, n), rates: rates);
      }
      for (final turn in turns.take(potsReceived)) {
        await moveCircle(circle, TxType.circleIn, pot, date: addMonths(circle.startDate, turn - 1), rates: rates);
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
    if (amount <= 0) throw RuleException('Enter an amount above zero.'.tr());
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
