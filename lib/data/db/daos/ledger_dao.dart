import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'ledger_dao.g.dart';

class TxFilter {
  const TxFilter({this.query = '', this.types = const {}, this.accountId, this.categoryId, this.from, this.to});
  final String query;
  final Set<TxType> types;
  final int? accountId, categoryId;

  /// [from] inclusive, [to] exclusive.
  final DateTime? from, to;

  bool get isActive => types.isNotEmpty || accountId != null || categoryId != null || from != null || to != null;
}

@DriftAccessor(tables: [Workspaces, Accounts, Categories, Transactions])
class LedgerDao extends DatabaseAccessor<MintDatabase> with _$LedgerDaoMixin {
  LedgerDao(super.db);

  Stream<List<Workspace>> watchWorkspaces() => select(workspaces).watch();

  Stream<List<Account>> watchAccounts(int ws) => (select(accounts)
        ..where((a) => a.workspaceId.equals(ws))
        ..orderBy([(a) => OrderingTerm(expression: a.archived), (a) => OrderingTerm(expression: a.id)]))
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
    if (f.types.isNotEmpty) q.where((t) => t.type.isInValues(f.types));
    if (f.accountId case final id?) q.where((t) => t.accountId.equals(id) | t.toAccountId.equals(id));
    if (f.categoryId case final id?) q.where((t) => t.categoryId.equals(id));
    if (f.from case final d?) q.where((t) => t.date.isBiggerOrEqualValue(d));
    if (f.to case final d?) q.where((t) => t.date.isSmallerThanValue(d));
    final text = f.query.trim();
    if (text.isNotEmpty) {
      final like = '%${text.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
      q.where((t) =>
          t.title.like(like, escapeChar: r'\') |
          t.note.like(like, escapeChar: r'\') |
          t.categoryId.isInQuery(selectOnly(categories)
            ..addColumns([categories.id])
            ..where(categories.name.like(like, escapeChar: r'\'))));
    }
    q.orderBy([(t) => OrderingTerm.desc(t.date), (t) => OrderingTerm.desc(t.id)]);
    return q.watch();
  }

  Future<Account> account(int id) => (select(accounts)..where((a) => a.id.equals(id))).getSingle();

  Future<bool> accountInUse(int id) async =>
      (await (select(transactions)
                ..where((t) => t.accountId.equals(id) | t.toAccountId.equals(id))
                ..limit(1))
              .get())
          .isNotEmpty;

  /// The most recent categorised transaction with this exact title.
  Future<Txn?> lastWithTitle(int ws, String title) => (select(transactions)
        ..where((t) => t.workspaceId.equals(ws) & t.title.lower().equals(title.toLowerCase()) & t.categoryId.isNotNull())
        ..orderBy([(t) => OrderingTerm.desc(t.date)])
        ..limit(1))
      .getSingleOrNull();
}
