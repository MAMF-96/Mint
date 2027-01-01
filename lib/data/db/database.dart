import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../l10n/ar.dart';
import '../../models/category_pictures.dart';
import '../../models/enums.dart';
import '../../models/money.dart';
import '../../models/reports.dart' show instapayFeeTitle;
import 'daos/ledger_dao.dart';
import 'daos/planning_dao.dart';
import 'daos/settings_dao.dart';
import 'database.steps.dart';
import 'tables.dart';

export '../../models/enums.dart';

part 'database.g.dart';

@DriftDatabase(
  // Parents before children: restore inserts in this order.
  tables: [
    Workspaces, Accounts, Categories, Debts, Circles, //
    RecurringRules, Transactions, Refunds, TxnPhotos, TxnParts, Tags, TxnTags, Templates, Budgets, BudgetCategories, CaptureRules, Assets, AssetPoints, Goals, GoalSources, GoalContributions, PriceItems, PricePoints, //
    Warranties, WarrantyPhotos, ExchangeRates, Settings, SmsItems,
  ],
  daos: [LedgerDao, PlanningDao, SettingsDao],
)
class MintDatabase extends _$MintDatabase {
  MintDatabase([QueryExecutor? executor]) : super(executor ?? driftDatabase(name: 'mint'));

  @override
  int get schemaVersion => 9;

  /// To change the schema: edit tables.dart, bump [schemaVersion], run
  /// `dart run drift_dev make-migrations`, then add the step below.
  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seed();
        },
        onUpgrade: stepByStep(from1To2: (m, schema) => transaction(() async {
              for (final t in [schema.circles, schema.priceItems, schema.pricePoints, schema.warranties, schema.warrantyPhotos]) {
                await m.createTable(t);
              }
              await m.addColumn(schema.goals, schema.goals.season);
              await _dropStaffLedger(m, schema);
              // Drift sets this too, but after the commit: a crash in between would run this step again and fail.
              await customStatement('PRAGMA user_version = 2');
            }), from2To3: (m, schema) => transaction(() async {
              for (final t in [schema.txnPhotos, schema.budgetCategories, schema.captureRules]) {
                await m.createTable(t);
              }
              await m.addColumn(schema.accounts, schema.accounts.statementDay);
              await m.addColumn(schema.accounts, schema.accounts.minPercent);
              await m.addColumn(schema.debts, schema.debts.fees);
              await m.addColumn(schema.circles, schema.circles.extraTurns);
              await m.addColumn(schema.budgets, schema.budgets.name);
              await m.addColumn(schema.smsItems, schema.smsItems.app);
              await customStatement('PRAGMA user_version = 3');
            }), from3To4: (m, schema) => transaction(() async {
              await m.addColumn(schema.debts, schema.debts.cardId);
              final a = schema.assets;
              for (final c in [a.rate, a.payout, a.start, a.payouts, a.accountId]) {
                await m.addColumn(a, c);
              }
              await customStatement('PRAGMA user_version = 4');
            }), from4To5: (m, schema) => transaction(() async {
              for (final t in [schema.refunds, schema.assetPoints, schema.goalSources]) {
                await m.createTable(t);
              }
              final a = schema.accounts, d = schema.debts;
              for (final (table, column) in [
                (a, a.excluded), (a, a.isDefault), (a, a.billAmount), (a, a.billClosed), (schema.categories, schema.categories.groupName), //
                (d, d.frequency), (d, d.schedule), (schema.transactions, schema.transactions.uncounted), (schema.budgets, schema.budgets.month),
              ]) {
                await m.addColumn(table, column);
              }
              await customStatement('PRAGMA user_version = 5');
            }), from5To6: (m, schema) => transaction(() async {
              for (final t in [schema.txnParts, schema.tags, schema.txnTags, schema.templates]) {
                await m.createTable(t);
              }
              final b = schema.budgets;
              await m.addColumn(schema.accounts, schema.accounts.rate);
              await m.addColumn(schema.transactions, schema.transactions.baseRate);
              await m.addColumn(schema.debts, schema.debts.corrected);
              await m.addColumn(schema.debts, schema.debts.replaced);
              for (final c in [b.start, b.lastDay, b.every, b.tagId, b.rolloverFrom, b.carried]) {
                await m.addColumn(b, c);
              }
              await askAboutPrices();
              await customStatement('PRAGMA user_version = 6');
            }), from6To7: (m, schema) => transaction(() async {
              // "If not exists", because a bank message can bring this on in the background just as the app opens.
              for (final i in schema.entities.whereType<Index>()) {
                await customStatement(i.createStatementsByDialect[SqlDialect.sqlite]!.replaceFirst('CREATE INDEX', 'CREATE INDEX IF NOT EXISTS'));
              }
              await customStatement('PRAGMA user_version = 7');
            }), from7To8: (m, schema) => transaction(() async {
              await m.addColumn(schema.captureRules, schema.captureRules.onlyAccountId);
              await customStatement('PRAGMA user_version = 8');
            }), from8To9: (m, schema) => transaction(() async {
              await m.addColumn(schema.transactions, schema.transactions.fee);
              await joinInstapayFees();
              await customStatement('PRAGMA user_version = 9');
            })),
        beforeOpen: (_) async {
          await customStatement('PRAGMA foreign_keys = ON');
          // A bank message can be recorded in the background while the app opens.
          await customStatement('PRAGMA busy_timeout = 5000');
          await addNewCategories();
          await keepOldRates(DateTime.now());
        },
      );

  /// Before 1.9 every rate and gold price was typed by the user, and Mint said that
  /// the update check was all that goes online. So Home asks before prices from
  /// the internet take over.
  Future<void> askAboutPrices() => customStatement("INSERT OR REPLACE INTO settings (key, value) SELECT 'onlinePrices', 'ask' "
      "WHERE NOT EXISTS (SELECT 1 FROM settings WHERE key = 'onlinePrices' AND value = 'false') "
      "AND (EXISTS (SELECT 1 FROM exchange_rates) OR EXISTS (SELECT 1 FROM assets WHERE kind IN ('gold', 'silver')) "
      "OR EXISTS (SELECT 1 FROM settings WHERE key = 'goldPrice' OR key = 'checkUpdates' AND value = 'false'))");

  /// Fixes the value of spending in other currencies: at what the account paid
  /// for it, or else at the rate known when it is a month old. Until then a
  /// rate typed wrong can still be corrected.
  Future<void> keepOldRates(DateTime now) => transaction(() async {
        final settings = await customSelect("SELECT value FROM settings WHERE key = 'baseCurrency'").get();
        final base = settings.isEmpty ? 'EGP' : settings.single.read<String>('value');
        const open = 'UPDATE transactions SET base_rate =';
        const where = "WHERE base_rate IS NULL AND type IN ('expense', 'income') AND amount > 0 AND currency";
        await customStatement(
            '$open CAST(account_amount AS REAL) / amount $where <> ? AND account_id IN (SELECT id FROM accounts WHERE currency = ?)',
            [base, base]);
        for (final r in await select(exchangeRates).get()) {
          await (customUpdate('$open ? $where = ? AND currency <> ? AND date < ?', variables: [
            Variable(r.rate * minorUnits(base) / minorUnits(r.currency)), Variable(r.currency), Variable(base), //
            Variable(DateTime(now.year, now.month, now.day - 31)),
          ]));
        }
      });

  /// Adds the categories of 1.6 to data from before it, and gives imported ones
  /// a picture of their own. Once, so what the user changes or deletes stays so.
  Future<void> addNewCategories() => transaction(() async {
        await _addNewCategories();
        const done = "SELECT 1 FROM settings WHERE key = 'pictures19'";
        if ((await customSelect(done).get()).isEmpty) {
          await _repaint(fittingPictures);
          await customStatement("INSERT INTO settings (key, value) VALUES ('pictures19', '1')");
        }
        await separatePictures();
      });

  /// Gives a picture of its own to every category that shares one.
  /// Before version 9 what InstaPay took was a transaction of its own. Puts each into the one it was for,
  /// which has the same account and moment. One that the user wrote or linked something to stays.
  Future<void> joinInstapayFees() async {
    final free = [
      for (final (table, column) in const [('refunds', 'refund_id'), ('refunds', 'expense_id'), ('txn_parts', 'txn_id'), ('txn_tags', 'txn_id'), ('txn_photos', 'txn_id')])
        'AND NOT EXISTS (SELECT 1 FROM $table x WHERE x.$column = f.id)',
    ].join(' ');
    final pairs = await customSelect('SELECT f.id, f.amount, f.account_amount AS moved, f.category_id, t.id AS txn, t.type, t.amount AS sent '
        'FROM transactions f JOIN transactions t ON t.account_id = f.account_id AND t.date = f.date AND t.title <> f.title '
        "WHERE f.title = '$instapayFeeTitle' AND f.type = 'expense' AND f.currency = 'EGP' AND f.note = '' $free "
        "AND t.type IN ('expense', 'transfer') AND t.currency = 'EGP' AND t.fee = 0").get();
    int off(QueryRow r) => (r.read<int>('amount') - instapayFee(r.read<int>('sent'))).abs();
    final done = <int>{}, joined = <int>{};
    for (final r in pairs..sort((a, b) => off(a).compareTo(off(b)))) {
      final fee = r.read<int>('id'), txn = r.read<int>('txn');
      if (done.contains(fee) || joined.contains(txn)) continue;
      done.add(fee);
      joined.add(txn);
      await customStatement(
          'UPDATE transactions SET amount = amount + ?1, account_amount = account_amount + ?2, fee = ?1, '
          "category_id = CASE type WHEN 'transfer' THEN ?3 ELSE category_id END WHERE id = ?4",
          [r.read<int>('amount'), r.read<int>('moved'), r.read<int?>('category_id'), txn]);
      await customStatement('DELETE FROM transactions WHERE id = ?', [fee]);
    }
  }

  Future<void> separatePictures() => _repaint(uniquePictures);

  Future<void> _repaint(List<NewPicture> Function(List<Pictured>) change) async {
    final all = await customSelect('SELECT id, name, icon, is_income, group_name FROM categories ORDER BY id').get();
    final changes = change([
      for (final r in all)
        (id: r.read('id'), name: r.read('name'), icon: r.read('icon'), isIncome: r.read('is_income'), group: r.readNullable('group_name')),
    ]);
    for (final c in changes) {
      await customUpdate('UPDATE categories SET icon = ?, group_name = ? WHERE id = ?',
          variables: [Variable(c.icon), Variable(c.group), Variable(c.id)], updates: {categories});
    }
  }

  Future<void> _addNewCategories() => transaction(() async {
        const done = "SELECT 1 FROM settings WHERE key = 'categories16'";
        if ((await customSelect(done).get()).isNotEmpty) return;
        for (final MapEntry(key: name, value: picture) in pictureByName.entries) {
          await customStatement(
              "UPDATE categories SET icon = ? WHERE lower(name) = ? AND (icon IS NULL OR icon IN ('other', 'food', 'transport', 'shopping', 'health'))",
              [picture, name]);
        }
        for (final (name, isIncome, picture) in newCategories) {
          // Whoever typed it in Arabic has it already too.
          await customStatement(
              'INSERT INTO categories (workspace_id, name, icon, is_income) SELECT id, ?, ?, ? FROM workspaces w '
              'WHERE NOT EXISTS (SELECT 1 FROM categories WHERE workspace_id = w.id AND is_income = ? AND lower(name) IN (?, ?))',
              [name, picture, isIncome ? 1 : 0, isIncome ? 1 : 0, name.toLowerCase(), ar[name] ?? '']);
        }
        await customStatement("INSERT INTO settings (key, value) VALUES ('categories16', '1')");
      });

  /// Version 1 had a second workspace for staff. It goes, with its accounts and
  /// transactions; the personal one stays as it is. Foreign keys are off during
  /// a migration, so nothing cascades. Backups get the same change on restore.
  Future<void> _dropStaffLedger(Migrator m, Schema2 schema) async {
    const staff = "workspace_id IN (SELECT id FROM workspaces WHERE kind = 'hr')";
    await customStatement('DELETE FROM goal_contributions WHERE goal_id IN (SELECT id FROM goals WHERE $staff)');
    for (final t in [
      'transactions', 'recurring_rules', 'budgets', 'debts', 'goals', 'assets', 'categories', 'accounts', //
    ]) {
      await customStatement('DELETE FROM $t WHERE $staff');
    }
    await customStatement("DELETE FROM workspaces WHERE kind = 'hr'");
    await customStatement("DELETE FROM settings WHERE key = 'workspaceId'");
    await m.alterTable(TableMigration(schema.transactions, newColumns: [schema.transactions.circleId]));
    await m.alterTable(TableMigration(schema.workspaces));
    for (final t in ['settlements', 'staff_entries', 'employees']) {
      await m.deleteTable(t);
    }
  }

  /// Settings about this phone rather than the user's money, and prices anyone can download.
  static const _keptOnReset = {'language', 'themeMode', 'flipToHide', 'checkUpdates', 'onlinePrices', 'findLogos', 'prices', 'pricesAt'};

  /// Deletes everything and leaves the app as it is on its first day, except for
  /// [_keptOnReset]. So reading of messages and the automatic backup are off after it.
  Future<void> startOver() async {
    await transaction(() async {
      final before = await settingsDao.readSettings();
      for (final t in allTables.toList().reversed) {
        await customStatement('DELETE FROM "${t.actualTableName}"');
      }
      await customStatement('DELETE FROM sqlite_sequence');
      await _seed();
      await addNewCategories();
      for (final MapEntry(:key, :value) in before.entries) {
        // 'ask' is about prices the user had typed, which are gone.
        if (_keptOnReset.contains(key) && value != 'ask') await settingsDao.put(key, value);
      }
    });
    markTablesUpdated(allTables);
    try {
      // Deleted rows can still be read in the file until this.
      await customStatement('VACUUM');
      await customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {
      // No space for a copy. The data is gone from the app all the same.
    }
  }

  Future<void> _seed() async {
    const expense = {
      'groceries': 'Groceries', 'food': 'Eating out', 'coffee': 'Coffee', 'transport': 'Transport', //
      'home': 'Rent & home', 'bills': 'Bills & utilities', 'phone': 'Phone & internet', 'shopping': 'Shopping',
      'health': 'Health', 'education': 'Education', 'fun': 'Entertainment', 'subscription': 'Subscriptions',
      'installment': 'Installments', 'family': 'Family & gifts', 'travel': 'Travel', 'other': 'Other',
    };
    const income = {'salary': 'Salary', 'store': 'Business', 'present': 'Gifts', 'income': 'Other income'};
    final ws = await into(workspaces).insert(WorkspacesCompanion.insert(name: 'Personal'));
    await into(accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'Cash', type: AccountType.cash, currency: 'EGP'));
    for (final (map, isIncome) in [(expense, false), (income, true)]) {
      for (final e in map.entries) {
        await into(categories).insert(CategoriesCompanion.insert(
            workspaceId: ws, name: e.value, icon: Value(e.key), isIncome: Value(isIncome)));
      }
    }
  }
}
