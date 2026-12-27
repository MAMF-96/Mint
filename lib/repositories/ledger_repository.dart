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
    required Rates rates,
  }) async {
    if (amount <= 0) throw RuleException('Enter an amount above zero.'.tr());
    if (type == TxType.transfer) {
      if (toAccount == null) throw RuleException('Choose the account to transfer to.'.tr());
      if (toAccount.id == account?.id) throw RuleException('Choose two different accounts.'.tr());
    }
    final row = TransactionsCompanion(
      workspaceId: Value(workspaceId),
      type: Value(type),
      amount: Value(amount),
      currency: Value(currency),
      accountId: Value(account?.id),
      accountAmount: Value(accountAmount ?? (account == null ? amount : inCurrencyOf(account, amount, currency, rates))),
      toAccountId: Value(type == TxType.transfer ? toAccount!.id : null),
      toAmount: Value(
          type == TxType.transfer ? toAmount ?? inCurrencyOf(toAccount!, amount, currency, rates) : null),
      categoryId: Value(type.isExpense || type.isIncome ? categoryId : null),
      date: Value(date),
      title: Value(title.trim()),
      note: Value(note.trim()),
      recurringId: recurringId == null ? const Value.absent() : Value(recurringId),
    );
    if (id == null) return db.into(db.transactions).insert(row);
    await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(row);
    return id;
  }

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
        b.update(db.transactions, TransactionsCompanion(categoryId: Value(category.id)), where: (x) => x.id.equals(t.id));
      }
    });
  }

  Future<void> saveAccount(AccountsCompanion row) async {
    if (!row.id.present) {
      await db.into(db.accounts).insert(row);
      return;
    }
    final old = await db.ledgerDao.account(row.id.value);
    if (row.currency.present && row.currency.value != old.currency && await db.ledgerDao.accountInUse(old.id)) {
      throw RuleException('This account has transactions, so its currency cannot change.'.tr());
    }
    await (db.update(db.accounts)..where((a) => a.id.equals(old.id))).write(row);
  }

  /// Makes the current balance equal [target] without adding a transaction.
  Future<void> correctBalance(Account a, {required int current, required int target}) =>
      (db.update(db.accounts)..where((x) => x.id.equals(a.id)))
          .write(AccountsCompanion(openingBalance: Value(a.openingBalance + target - current)));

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
            .write(const AccountsCompanion(archived: Value(true)));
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
