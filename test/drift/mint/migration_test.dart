import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/services/backup/backup_service.dart';

import '../../helpers.dart';
import 'generated/schema.dart';
import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v2.dart' as v2;

/// A personal and a staff workspace, each with every kind of row.
const _v1Rows = [
  "INSERT INTO workspaces VALUES (1, 'Personal', 'personal'), (2, 'HR', 'hr')",
  "INSERT INTO accounts (id, workspace_id, name, type, currency, opening_balance) VALUES "
      "(1, 1, 'Cash', 'cash', 'EGP', 5000), (2, 2, 'Cash', 'cash', 'EGP', 0), (3, 1, 'CIB', 'bank', 'EGP', 0)",
  "INSERT INTO categories (id, workspace_id, name) VALUES (1, 1, 'Coffee'), (2, 2, 'Salaries')",
  "INSERT INTO employees (id, workspace_id, name, currency) VALUES (1, 2, 'Mona', 'EGP')",
  "INSERT INTO staff_entries (id, employee_id, kind, amount, date) VALUES (1, 1, 'advance', 900, 0)",
  "INSERT INTO settlements (id, entry_id, amount, date, method) VALUES (1, 1, 400, 0, 'cash')",
  "INSERT INTO debts (id, workspace_id, title, direction, principal, currency) VALUES "
      "(1, 1, 'Ali', 'owedToMe', 700, 'EGP'), (2, 2, 'Van', 'owedByMe', 800, 'EGP')",
  "INSERT INTO recurring_rules (id, workspace_id, title, type, amount, currency, account_id, frequency, start_date) VALUES "
      "(1, 1, 'Gym', 'expense', 60, 'EGP', 1, 'monthly', 0), (2, 2, 'Office', 'expense', 70, 'EGP', 2, 'monthly', 0)",
  "INSERT INTO transactions (id, workspace_id, type, amount, currency, account_id, account_amount, to_account_id, "
      "to_amount, category_id, date, title, employee_id, staff_entry_id, settlement_id, debt_id, recurring_id) VALUES "
      "(1, 1, 'expense', 85, 'EGP', 1, 85, NULL, NULL, 1, 0, 'قهوة', NULL, NULL, NULL, NULL, 1), "
      "(2, 1, 'transfer', 1000, 'EGP', 1, 1000, 3, 1000, NULL, 0, '', NULL, NULL, NULL, NULL, NULL), "
      "(3, 1, 'debtOut', 700, 'EGP', 1, 700, NULL, NULL, NULL, 0, 'Ali', NULL, NULL, NULL, 1, NULL), "
      "(4, 2, 'advance', 900, 'EGP', 2, 900, NULL, NULL, NULL, 0, 'Mona', 1, 1, NULL, NULL, NULL), "
      "(5, 2, 'repayment', 400, 'EGP', 2, 400, NULL, NULL, NULL, 0, 'Mona', 1, NULL, 1, NULL, NULL)",
  "INSERT INTO budgets (id, workspace_id, category_id, amount) VALUES (1, 1, 1, 500), (2, 2, 2, 600)",
  "INSERT INTO assets (id, workspace_id, name, kind, quantity, unit_price, currency) VALUES "
      "(1, 1, 'Ring', 'gold', 2.5, 100, 'EGP'), (2, 2, 'Desk', 'item', 1, 100, 'EGP')",
  "INSERT INTO goals (id, workspace_id, name, target, currency) VALUES (1, 1, 'Car', 9, 'EGP'), (2, 2, 'Van', 9, 'EGP')",
  "INSERT INTO goal_contributions (id, goal_id, amount, date) VALUES (1, 1, 5, 0), (2, 2, 6, 0)",
  "INSERT INTO exchange_rates VALUES ('USD', 50)",
  "INSERT INTO settings VALUES ('workspaceId', '2'), ('themeMode', 'dark')",
];

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final verifier = SchemaVerifier(GeneratedHelper());

  test('version 2 drops the staff workspace and keeps the personal one, in updates and in restored backups', () async {
    final schema = await verifier.schemaAt(1);
    final old = v1.DatabaseAtV1(schema.newConnection());
    for (final sql in _v1Rows) {
      await old.customStatement(sql);
    }
    final oldBackup = jsonEncode({
      'app': 'mint',
      'schemaVersion': 1,
      'tables': {
        for (final t in old.allTables)
          t.actualTableName: [
            for (final r in await old.customSelect('SELECT * FROM "${t.actualTableName}"').get()) r.data,
          ],
      },
    });
    await old.close();

    final db = MintDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 9);
    expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
    final tables = jsonDecode(await BackupService(db).exportJson())['tables'] as Map;
    expect({for (final e in tables.entries) e.key: (e.value as List).length}, {
      'workspaces': 1, 'accounts': 2, 'categories': 1 + newCategories.length, 'debts': 1, 'recurring_rules': 1, 'transactions': 3, 'budgets': 1,
      'assets': 1, 'goals': 1, 'goal_contributions': 1, 'exchange_rates': 1, 'settings': 4, 'sms_items': 0,
      'circles': 0, 'price_items': 0, 'price_points': 0, 'warranties': 0, 'warranty_photos': 0,
      'txn_photos': 0, 'txn_parts': 0, 'tags': 0, 'txn_tags': 0, 'templates': 0, 'budget_categories': 0, 'capture_rules': 0, 'refunds': 0, 'asset_points': 0, 'goal_sources': 0, //
    });
    expect(await db.ledgerDao.watchBalances(await db.ws()).first, {1: 5000 - 85 - 1000 - 700, 3: 1000});
    final coffee = (await db.ledgerDao.watchTransactions(1).first).last;
    expect((coffee.title, coffee.categoryId, coffee.recurringId), ('قهوة', 1, 1));

    final restored = await openTestDb();
    addTearDown(restored.close);
    await BackupService(restored).restoreJson(oldBackup);
    // The new categories get the next free ids, which differ, and so does the order of the settings.
    Object plain(Map t) => {
          ...t,
          'categories': [for (final c in t['categories'] as List) {...c as Map}..remove('id')],
          'settings': {for (final s in t['settings'] as List) s['key']: s['value']},
        };
    expect(plain(jsonDecode(await BackupService(restored).exportJson())['tables'] as Map), plain(tables));
  });

  test('a version 2 database gains the new columns and keeps its rows', () async {
    final schema = await verifier.schemaAt(2);
    final old = v2.DatabaseAtV2(schema.newConnection());
    await old.customStatement("INSERT INTO workspaces VALUES (1, 'Personal')");
    await old.customStatement("INSERT INTO budgets (id, workspace_id, amount) VALUES (1, 1, 500)");
    await old.close();
    final db = MintDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 9);
    final budget = await db.select(db.budgets).getSingle();
    expect((budget.amount, budget.name), (500, null));
  });

  test('version 9 puts what InstaPay took into the transaction it was for', () async {
    final schema = await verifier.schemaAt(8);
    String txn(int id, String type, int amount, String title, {int date = 100, int? to, String note = ''}) =>
        'INSERT INTO transactions (id, workspace_id, type, amount, currency, account_id, account_amount, to_account_id, to_amount, category_id, date, title, note) '
        "VALUES ($id, 1, '$type', $amount, 'EGP', 1, $amount, $to, ${to == null ? null : amount}, ${type == 'transfer' ? null : 1}, $date, '$title', '$note')";
    for (final sql in [
      "INSERT INTO workspaces (id, name) VALUES (1, 'Personal')",
      "INSERT INTO accounts (id, workspace_id, name, type, currency) VALUES (1, 1, 'CIB', 'bank', 'EGP'), (2, 1, 'NBE', 'bank', 'EGP')",
      "INSERT INTO categories (id, workspace_id, name) VALUES (1, 1, 'Fees')",
      txn(1, 'expense', 500000, 'Omar'), txn(2, 'expense', 500, 'InstaPay fee'), //
      txn(3, 'transfer', 200000, '', to: 2), txn(4, 'expense', 200, 'InstaPay fee'),
      txn(5, 'expense', 300, 'InstaPay fee', date: 200), // Its payment is gone.
      txn(6, 'expense', 70000, 'Shop', date: 300), txn(7, 'expense', 70, 'InstaPay fee', date: 300, note: 'mine'),
    ]) {
      schema.rawDatabase.execute(sql);
    }
    final db = MintDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 9);
    Future<List<Object?>> all() async => [for (final t in await (db.select(db.transactions)..orderBy([(t) => OrderingTerm(expression: t.id)])).get()) (t.id, t.amount, t.accountAmount, t.toAmount, t.fee, t.categoryId)];
    final after = [
      (1, 500500, 500500, null, 500, 1), (3, 200200, 200200, 200000, 200, 1), (5, 300, 300, null, 0, 1), (6, 70000, 70000, null, 0, 1), (7, 70, 70, null, 0, 1),
    ];
    expect(await all(), after);
    await db.joinInstapayFees();
    expect(await all(), after, reason: 'once');
  });

  test('version 8 keeps the words there are, for every account', () async {
    final schema = await verifier.schemaAt(7);
    schema.rawDatabase
      ..execute("INSERT INTO workspaces (id, name) VALUES (1, 'Personal')")
      ..execute("INSERT INTO capture_rules (workspace_id, phrase, kind) VALUES (1, 'shop', 'expense')");
    final db = MintDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 9);
    final word = await db.select(db.captureRules).getSingle();
    expect((word.phrase, word.onlyAccountId), ('shop', null));
  });

  test('version 7 adds its indexes, also when some are there already, and searches use them', () async {
    final schema = await verifier.schemaAt(6);
    final db = MintDatabase(schema.newConnection());
    addTearDown(db.close);
    schema.rawDatabase.execute('CREATE INDEX txn_debt ON transactions (debt_id)');
    await verifier.migrateAndValidate(db, 9);
    Future<String> plan(String sql) async =>
        (await db.customSelect('EXPLAIN QUERY PLAN $sql').get()).map((r) => r.read<String>('detail')).join('; ');
    expect(await plan("SELECT * FROM transactions WHERE workspace_id = 1 AND LOWER(title) = 'x' AND category_id IS NOT NULL ORDER BY date DESC LIMIT 1"),
        allOf(contains('txn_title'), isNot(contains('TEMP B-TREE'))));
    expect(await plan('SELECT * FROM transactions WHERE debt_id = 1'), contains('txn_debt'));
    expect(await plan('DELETE FROM txn_parts WHERE txn_id = 1'), contains('part_txn'));
    expect(await plan("SELECT * FROM sms_items WHERE status = 'pending' ORDER BY date DESC"), contains('sms_status_date'));
  });

  test('internet prices wait for an answer when rates were typed before 1.9', () async {
    for (final (setup, wanted) in [
      ("INSERT INTO exchange_rates (currency, rate) VALUES ('USD', 55)", 'ask'),
      ("INSERT INTO settings (key, value) VALUES ('checkUpdates', 'false')", 'ask'),
      ("INSERT INTO settings (key, value) VALUES ('theme', 'dark')", null),
    ]) {
      final schema = await verifier.schemaAt(5);
      schema.rawDatabase.execute(setup);
      final db = MintDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, 9);
      expect((await db.settingsDao.readSettings())['onlinePrices'], wanted, reason: setup);
      await db.close();
    }
  });
}
