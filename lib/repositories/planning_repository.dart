import 'dart:convert';
import 'dart:math';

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
  /// was closed: repeats, installments on a card, and what certificates pay.
  /// Returns how many were posted.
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
    final accounts = {
      for (final a in await (db.select(db.accounts)..where((a) => a.archived.equals(false))).get()) a.id: a,
    };
    // One look at all of them: hardly any is due when the app opens. Those that are get read again.
    final plans = await (db.select(db.debts)..where((d) => d.cardId.isNotNull())).get();
    final payments = await (db.select(db.transactions)..where((t) => t.debtId.isIn(plans.map((d) => d.id)))).get();
    for (final d in plans) {
      if (DebtStatus(d, payments).nextDue?.isAfter(now) ?? true) continue;
      if (accounts[d.cardId] case final card?) posted += await _tryPost(() => _chargeCard(d, card, now, rates));
    }
    for (final a in await (db.select(db.assets)..where((a) => a.accountId.isNotNull() & a.quantity.isBiggerThanValue(0))).get()) {
      if (!isMatured(a, now) && payoutDates(a, until: DateTime(now.year, now.month, now.day + 1)).isEmpty) continue;
      if (accounts[a.accountId] case final to?) posted += await _tryPost(() => _payCertificate(a.id, to, now, rates));
    }
    return posted;
  }

  /// All of one item or, with a rate missing, nothing: it is tried again next time.
  Future<int> _tryPost(Future<int> Function() post) async {
    try {
      return await db.transaction(post);
    } on RuleException {
      return 0;
    }
  }

  Future<int?> _categoryWith(String icon, {required bool income}) async {
    final all = await (db.select(db.categories)..where((c) => c.icon.equals(icon) & c.isIncome.equals(income))).get();
    return all.firstOrNull?.id;
  }

  /// Installments that fell due go on the card, each on its date.
  Future<int> _chargeCard(Debt d, Account card, DateTime now, Rates rates) async {
    var posted = 0;
    for (;; posted++) {
      final status = await _debtStatus(d);
      final due = status.nextDue;
      if (due == null || due.isAfter(now)) return posted;
      await payDebt(d, status.nextAmount,
          account: card, categoryId: await _categoryWith('installment', income: false), date: due, rates: rates);
    }
  }

  /// Interest that fell due is income. At maturity the money itself comes back.
  Future<int> _payCertificate(int id, Account to, DateTime now, Rates rates) async {
    // Read again: another run may have paid it since.
    final a = await (db.select(db.assets)..where((x) => x.id.equals(id))).getSingle();
    if (a.quantity <= 0) return 0;
    final title = '{name} interest'.tr({'name': a.name});
    final last = await db.ledgerDao.lastWithTitle(a.workspaceId, title);
    final category = last?.categoryId ?? await _categoryWith('income', income: true) ?? await _categoryWith('other', income: true);
    var posted = 0;
    for (final date in payoutDates(a, until: DateTime(now.year, now.month, now.day + 1))) {
      await ledger.saveTxn(
          workspaceId: a.workspaceId, type: TxType.income, amount: certificatePayout(a), currency: a.currency,
          account: to, categoryId: category, date: date, title: title, rates: rates);
      posted++;
    }
    await (db.update(db.assets)..where((x) => x.id.equals(id))).write(AssetsCompanion(payouts: Value(a.payouts + posted)));
    if (!isMatured(a, now)) return posted;
    await tradeAsset(a, buying: false, units: a.quantity, total: assetValue(a), account: to, date: a.maturity!, rates: rates);
    return posted + 1;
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

  /// If the transaction [id] from a bank message pays a bill the user follows, the
  /// bill is not waited for any more.
  Future<void> settleBill(int id) async {
    final t = await (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle();
    final rule = ruleOf(t, await db.select(db.recurringRules).get(),
        links: AppSettings(await db.settingsDao.readSettings()).repeatLinks);
    if (rule == null) return;
    await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(TransactionsCompanion(recurringId: Value(rule.id)));
    await setOccurrence(rule, rule.occurrence + 1);
  }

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

  /// The payments found as [s] are of [rule], which has another name. Those recorded are put
  /// under it, and the next ones tick it off.
  Future<void> linkSuggestion(RecurringSuggestion s, RecurringRule rule) => db.transaction(() async {
        final links = AppSettings(await db.settingsDao.readSettings()).repeatLinks;
        await db.settingsDao.put('repeatLinks', jsonEncode({...links, s.key: rule.id}));
        final past = await (db.select(db.transactions)
              ..where((t) => t.workspaceId.equals(s.last.workspaceId) & t.type.equalsValue(TxType.expense) &
                  t.currency.equals(s.last.currency) & t.recurringId.isNull() & t.debtId.isNull()))
            .get();
        final ids = [for (final t in past) if (repeatKey(t.title) == s.key) t.id];
        await (db.update(db.transactions)..where((t) => t.id.isIn(ids))).write(TransactionsCompanion(recurringId: Value(rule.id)));
        var n = rule.occurrence;
        final paid = s.last.date.add(Duration(days: paidWithin(rule.frequency)));
        while (!occurrenceDate(rule.startDate, rule.frequency, n).isAfter(paid)) {
          n++;
        }
        // On another day of the month than the bill says: from now on the bill is due when it is paid.
        final next = occurrenceDate(s.last.date, rule.frequency, 1);
        final moved = daysBetween(occurrenceDate(rule.startDate, rule.frequency, n), next).abs() > paidWithin(rule.frequency);
        final near = s.last.amount * 2 >= rule.amount && s.last.amount <= rule.amount * 2;
        await (db.update(db.recurringRules)..where((r) => r.id.equals(rule.id))).write(RecurringRulesCompanion(
          startDate: moved ? Value(s.last.date) : const Value.absent(),
          occurrence: Value(moved ? 1 : n),
          // Added by Mint and by the bank message too, it would count twice.
          autoPost: const Value(false),
          // One far from what is paid would never be recognised.
          amount: near ? const Value.absent() : Value(s.last.amount),
        ));
      });

  /// Never suggests it again.
  Future<void> declineSuggestion(RecurringSuggestion s) => db.transaction(() async {
        final row = await (db.select(db.settings)..where((x) => x.key.equals('notRepeats'))).getSingleOrNull();
        await db.settingsDao.put('notRepeats', jsonEncode([...{...?(jsonDecode(row?.value ?? 'null') as List?), s.key}]));
      });

  /// Creates a debt and, when [account] is given, the money movement that opened it.
  /// [replaces]: purchases on the card that the installments stand for. They are
  /// deleted, or the same money would count twice.
  /// [inBalance]: the card's balance already has the whole purchase in it.
  Future<void> addDebt(DebtsCompanion debt, {Account? account, Set<int> replaces = const {}, bool inBalance = false, required DateTime date, required Rates rates}) =>
      db.transaction(() async {
        _checkFees(debt);
        _checkSchedule(debt);
        final id = await db.into(db.debts).insert(debt);
        if (debt.cardId.present && debt.cardId.value != null) await _putOnCard(id, replaces, inBalance, date, rates);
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

  /// From here on each installment goes on the card by itself. Those due before
  /// [today] were charged already, so they count as paid and move no balance.
  Future<void> _putOnCard(int debtId, Set<int> replaces, bool inBalance, DateTime today, Rates rates) async {
    final d = await (db.select(db.debts)..where((x) => x.id.equals(debtId))).getSingle();
    if (replaces.isNotEmpty) {
      final old = await (db.select(db.transactions)..where((t) => t.id.isIn(replaces))).get();
      final parts = await (db.select(db.txnParts)..where((p) => p.txnId.isIn(replaces))).get();
      final tags = await (db.select(db.txnTags)..where((p) => p.txnId.isIn(replaces))).get();
      final photos = {for (final p in await (db.select(db.txnPhotos)..where((p) => p.txnId.isIn(replaces))).get()) p.txnId: p.jpeg};
      await (db.update(db.debts)..where((x) => x.id.equals(debtId))).write(DebtsCompanion(replaced: Value(jsonEncode([
        for (final t in old)
          {
            ...t.toJson(),
            'parts': [for (final p in parts) if (p.txnId == t.id) [p.categoryId, p.amount]],
            'tags': [for (final g in tags) if (g.txnId == t.id) g.tagId],
            'photo': photos[t.id],
          },
      ]))));
    }
    await ledger.deleteTxns(replaces);
    final category = await _categoryWith('installment', income: false);
    while (true) {
      final status = await _debtStatus(d);
      final due = status.nextDue;
      if (due == null || !due.isBefore(dayOf(today))) {
        if (inBalance && replaces.isEmpty && !status.isSettled) {
          // Each installment brings its part back when it is charged.
          final card = await db.ledgerDao.account(d.cardId!);
          final left = LedgerRepository.inCurrencyOf(card, status.remaining, d.currency, rates);
          await ledger.moveOpening(card, left);
          await (db.update(db.debts)..where((x) => x.id.equals(debtId))).write(DebtsCompanion(corrected: Value(left)));
        }
        return;
      }
      await payDebt(d, status.nextAmount, categoryId: category, date: due, rates: rates);
    }
  }

  /// Takes back [amount] of what [d] took off its card's debt.
  Future<void> _uncorrect(Debt d, int amount) async {
    if (amount == 0 || d.cardId == null) return;
    await ledger.moveOpening(await db.ledgerDao.account(d.cardId!), -amount);
    await (db.update(db.debts)..where((x) => x.id.equals(d.id))).write(DebtsCompanion(corrected: Value(d.corrected - amount)));
  }

  /// Deletes a debt with its payments, and leaves its card as it was before.
  Future<void> deleteDebt(int id) => db.transaction(() async {
        final d = await (db.select(db.debts)..where((x) => x.id.equals(id))).getSingle();
        await _uncorrect(d, d.corrected);
        await (db.delete(db.debts)..where((x) => x.id.equals(id))).go();
        if (d.replaced.isEmpty) return;
        final accounts = {for (final a in await db.select(db.accounts).get()) a.id};
        final categories = {for (final c in await db.select(db.categories).get()) c.id};
        final tags = {for (final g in await db.select(db.tags).get()) g.id};
        for (final Map row in jsonDecode(d.replaced) as List) {
          final t = Txn.fromJson(row.cast<String, dynamic>());
          if (!accounts.contains(t.accountId)) continue;
          final txn = await db.into(db.transactions).insert(t.toCompanion(false).copyWith(
              id: const Value.absent(),
              // What it was linked to may be gone.
              categoryId: Value(categories.contains(t.categoryId) ? t.categoryId : null),
              debtId: const Value(null), circleId: const Value(null), recurringId: const Value(null)));
          for (final [category as int?, amount as int] in row['parts'] as List) {
            await db.into(db.txnParts).insert(
                TxnPartsCompanion.insert(txnId: txn, categoryId: Value(categories.contains(category) ? category : null), amount: amount));
          }
          for (final tag in row['tags'] as List) {
            if (tags.contains(tag)) await db.into(db.txnTags).insert(TxnTagsCompanion.insert(txnId: txn, tagId: tag as int));
          }
          if (row['photo'] case final String jpeg) await db.into(db.txnPhotos).insert(TxnPhotosCompanion.insert(txnId: Value(txn), jpeg: jpeg));
        }
      });

  static void _checkSchedule(DebtsCompanion row) {
    if (!row.schedule.present || row.schedule.value.isEmpty) return;
    final plan = readSchedule(row.schedule.value);
    if (plan.any((p) => p.amount <= 0)) throw RuleException('Enter an amount above zero.'.tr());
    for (final (i, p) in plan.indexed.skip(1)) {
      if (p.due!.isBefore(plan[i - 1].due!)) throw RuleException('Put the payments in the order of their dates.'.tr());
    }
    // The form fills these from the plan.
    assert(plan.length == row.installments.value && plan.first.due == row.firstDue.value);
    assert(plan.fold(0, (s, p) => s + p.amount) == row.principal.value);
  }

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
          required DateTime? firstDue, required int fees, required String note,
          Frequency frequency = Frequency.monthly, String schedule = '',
          int? cardId, Set<int> replaces = const {}, bool inBalance = false, DateTime? today, Rates? rates}) =>
      db.transaction(() async {
        final row = DebtsCompanion(
            title: Value(title), principal: Value(principal), installments: Value(installments),
            firstDue: Value(firstDue), fees: Value(fees), note: Value(note), cardId: Value(cardId),
            frequency: Value(frequency), schedule: Value(schedule));
        _checkFees(row);
        _checkSchedule(row);
        final linked = await (db.select(db.transactions)..where((t) => t.debtId.equals(old.id))).get();
        final status = DebtStatus(old, linked);
        if (principal < status.paid) {
          throw RuleException('{amount} is already paid, so the total cannot be less.'
              .tr({'amount': formatMoney(status.paid, old.currency)}));
        }
        if (principal != old.principal && linked.length > status.payments.length) {
          throw RuleException('This amount moved money in an account. Delete the debt and add it again to change it.'.tr());
        }
        if (old.corrected != 0) {
          final moved = old.cardId != cardId;
          // In proportion, because the card may be in another currency.
          final part = old.corrected / old.principal;
          await _uncorrect(old, ((moved ? status.remaining : old.principal - principal) * part).round());
          // shortcut: deleting the plan later no longer mends the old card for what it already charged, revisit if asked.
          if (moved) await (db.update(db.debts)..where((d) => d.id.equals(old.id))).write(const DebtsCompanion(corrected: Value(0)));
        }
        await (db.update(db.debts)..where((d) => d.id.equals(old.id))).write(row);
        if (cardId != null && old.cardId == null) {
          await _putOnCard(old.id, replaces, inBalance, today ?? DateTime.now(), rates ?? Rates(old.currency, const {}));
        }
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
        if (!plain || !fits || await ledger.hasRefund(t.id) || t.currency != (debt?.currency ?? circle!.currency)) {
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

  /// Adds or changes an asset, and notes when its price was typed in. With
  /// [paidFrom], a new one takes its cost, or else its value, out of that account.
  /// An [automatic] price came from the internet and will follow it.
  Future<int> saveAsset(AssetsCompanion row,
          {int? karat, bool automatic = false, Account? paidFrom, DateTime? paidOn, Rates? rates, required DateTime now}) => db.transaction(() async {
        final int id;
        var priced = true;
        final old = row.id.present
            ? await (db.select(db.assets)..where((a) => a.id.equals(row.id.value))).getSingle()
            : null;
        if (old != null) {
          id = old.id;
          priced = old.unitPrice != row.unitPrice.value;
          await (db.update(db.assets)..where((a) => a.id.equals(id))).write(row);
        } else {
          id = await db.into(db.assets).insert(row);
        }
        final a = await (db.select(db.assets)..where((x) => x.id.equals(id))).getSingle();
        final again = old?.accountId != null;
        // Its money may be in the balance already, so the user says where it went.
        if (!again && a.accountId != null && isMatured(a, now) && a.maturity!.isBefore(dayOf(now))) {
          await (db.update(db.assets)..where((x) => x.id.equals(id))).write(const AssetsCompanion(accountId: Value(null)));
        }
        if (a.kind == AssetKind.certificate && (!again || a.start != old!.start || a.payout != old.payout)) {
          // Interest from before Mint kept track is in the balance already. With
          // a changed plan, today's may be too.
          final passed =
              payoutDates(a.copyWith(payouts: 0), until: DateTime(now.year, now.month, now.day + (again ? 1 : 0))).length;
          final same = old != null && a.start == old.start && a.payout == old.payout;
          await (db.update(db.assets)..where((x) => x.id.equals(id)))
              .write(AssetsCompanion(payouts: Value(same ? max(old.payouts, passed) : passed)));
        }
        if (old == null && paidFrom != null) {
          await _moveForAsset(a, paidFrom, a.cost > 0 ? a.cost : assetValue(a), buying: true, date: paidOn ?? now, rates: rates!);
        }
        if (old == null && a.quantity > 0) {
          final earlier = paidOn != null && paidOn.isBefore(dayOf(now));
          final paid = earlier && a.cost > 0 ? (a.cost / a.quantity).round() : a.unitPrice;
          await _point(id, now: earlier ? paidOn : now, units: a.quantity, total: a.cost, price: paid);
          if (paid != a.unitPrice) await _point(id, now: now);
        } else {
          final corrected = old != null && a.quantity > 0 && await _correctPurchase(old, a);
          if (old == null || priced || old.quantity != a.quantity && !corrected) await _point(id, now: now);
        }
        await db.settingsDao.put('karat.$id', '${karat ?? ''}');
        if (priced) await db.settingsDao.put('priced.$id', now.toIso8601String());
        if (priced || automatic) await db.settingsDao.put('typed.$id', '${!automatic}');
        return id;
      });

  /// While the first purchase is all there is, a new quantity or cost corrects
  /// it. Later ones are recorded as purchases of their own.
  Future<bool> _correctPurchase(Asset old, Asset a) async {
    if (old.quantity == a.quantity && old.cost == a.cost) return false;
    final points = db.update(db.assetPoints)..where((p) => p.assetId.equals(a.id));
    final trades = await (db.select(db.assetPoints)..where((p) => p.assetId.equals(a.id) & p.units.equals(0).not())).get();
    if (trades.length != 1 || trades.single.units != old.quantity || trades.single.total != old.cost) return false;
    await points.write(AssetPointsCompanion(quantity: Value(a.quantity)));
    await (db.update(db.assetPoints)..where((p) => p.id.equals(trades.single.id)))
        .write(AssetPointsCompanion(units: Value(a.quantity), total: Value(a.cost)));
    return true;
  }

  /// Sets today's price of each asset in [prices] and, with [gold24], the gram
  /// of 24 karat gold that zakat uses. [typed] says which are the user's own, as
  /// in [AppSettings.typed]. An [automatic] price takes the place of an earlier one that day.
  Future<void> updatePrices(Map<int, int> prices,
          {Map<int, int> karats = const {}, int? gold24, Map<String, bool?> typed = const {}, bool automatic = false,
          required DateTime now}) =>
      db.transaction(() async {
        for (final MapEntry(key: id, value: price) in prices.entries) {
          final changed = await (db.update(db.assets)..where((a) => a.id.equals(id) & a.unitPrice.equals(price).not()))
              .write(AssetsCompanion(unitPrice: Value(price)));
          if (changed > 0 && !(automatic && await _replacePoint(id, price, now))) await _point(id, now: now);
          await db.settingsDao.put('priced.$id', now.toIso8601String());
          // A yearly change goes on from the value the user gave.
          await (db.update(db.assets)
                ..where((a) => a.id.equals(id) & a.rate.isNotNull() & a.kind.equalsValue(AssetKind.certificate).not()))
              .write(AssetsCompanion(start: Value(dayOf(now))));
        }
        for (final MapEntry(key: id, value: karat) in karats.entries) {
          await db.settingsDao.put('karat.$id', '$karat');
        }
        if (gold24 != null) await db.settingsDao.put('goldPrice', '$gold24');
        for (final MapEntry(key: what, value: own) in typed.entries) {
          if (own != null) await db.settingsDao.put('typed.$what', '$own');
        }
      });

  /// Moves each home and car with a yearly change to its value on the day of [now],
  /// with a point for each day since the last time.
  Future<void> growAssets(DateTime now) => db.transaction(() async {
        final today = dayOf(now);
        for (final a in await (db.select(db.assets)
              ..where((a) => a.rate.isNotNull() & a.start.isSmallerThanValue(today) & a.quantity.isBiggerThanValue(0)))
            .get()) {
          if (a.kind.yearly == null) continue;
          var price = a.unitPrice;
          final points = <AssetPointsCompanion>[];
          for (var i = 1; i <= daysBetween(a.start!, today); i++) {
            final next = (a.unitPrice * pow(1 + a.rate! / 100, i / 365)).round();
            if (next == price) continue;
            price = next;
            points.add(AssetPointsCompanion.insert(
                assetId: a.id, date: DateTime(a.start!.year, a.start!.month, a.start!.day + i), quantity: a.quantity, unitPrice: price));
          }
          // Too little to show: the days add up until it does.
          if (points.isEmpty) continue;
          await db.batch((b) => b.insertAll(db.assetPoints, points));
          await (db.update(db.assets)..where((x) => x.id.equals(a.id))).write(AssetsCompanion(unitPrice: Value(price), start: Value(today)));
        }
      });

  /// Changes the last point when it is only a price from the day of [now]. False when it is not.
  Future<bool> _replacePoint(int id, int price, DateTime now) async {
    final last = await (db.select(db.assetPoints)
          ..where((p) => p.assetId.equals(id))
          ..orderBy([(p) => OrderingTerm.desc(p.date), (p) => OrderingTerm.desc(p.id)])
          ..limit(1))
        .getSingleOrNull();
    if (last == null || last.units != 0 || dayOf(last.date) != dayOf(now)) return false;
    await (db.update(db.assetPoints)..where((p) => p.id.equals(last.id))).write(AssetPointsCompanion(unitPrice: Value(price)));
    return true;
  }

  /// Notes what the asset is on the day of [now], for its history. A purchase or
  /// sale from before other points takes its place among them, so they held more or less too.
  Future<void> _point(int id, {required DateTime now, double units = 0, int total = 0, int? price}) async {
    final a = await (db.select(db.assets)..where((x) => x.id.equals(id))).getSingle();
    final points = await (db.select(db.assetPoints)
          ..where((p) => p.assetId.equals(id))
          ..orderBy([(p) => OrderingTerm(expression: p.date), (p) => OrderingTerm(expression: p.id)]))
        .get();
    final before = points.where((p) => !dayOf(p.date).isAfter(now)).lastOrNull;
    final later = points.where((p) => dayOf(p.date).isAfter(now)).toList();
    double held(double n) => max(0, double.parse(n.toStringAsFixed(8)));
    var quantity = a.quantity, each = price ?? a.unitPrice;
    if (units != 0 && later.isNotEmpty) {
      final next = later.first;
      quantity = held(units + (before?.quantity ?? (units > 0 || next.units < 0 ? next.quantity - next.units : next.quantity)));
      each = before?.unitPrice ?? (total / units.abs()).round();
      for (final p in later) {
        await (db.update(db.assetPoints)..where((x) => x.id.equals(p.id)))
            .write(AssetPointsCompanion(quantity: Value(held(p.quantity + units))));
      }
    }
    // On the same day, what was entered last comes last.
    final date = before != null && before.date.isAfter(now) ? before.date : now;
    await db.into(db.assetPoints).insert(AssetPointsCompanion.insert(
        assetId: id, date: date, quantity: quantity, unitPrice: each, units: Value(units), total: Value(total)));
  }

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
        await _point(a.id, now: date, units: buying ? units : -units, total: total);
        if (account != null) await _moveForAsset(a, account, total, buying: buying, date: date, rates: rates);
      });

  Future<void> _moveForAsset(Asset a, Account account, int total,
      {required bool buying, required DateTime date, required Rates rates}) async {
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
          title: Value((buying
                  ? 'Bought: {name}'
                  : a.kind == AssetKind.certificate
                      ? 'Money back: {name}'
                      : 'Sold: {name}')
              .tr({'name': a.name})),
        ));
  }

  /// Turns an account that stands for something owned, such as a flat, into an
  /// asset worth its balance. Its transactions stay, without the account.
  Future<int> accountToAsset(Account account, AssetKind kind, {required DateTime now}) => db.transaction(() async {
        await ledger.checkNotFed(account.id);
        final rules = await (db.select(db.recurringRules)
              ..where((r) => r.accountId.equals(account.id) | r.toAccountId.equals(account.id)))
            .get();
        if (rules.isNotEmpty) {
          throw RuleException('{name} uses this account. Change or delete that bill first.'.tr({'name': rules.first.title}));
        }
        final balance = (await db.ledgerDao.watchBalances(account.workspaceId).first)[account.id] ?? 0;
        if (balance <= 0) throw RuleException('Only an account with a balance above zero can move.'.tr());
        final id = await saveAsset(
            AssetsCompanion.insert(
                workspaceId: account.workspaceId, name: account.name, kind: kind, quantity: 1, unitPrice: balance,
                currency: account.currency),
            now: now);
        await (db.update(db.transactions)..where((t) => t.accountId.equals(account.id)))
            .write(const TransactionsCompanion(accountId: Value(null)));
        await (db.update(db.transactions)..where((t) => t.toAccountId.equals(account.id)))
            .write(const TransactionsCompanion(toAccountId: Value(null), toAmount: Value(null)));
        await (db.delete(db.accounts)..where((a) => a.id.equals(account.id))).go();
        return id;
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
    _checkTurns(row);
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

  static void _checkTurns(CirclesCompanion row) {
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
  }

  /// Changes a gam'eya. What was paid and received stays, so what is due each
  /// month can only change while nothing is recorded.
  Future<void> saveCircle(Circle old, CirclesCompanion row) => db.transaction(() async {
        _checkTurns(row);
        final before = await _circleStatus(old);
        final after = CircleStatus(
            old.copyWith(share: row.share.value, members: row.members.value, myTurn: row.myTurn.value, extraTurns: row.extraTurns.value),
            before.moves);
        if (before.moves.isNotEmpty && (after.monthly != before.monthly || row.currency.present && row.currency.value != old.currency)) {
          throw RuleException('You already recorded payments, so what you pay each month cannot change.'.tr());
        }
        if (after.total < max(before.paid, before.received) || before.received > 0 && after.pot != before.pot) {
          throw RuleException('This does not fit what is already paid or received.'.tr());
        }
        await (db.update(db.circles)..where((c) => c.id.equals(old.id))).write(row);
      });

  /// Adds or changes a goal and what counts toward it.
  Future<int> saveGoal(GoalsCompanion row, {Set<int> assets = const {}, Set<int> circles = const {}}) => db.transaction(() async {
        // [GoalSources] has the asset too now.
        final goal = row.copyWith(assetId: const Value(null));
        final int id;
        if (row.id.present) {
          id = row.id.value;
          await (db.update(db.goals)..where((g) => g.id.equals(id))).write(goal);
          await (db.delete(db.goalSources)..where((s) => s.goalId.equals(id))).go();
        } else {
          id = await db.into(db.goals).insert(goal);
        }
        for (final a in assets) {
          await db.into(db.goalSources).insert(GoalSourcesCompanion.insert(goalId: id, assetId: Value(a)));
        }
        for (final c in circles) {
          await db.into(db.goalSources).insert(GoalSourcesCompanion.insert(goalId: id, circleId: Value(c)));
        }
        return id;
      });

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
        final id = await ledger.saveTxn(
            workspaceId: ws, type: TxType.expense, amount: amount, currency: currency, account: account,
            date: date, title: zakatTitle, rates: rates);
        // Paid in parts: these are off what is still due this year.
        final paid = AppSettings(await db.settingsDao.readSettings()).zakatPaid;
        await db.settingsDao.put('zakatPaid', yearDone ? '' : {...paid, id}.join(','));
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
    final moved = account == null ? amount : LedgerRepository.inCurrencyOf(account, amount, currency, rates);
    await db.into(db.transactions).insert(TransactionsCompanion.insert(
          workspaceId: ws,
          type: type,
          amount: amount,
          currency: currency,
          accountId: Value(account?.id),
          accountAmount: moved,
          baseRate: LedgerRepository.baseRate(account, amount, moved, currency, rates),
          categoryId: Value(categoryId),
          date: date,
          title: Value(title),
          debtId: Value(debtId),
          circleId: Value(circleId),
        ));
  }
}
