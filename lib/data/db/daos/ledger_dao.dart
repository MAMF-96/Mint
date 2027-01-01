import 'package:drift/drift.dart';

import '../../../l10n/ar.dart';
import '../../../l10n/tr.dart';
import '../../../models/money.dart';
import '../database.dart';
import '../tables.dart';

part 'ledger_dao.g.dart';

class TxFilter {
  const TxFilter({this.query = '', this.types = const {}, this.accountId, this.categoryId, this.from, this.to,
      this.minAmount, this.maxAmount, this.withReceipt = false, this.uncategorised = false, this.title, this.tagId});
  final String query;
  final Set<TxType> types;
  final int? accountId, categoryId, tagId;

  /// [from] inclusive, [to] exclusive.
  final DateTime? from, to;

  /// In thousandths of whichever currency the transaction is in, both inclusive:
  /// the number the list shows, so no exchange rate is needed.
  final int? minAmount, maxAmount;
  final bool withReceipt, uncategorised;

  /// A whole title, as [titleKey] gives it.
  final String? title;

  bool get isActive => types.isNotEmpty || accountId != null || categoryId != null || from != null || to != null ||
      minAmount != null || maxAmount != null || withReceipt || uncategorised || title != null || tagId != null;

  TxFilter withQuery(String text) => TxFilter(
      query: text, types: types, accountId: accountId, categoryId: categoryId, from: from, to: to,
      minAmount: minAmount, maxAmount: maxAmount, withReceipt: withReceipt, uncategorised: uncategorised, title: title, tagId: tagId);
}

/// Titles that differ only in case or outer spaces are the same shop.
String titleKey(String title) => title.trim().toLowerCase();

@DriftAccessor(tables: [Workspaces, Accounts, Categories, Transactions])
class LedgerDao extends DatabaseAccessor<MintDatabase> with _$LedgerDaoMixin {
  LedgerDao(super.db);

  Stream<Workspace> watchWorkspace() => select(workspaces).watchSingle();

  Stream<List<Account>> watchAccounts(int ws) => (select(accounts)
        ..where((a) => a.workspaceId.equals(ws))
        ..orderBy([
          (a) => OrderingTerm(expression: a.archived),
          (a) => OrderingTerm.desc(a.isDefault),
          (a) => OrderingTerm(expression: a.id),
        ]))
      .watch();

  Stream<List<Category>> watchCategories(int ws) =>
      (select(categories)..where((c) => c.workspaceId.equals(ws))).watch();

  /// Current balance per account id, in the account's currency.
  Stream<Map<int, int>> watchBalances(int ws) {
    final outTypes = TxType.values.where((t) => t.isOut).map((t) => "'${t.name}'").join(',');
    return customSelect(
      '''
      SELECT a.id AS id, a.opening_balance
        + COALESCE((SELECT SUM(CASE WHEN t.type IN ($outTypes) THEN -t.account_amount ELSE t.account_amount END)
                    FROM transactions t WHERE t.account_id = a.id), 0)
        + COALESCE((SELECT SUM(t.to_amount) FROM transactions t WHERE t.to_account_id = a.id), 0) AS balance
      FROM accounts a WHERE a.workspace_id = ?''',
      variables: [Variable.withInt(ws)],
      readsFrom: {accounts, transactions},
    ).watch().map((rows) => {for (final r in rows) r.read<int>('id'): r.read<int>('balance')});
  }

  // shortcut: loads every matching row; page it if lists pass ~20k rows.
  Stream<List<Txn>> watchTransactions(int ws, [TxFilter f = const TxFilter()]) {
    final q = select(transactions)..where((t) => t.workspaceId.equals(ws));
    if (f.types.isNotEmpty) {
      // What InstaPay took for a transfer is spending too.
      q.where((t) => f.types.contains(TxType.expense) ? t.type.isInValues(f.types) | t.fee.isBiggerThanValue(0) : t.type.isInValues(f.types));
    }
    if (f.accountId case final id?) q.where((t) => t.accountId.equals(id) | t.toAccountId.equals(id));
    final parts = attachedDatabase.txnParts, tagged = attachedDatabase.txnTags;
    Expression<bool> hasPart(IntColumn id, Expression<bool> where) =>
        id.isInQuery(selectOnly(parts)..addColumns([parts.txnId])..where(where));
    if (f.categoryId case final id?) {
      q.where((t) => t.categoryId.equals(id) | hasPart(t.id, parts.categoryId.equals(id)));
    }
    if (f.tagId case final id?) {
      q.where((t) => t.id.isInQuery(selectOnly(tagged)..addColumns([tagged.txnId])..where(tagged.tagId.equals(id))));
    }
    if (f.from case final d?) q.where((t) => t.date.isBiggerOrEqualValue(d));
    if (f.to case final d?) q.where((t) => t.date.isSmallerThanValue(d));
    if (f.uncategorised) q.where((t) => t.categoryId.isNull() | hasPart(t.id, parts.categoryId.isNull()));
    if (f.withReceipt) {
      final photos = attachedDatabase.txnPhotos;
      q.where((t) => t.id.isInQuery(selectOnly(photos)..addColumns([photos.txnId])));
    }
    final text = f.query.trim();
    if (text.isNotEmpty) {
      final like = '%${text.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
      // The names Mint came with are stored in English and shown in Arabic.
      final stored = [if (useArabic) for (final e in ar.entries) if (e.value.contains(text)) e.key];
      Expression<bool> named(TextColumn name) => name.like(like, escapeChar: r'\') | name.isIn(stored);
      final inAccounts = selectOnly(accounts)
        ..addColumns([accounts.id])
        ..where(named(accounts.name));
      final inCategories = selectOnly(categories)
        ..addColumns([categories.id])
        ..where(named(categories.name));
      final tags = attachedDatabase.tags;
      final inTags = selectOnly(tagged).join([innerJoin(tags, tags.id.equalsExp(tagged.tagId))])
        ..addColumns([tagged.txnId])
        ..where(named(tags.name));
      q.where((t) =>
          t.title.like(like, escapeChar: r'\') |
          t.note.like(like, escapeChar: r'\') |
          t.categoryId.isInQuery(inCategories) |
          hasPart(t.id, parts.categoryId.isInQuery(inCategories)) |
          t.id.isInQuery(inTags) |
          t.accountId.isInQuery(inAccounts) |
          t.toAccountId.isInQuery(inAccounts));
    }
    q.orderBy([(t) => OrderingTerm.desc(t.date), (t) => OrderingTerm.desc(t.id)]);
    if (f.minAmount == null && f.maxAmount == null && f.title == null) return q.watch();
    // Here, because SQLite knows neither a currency's decimals nor the case of Arabic or accented letters.
    return q.watch().map((rows) => [
          for (final t in rows)
            if ((t.amount * (1000 ~/ minorUnits(t.currency))) case final a
                when a >= (f.minAmount ?? 0) && (f.maxAmount == null || a <= f.maxAmount!) &&
                    (f.title == null || titleKey(t.title) == f.title))
              t,
        ]);
  }

  Stream<List<Refund>> watchRefunds() => select(attachedDatabase.refunds).watch();
  Stream<List<TxnPart>> watchParts() => select(attachedDatabase.txnParts).watch();

  /// By name.
  Stream<List<Tag>> watchTags(int ws) {
    final tags = attachedDatabase.tags;
    return (select(tags)..where((t) => t.workspaceId.equals(ws))..orderBy([(t) => OrderingTerm(expression: t.name)])).watch();
  }

  /// The tags of each transaction that has any.
  Stream<Map<int, Set<int>>> watchTxnTags() => select(attachedDatabase.txnTags).watch().map((rows) {
        final out = <int, Set<int>>{};
        for (final r in rows) {
          (out[r.txnId] ??= {}).add(r.tagId);
        }
        return out;
      });

  Stream<List<Template>> watchTemplates(int ws) {
    final templates = attachedDatabase.templates;
    return (select(templates)..where((t) => t.workspaceId.equals(ws))..orderBy([(t) => OrderingTerm(expression: t.id)])).watch();
  }

  /// Which transactions have a receipt photo, without loading any.
  Stream<Set<int>> watchPhotoIds() {
    final photos = attachedDatabase.txnPhotos;
    return (selectOnly(photos)..addColumns([photos.txnId]))
        .watch()
        .map((rows) => {for (final r in rows) r.read(photos.txnId)!});
  }

  Future<String?> photo(int txnId) async =>
      (await (select(attachedDatabase.txnPhotos)..where((p) => p.txnId.equals(txnId))).getSingleOrNull())?.jpeg;

  /// A null [jpeg] removes the photo.
  Future<void> setPhoto(int txnId, String? jpeg) => jpeg == null
      ? (delete(attachedDatabase.txnPhotos)..where((p) => p.txnId.equals(txnId))).go()
      : into(attachedDatabase.txnPhotos)
          .insertOnConflictUpdate(TxnPhotosCompanion.insert(txnId: Value(txnId), jpeg: jpeg));

  /// The date of the very first transaction.
  Stream<DateTime?> watchFirstDate(int ws) => (selectOnly(transactions)
        ..addColumns([transactions.date.min()])
        ..where(transactions.workspaceId.equals(ws)))
      .watchSingle()
      .map((r) => r.read(transactions.date.min()));

  Future<Account> account(int id) => (select(accounts)..where((a) => a.id.equals(id))).getSingle();

  Future<bool> accountInUse(int id) async =>
      (await (select(transactions)
                ..where((t) => t.accountId.equals(id) | t.toAccountId.equals(id))
                ..limit(1))
              .get())
          .isNotEmpty;

  /// The most recent categorised transaction with this exact title.
  Future<Txn?> lastWithTitle(int ws, String title) => (select(transactions)
        ..where((t) => t.workspaceId.equals(ws) & t.title.lower().equals(title.toLowerCase()) & t.categoryId.isNotNull() & t.type.equalsValue(TxType.transfer).not())
        ..orderBy([(t) => OrderingTerm.desc(t.date)])
        ..limit(1))
      .getSingleOrNull();
}
