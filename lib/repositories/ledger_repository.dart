import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../services/text_parser.dart';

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
      // Its old value stays, unless it is in another currency now.
      final keeps = !row.baseRate.present && currency == old.currency;
      await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(keeps ? row : row.copyWith(baseRate: Value(row.baseRate.present ? row.baseRate.value : null)));
      await _setParts(id, amount, !type.isExpense && !type.isIncome ? const [] : parts ?? await _partsOf(id));
      if (tags != null) await _setTags(id, tags);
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

  Future<List<Refund>> _refundsOf(int txn) =>
      (db.select(db.refunds)..where((r) => r.refundId.equals(txn) | r.expenseId.equals(txn))).get();

  Future<bool> hasRefund(int txn) async => (await _refundsOf(txn)).isNotEmpty;

  /// Says what [refund] paid back: an amount for each expense id. It replaces
  /// what was said before. What is left over stays income.
  Future<void> linkRefund(Txn refund, Map<int, int> amounts) => db.transaction(() async {
        await (db.delete(db.refunds)..where((r) => r.refundId.equals(refund.id))).go();
        Future<Txn> read(int id) => (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle();
        final from = await read(refund.id);
        if (amounts.isNotEmpty && !from.type.isIncome) throw RuleException('This transaction cannot be used here.'.tr());
        if (amounts.values.fold(0, (s, a) => s + a) > from.amount) {
          throw RuleException('This is more than the {amount} that came back.'.tr({'amount': formatMoney(from.amount, from.currency)}));
        }
        for (final MapEntry(key: id, value: amount) in amounts.entries) {
          if (amount <= 0) throw RuleException('Enter an amount above zero.'.tr());
          final expense = await read(id);
          if (!expense.type.isExpense || expense.currency != from.currency) {
            throw RuleException('This transaction cannot be used here.'.tr());
          }
          final left = expense.amount - (await _refundsOf(id)).fold<int>(0, (s, r) => s + r.amount);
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

  Future<void> deleteTxn(Txn t) => deleteTxns([t.id]);

  /// In one go: a failure deletes none.
  Future<void> deleteTxns(Iterable<int> ids) => db.transaction(() async {
        await dropDiscounts(ids.toSet());
        await db.batch((b) {
          for (final id in ids) {
            b.deleteWhere(db.transactions, (t) => t.id.equals(id));
          }
        });
      });

  /// Deletes what was let off for each of these payments that closed an
  /// installment plan early. It was saved right after its payment, so its id is
  /// the next one.
  Future<void> dropDiscounts(Set<int> payments) async {
    final paid = await (db.select(db.transactions)
          ..where((t) => t.debtId.isNotNull() & t.type.equalsValue(TxType.expense)))
        .get();
    for (final p in paid.where((p) => payments.contains(p.id))) {
      await (db.delete(db.transactions)
            ..where((t) =>
                t.id.equals(p.id + 1) & t.debtId.equals(p.debtId!) & t.type.equalsValue(TxType.debtOut) & t.accountId.isNull()))
          .go();
    }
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

  /// Makes the current balance equal [target] without adding a transaction.
  Future<void> correctBalance(Account a, {required int current, required int target}) =>
      (db.update(db.accounts)..where((x) => x.id.equals(a.id)))
          .write(AccountsCompanion(openingBalance: Value(a.openingBalance + target - current)));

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
    for (final d in await (db.select(db.debts)..where((x) => x.cardId.equals(account))).get()) {
      final payments = await (db.select(db.transactions)..where((t) => t.debtId.equals(d.id))).get();
      if (!DebtStatus(d, payments).isSettled) name ??= d.title;
    }
    if (name != null) throw RuleException('{name} uses this account. Choose another account for it first.'.tr({'name': name}));
  }

  /// The category used last time for this title, else a keyword match.
  Future<int?> suggestCategory(int ws, String title, List<Category> categories, {required bool isIncome}) async {
    if (title.trim().isEmpty) return null;
    final allowed = categories.where((c) => c.isIncome == isIncome);
    final last = await db.ledgerDao.lastWithTitle(ws, title.trim());
    if (allowed.any((c) => c.id == last?.categoryId)) return last!.categoryId;
    final icon = guessCategoryIcon(title);
    return allowed.where((c) => c.icon == icon).firstOrNull?.id;
  }
}
