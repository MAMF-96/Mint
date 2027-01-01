import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/brands.dart';
import '../models/home_card.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../services/capture.dart';
import '../services/text_parser.dart';
import 'settings_repository.dart';

/// A rule was broken. [message] is shown to the user as is.
class RuleException implements Exception {
  RuleException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LedgerRepository {
  LedgerRepository(this.db);
  final MintDatabase db;

  /// [amount] in [account]'s currency, or an error naming the missing rate.
  static int inCurrencyOf(Account account, int amount, String currency, Rates rates) =>
      rates.convert(amount, currency, account.currency) ??
      (throw RuleException('Set the {from} to {to} exchange rate in Settings first.'.tr({'from': currency, 'to': account.currency})));

  /// Inserts when [id] is null, otherwise replaces the row. Amounts for the
  /// accounts are converted at today's rate unless given.
  ///
  /// [parts] go to other categories than [categoryId], which gets what is left.
  /// Those and [tags] stay as they were when null.
  /// The value for [Transactions.baseRate]: known when the account that paid is in the base currency.
  static Value<double?> baseRate(Account? account, int amount, int moved, String currency, Rates rates) =>
      currency != rates.base && account?.currency == rates.base ? Value(moved / amount) : const Value.absent();

  Future<int> saveTxn({
    int? id,
    required int workspaceId,
    required TxType type,
    required int amount,
    required String currency,
    required Account? account,
    int? accountAmount,
    Account? toAccount,
    int? toAmount,
    int? categoryId,
    required DateTime date,
    String title = '',
    String note = '',
    int? recurringId,
    bool? uncounted,
    List<({int? categoryId, int amount})>? parts,
    Set<int>? tags,
    required Rates rates,
  }) async {
    if (amount <= 0) throw RuleException('Enter an amount above zero.'.tr());
    if (type == TxType.transfer) {
      if (toAccount == null) throw RuleException('Choose the account to transfer to.'.tr());
      if (toAccount.id == account?.id) throw RuleException('Choose two different accounts.'.tr());
    }
    final moved = accountAmount ?? (account == null ? amount : inCurrencyOf(account, amount, currency, rates));
    final row = TransactionsCompanion(
      workspaceId: Value(workspaceId),
      type: Value(type),
      amount: Value(amount),
      currency: Value(currency),
      accountId: Value(account?.id),
      accountAmount: Value(moved),
      baseRate: baseRate(account, amount, moved, currency, rates),
      toAccountId: Value(type == TxType.transfer ? toAccount!.id : null),
      toAmount: Value(
          type == TxType.transfer ? toAmount ?? inCurrencyOf(toAccount!, amount, currency, rates) : null),
      categoryId: Value(type.isExpense || type.isIncome ? categoryId : null),
      date: Value(date),
      title: Value(title.trim()),
      note: Value(note.trim()),
      recurringId: recurringId == null ? const Value.absent() : Value(recurringId),
      uncounted: uncounted == null ? const Value.absent() : Value(uncounted),
    );
    return db.transaction(() async {
      if (id == null) {
        final added = await db.into(db.transactions).insert(row);
        await _setParts(added, amount, parts ?? const []);
        await _setTags(added, tags ?? const {});
        return added;
      }
      final links = await _refundsOf(id);
      final old = await (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle();
      if (links.isNotEmpty) {
        final linked = links.fold(0, (s, r) => s + r.amount);
        if (type != old.type || currency != old.currency || amount < linked) {
          throw RuleException('{amount} of this is linked to a refund. Remove the link first.'
              .tr({'amount': formatMoney(linked, old.currency)}));
        }
      }
      final fee = await instapayFeeWith(old);
      // Its old value stays, unless it is in another currency now.
      final keeps = !row.baseRate.present && currency == old.currency;
      await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(keeps ? row : row.copyWith(baseRate: Value(row.baseRate.present ? row.baseRate.value : null)));
      await _setParts(id, amount, !type.isExpense && !type.isIncome ? const [] : parts ?? await _partsOf(id));
      if (tags != null) await _setTags(id, tags);
      if (row.categoryId.value != old.categoryId) await learnCategory(title, row.categoryId.value);
      if (fee != null) {
        final to = type == TxType.transfer ? toAccount : null;
        final elsewhere = old.accountId != account?.id || old.toAccountId != to?.id;
        account == null || !type.isOut || elsewhere && !instapayCharges(account, to)
            ? await deleteTxn(fee)
            // One the user typed stays as it is.
            : await moveInstapayFee(fee, fee.amount == instapayFee(old.amount) ? instapayFee(amount) : fee.amount, account, date, rates);
      }
      return id;
    });
  }

  Future<List<({int? categoryId, int amount})>> _partsOf(int txn) async => [
        for (final p in await (db.select(db.txnParts)..where((p) => p.txnId.equals(txn))).get())
          (categoryId: p.categoryId, amount: p.amount),
      ];

  Future<void> _setParts(int txn, int amount, List<({int? categoryId, int amount})> parts) async {
    if (parts.any((p) => p.amount <= 0)) throw RuleException('Enter an amount above zero.'.tr());
    if (parts.fold(0, (s, p) => s + p.amount) >= amount && parts.isNotEmpty) {
      throw RuleException('The other categories must add up to less than the whole amount.'.tr());
    }
    await (db.delete(db.txnParts)..where((p) => p.txnId.equals(txn))).go();
    for (final p in parts) {
      await db.into(db.txnParts).insert(TxnPartsCompanion.insert(txnId: txn, categoryId: Value(p.categoryId), amount: p.amount));
    }
  }

  Future<void> _setTags(int txn, Set<int> tags) async {
    await (db.delete(db.txnTags)..where((t) => t.txnId.equals(txn))).go();
    for (final tag in tags) {
      await db.into(db.txnTags).insert(TxnTagsCompanion.insert(txnId: txn, tagId: tag));
    }
  }

  /// The id of the tag [name], which is added if there is none yet.
  Future<int> tag(int ws, String name) async {
    final text = name.trim();
    if (text.isEmpty) throw RuleException('Enter a name.'.tr());
    final all = await db.ledgerDao.watchTags(ws).first;
    return all.where((t) => t.name.toLowerCase() == text.toLowerCase()).firstOrNull?.id ??
        await db.into(db.tags).insert(TagsCompanion.insert(workspaceId: ws, name: text));
  }

  Future<int> renameTag(Tag tag, String name) async {
    final all = await db.ledgerDao.watchTags(tag.workspaceId).first;
    if (all.any((t) => t.id != tag.id && t.name.toLowerCase() == name.trim().toLowerCase())) {
      throw RuleException('There is a tag with this name.'.tr());
    }
    await (db.update(db.tags)..where((t) => t.id.equals(tag.id))).write(TagsCompanion(name: Value(name.trim())));
    return tag.id;
  }

  Future<void> deleteTag(Tag tag) => (db.delete(db.tags)..where((t) => t.id.equals(tag.id))).go();

  /// Adds [t] once more, dated now, with its parts and tags but not its refunds, photo or repeat.
  Future<int> addAgain(Txn t, Rates rates) async => saveTxn(
        workspaceId: t.workspaceId, type: t.type, amount: t.amount, currency: t.currency,
        account: t.accountId == null ? null : await db.ledgerDao.account(t.accountId!),
        toAccount: t.toAccountId == null ? null : await db.ledgerDao.account(t.toAccountId!),
        categoryId: t.categoryId, date: DateTime.now(), title: t.title, note: t.note, uncounted: t.uncounted,
        parts: await _partsOf(t.id),
        tags: {for (final x in await (db.select(db.txnTags)..where((x) => x.txnId.equals(t.id))).get()) x.tagId},
        rates: rates);

  /// Adds the row, or changes the one with its id. The first one puts the shortcuts on Home.
  Future<void> saveTemplate(TemplatesCompanion row) => db.transaction(() async {
        if (row.id.present) {
          await (db.update(db.templates)..where((t) => t.id.equals(row.id.value))).write(row);
          return;
        }
        if ((await db.select(db.templates).get()).isEmpty) {
          // Not readSettings(): waiting for its stream in here held up the save.
          final cards = AppSettings({for (final s in await db.select(db.settings).get()) s.key: s.value}).homeCards;
          if (!cards.contains(HomeCard.shortcuts)) {
            await db.settingsDao.put('homeCards', [HomeCard.shortcuts, ...cards].map((c) => c.name).join(','));
          }
        }
        await db.into(db.templates).insert(row);
      });

  Future<void> deleteTemplate(int id) => (db.delete(db.templates)..where((t) => t.id.equals(id))).go();

  /// Adds the transaction of [t] dated now and returns its id. Null when an
  /// account has to be chosen first: the side of a transfer that is closed or
  /// gone is not guessed, while anything else goes to the first open account,
  /// one in the same currency if there is any.
  Future<int?> useTemplate(Template t, Rates rates) async {
    final open = await (db.select(db.accounts)
          ..where((a) => a.workspaceId.equals(t.workspaceId) & a.archived.equals(false))
          ..orderBy([(a) => OrderingTerm.desc(a.isDefault), (a) => OrderingTerm(expression: a.id)]))
        .get();
    Account? find(int? id) => open.where((a) => a.id == id).firstOrNull;
    final transfer = t.type == TxType.transfer, to = find(t.toAccountId);
    final account = find(t.accountId) ??
        (transfer ? null : open.where((a) => a.currency == t.currency).firstOrNull ?? open.firstOrNull);
    if (account == null || (transfer && to == null)) return null;
    return saveTxn(
        workspaceId: t.workspaceId, type: t.type, amount: t.amount, currency: t.currency, account: account,
        toAccount: to, categoryId: t.categoryId, date: DateTime.now(), title: t.title, rates: rates);
  }

  Future<List<Refund>> _refundsOf(int txn) =>
      (db.select(db.refunds)..where((r) => r.refundId.equals(txn) | r.expenseId.equals(txn))).get();

  Future<bool> hasRefund(int txn) async => (await _refundsOf(txn)).isNotEmpty;

  /// Says what [refund] paid back: an amount for each expense id. It replaces
  /// what was said before. What is left over stays income.
  Future<void> linkRefund(Txn refund, Map<int, int> amounts) => db.transaction(() async {
        await (db.delete(db.refunds)..where((r) => r.refundId.equals(refund.id))).go();
        final txns = {
          for (final t in await (db.select(db.transactions)..where((t) => t.id.isIn([refund.id, ...amounts.keys]))).get()) t.id: t,
        };
        final given = <int, int>{};
        for (final r in await (db.select(db.refunds)..where((r) => r.expenseId.isIn(amounts.keys))).get()) {
          given.update(r.expenseId, (n) => n + r.amount, ifAbsent: () => r.amount);
        }
        final from = txns[refund.id]!;
        if (amounts.isNotEmpty && !from.type.isIncome) throw RuleException('This transaction cannot be used here.'.tr());
        if (amounts.values.fold(0, (s, a) => s + a) > from.amount) {
          throw RuleException('This is more than the {amount} that came back.'.tr({'amount': formatMoney(from.amount, from.currency)}));
        }
        for (final MapEntry(key: id, value: amount) in amounts.entries) {
          if (amount <= 0) throw RuleException('Enter an amount above zero.'.tr());
          final expense = txns[id]!;
          if (!expense.type.isExpense || expense.currency != from.currency) {
            throw RuleException('This transaction cannot be used here.'.tr());
          }
          final left = expense.amount - (given[id] ?? 0);
          if (amount > left) throw RuleException('Only {amount} is left.'.tr({'amount': formatMoney(left, expense.currency)}));
          await db.into(db.refunds).insert(RefundsCompanion.insert(refundId: refund.id, expenseId: id, amount: amount));
        }
      });

  /// Money that came back for [expense], from a shop or from someone who shared it.
  Future<void> recordRefund(Txn expense, int amount, {required Account account, required DateTime date, required Rates rates}) =>
      db.transaction(() async {
        final id = await saveTxn(
            workspaceId: expense.workspaceId, type: TxType.income, amount: amount, currency: expense.currency,
            account: account, date: date, title: expense.title, rates: rates);
        final refund = await (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle();
        await linkRefund(refund, {expense.id: amount});
      });

  Future<void> deleteTxn(Txn t, {bool withFee = true}) => deleteTxns([t.id], withFees: withFee);

  /// In one go: a failure deletes none. What InstaPay took for a transfer goes with it.
  Future<void> deleteTxns(Iterable<int> ids, {bool withFees = true}) => db.transaction(() async {
        if (withFees) {
          final going = await (db.select(db.transactions)..where((t) => t.id.isIn(ids))).get();
          ids = {...ids, for (final t in going) ?(await instapayFeeWith(t))?.id};
        }
        await dropDiscounts(ids.toSet());
        await db.batch((b) {
          for (final id in ids) {
            b.deleteWhere(db.transactions, (t) => t.id.equals(id));
          }
        });
      });

  /// Adds what InstaPay took for a transfer out of [account]. The same moment and account tie the two.
  Future<void> addInstapayFee(Account account, int fee, DateTime date, Rates rates) async {
    final own = await (db.select(db.categories)
          ..where((c) => c.workspaceId.equals(account.workspaceId) & c.isIncome.not() & c.icon.isIn(const ['fees', 'bills'])))
        .get();
    await saveTxn(
        workspaceId: account.workspaceId, type: TxType.expense, amount: fee, currency: 'EGP', account: account, date: date,
        categoryId: (own.where((c) => c.icon == 'fees').firstOrNull ?? own.firstOrNull)?.id, title: instapayFeeTitle, rates: rates);
  }

  /// What InstaPay took for [t], if that was added.
  Future<Txn?> instapayFeeWith(Txn t) async => t.accountId == null || t.type != TxType.expense && t.type != TxType.transfer || t.title == instapayFeeTitle
      ? null
      : (db.select(db.transactions)
            ..where((x) => x.title.equals(instapayFeeTitle) & x.accountId.equals(t.accountId!) & x.date.equals(t.date)))
          .get()
          // Two transfers in one minute, when the user changed their dates.
          .then((all) => (all..sort((a, b) => (a.amount - instapayFee(t.amount)).abs().compareTo((b.amount - instapayFee(t.amount)).abs()))).firstOrNull);

  /// Keeps [fee] with its transfer, which now leaves [from] at [date].
  Future<void> moveInstapayFee(Txn fee, int amount, Account from, DateTime date, Rates rates) async {
    if (fee.amount == amount && fee.accountId == from.id && fee.date == date) return;
    await saveTxn(
        id: fee.id, workspaceId: fee.workspaceId, type: fee.type, amount: amount, currency: fee.currency, account: from,
        categoryId: fee.categoryId, date: date, title: fee.title, note: fee.note, rates: rates);
  }

  /// Deletes what was let off for each of these payments that closed an
  /// installment plan early. It was saved right after its payment, so its id is
  /// the next one.
  Future<void> dropDiscounts(Set<int> payments) async {
    final paid = await (db.select(db.transactions)
          ..where((t) => t.debtId.isNotNull() & t.type.equalsValue(TxType.expense)))
        .get();
    await db.batch((b) {
      for (final p in paid.where((p) => payments.contains(p.id))) {
        b.deleteWhere(db.transactions, (t) =>
            t.id.equals(p.id + 1) & t.debtId.equals(p.debtId!) & t.type.equalsValue(TxType.debtOut) & t.accountId.isNull());
      }
    });
  }

  Future<void> setCategory(Iterable<Txn> txns, Category category) {
    if (txns.any((t) => category.isIncome ? !t.type.isIncome : !t.type.isExpense)) {
      throw RuleException('This category does not fit every transaction you chose.'.tr());
    }
    return db.batch((b) {
      for (final t in txns) {
        b.deleteWhere(db.txnParts, (p) => p.txnId.equals(t.id));
        b.update(db.transactions, TransactionsCompanion(categoryId: Value(category.id)), where: (x) => x.id.equals(t.id));
      }
    });
  }

  /// Returns its id.
  Future<int> saveAccount(AccountsCompanion row) => db.transaction(() async {
        if (row.isDefault.present && row.isDefault.value) {
          await db.update(db.accounts).write(const AccountsCompanion(isDefault: Value(false)));
        }
        return _saveAccount(row);
      });

  Future<int> _saveAccount(AccountsCompanion row) async {
    if (!row.id.present) {
      return db.into(db.accounts).insert(row);
    }
    final old = await db.ledgerDao.account(row.id.value);
    if (row.currency.present && row.currency.value != old.currency && await db.ledgerDao.accountInUse(old.id)) {
      throw RuleException('This account has transactions, so its currency cannot change.'.tr());
    }
    await (db.update(db.accounts)..where((a) => a.id.equals(old.id))).write(row);
    return old.id;
  }

  /// Makes the current balance equal [target] with a transaction that says so. It is not
  /// spending or income.
  Future<void> correctBalance(Account a, {required int current, required int target, DateTime? at}) async {
    if (target == current) return;
    final amount = (target - current).abs();
    await db.into(db.transactions).insert(TransactionsCompanion.insert(
        workspaceId: a.workspaceId, type: target > current ? TxType.income : TxType.expense, amount: amount, currency: a.currency,
        accountId: Value(a.id), accountAmount: amount, date: at ?? DateTime.now(), title: const Value(adjustmentTitle),
        uncounted: const Value(true)));
  }

  /// Moves the balance [a] started with, for what was true from the start.
  Future<void> moveOpening(Account a, int by) => (db.update(db.accounts)..where((x) => x.id.equals(a.id)))
      .write(AccountsCompanion(openingBalance: Value(a.openingBalance + by)));

  /// Adds last-4 [digits] to those that find [a] in bank messages.
  Future<void> addDigits(Account a, String digits) => (db.update(db.accounts)..where((x) => x.id.equals(a.id)))
      .write(AccountsCompanion(cardDigits: Value({...a.cardDigits.split(',').where((d) => d.isNotEmpty), digits}.join(','))));

  /// Deletes an unused account. One with history or repeats is archived instead.
  /// Returns true if it was deleted.
  Future<bool> removeAccount(Account a) => db.transaction(() async {
        await checkNotFed(a.id);
        final rules = db.select(db.recurringRules)..where((r) => r.accountId.equals(a.id) | r.toAccountId.equals(a.id));
        if (!await db.ledgerDao.accountInUse(a.id) && (await rules.get()).isEmpty) {
          await (db.delete(db.accounts)..where((x) => x.id.equals(a.id))).go();
          return true;
        }
        await (db.update(db.accounts)..where((x) => x.id.equals(a.id)))
            .write(const AccountsCompanion(archived: Value(true), isDefault: Value(false)));
        await (db.update(db.recurringRules)..where((r) => r.accountId.equals(a.id) | r.toAccountId.equals(a.id)))
            .write(const RecurringRulesCompanion(active: Value(false)));
        return false;
      });

  /// Refuses while a certificate pays into this account or a plan charges it:
  /// those entries would stop without a word.
  Future<void> checkNotFed(int account) async {
    final fed = await (db.select(db.assets)..where((x) => x.accountId.equals(account) & x.quantity.isBiggerThanValue(0))).get();
    var name = fed.firstOrNull?.name;
    final plans = await (db.select(db.debts)..where((x) => x.cardId.equals(account))).get();
    final payments = await (db.select(db.transactions)..where((t) => t.debtId.isIn(plans.map((d) => d.id)))).get();
    for (final d in plans) {
      if (!DebtStatus(d, payments).isSettled) name ??= d.title;
    }
    if (name != null) throw RuleException('{name} uses this account. Choose another account for it first.'.tr({'name': name}));
  }

  /// Which shop a title is about: branches and terminals add numbers and a place after its name.
  static String _shop(String title) => foldName(title).replaceAll(RegExp(r'\S*\d\S*'), ' ').replaceAll(RegExp(' +'), ' ').trim();

  /// Uber and Uber Eats, or a phone company and its wallet, are not one shop.
  static final _branchOfBrand = RegExp(r'\b(?:eats|cash|pay|wallet)\b|كاش');

  static bool _sameShop(String a, String b) {
    final x = foldName(a), y = foldName(b);
    if (x == y) return true;
    if (_branchOfBrand.hasMatch(x) != _branchOfBrand.hasMatch(y)) return false;
    final brand = brandOf(a);
    if (brand != null && brandOf(b) == brand) return true;
    final shops = [_shop(a), _shop(b)]..sort((m, n) => m.length.compareTo(n.length));
    return shops[0].length > 3 && '${shops[1]} '.startsWith('${shops[0]} ');
  }

  /// Keeps the category the user chose for this title, for [suggestCategory].
  Future<void> learnCategory(String title, int? category) async {
    if (category != null && title.trim().isNotEmpty) await db.settingsDao.learnCategory(foldName(title), category);
  }

  /// The category chosen or used last for this title or another branch of the shop, else a keyword match.
  Future<int?> suggestCategory(int ws, String title, List<Category> categories, {required bool isIncome}) async {
    if (title.trim().isEmpty) return null;
    final allowed = categories.where((c) => c.isIncome == isIncome);
    final last = await db.ledgerDao.lastWithTitle(ws, title.trim());
    final recent = await (db.select(db.transactions)
          ..where((t) => t.workspaceId.equals(ws) & t.categoryId.isNotNull() & t.title.length.isBiggerThanValue(0))
          ..orderBy([(t) => OrderingTerm.desc(t.date)])
          ..limit(500))
        .get();
    final known = [
      for (final e in (await db.settingsDao.learntCategories()).entries) (title: e.key, category: e.value.$1, at: e.value.$2),
      for (final t in [?last, ...recent]) (title: t.title, category: t.categoryId!, at: t.date),
    ]..sort((a, b) => b.at.compareTo(a.at));
    for (final k in known) {
      if (allowed.any((c) => c.id == k.category) && _sameShop(title, k.title)) return k.category;
    }
    final icon = guessCategoryIcon(title);
    return allowed.where((c) => c.icon == icon).firstOrNull?.id;
  }
}
