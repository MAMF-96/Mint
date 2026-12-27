import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../models/enums.dart';
import 'daos/hr_dao.dart';
import 'daos/ledger_dao.dart';
import 'daos/planning_dao.dart';
import 'daos/settings_dao.dart';
import 'tables.dart';

export '../../models/enums.dart';

part 'database.g.dart';

@DriftDatabase(
  // Parents before children: restore inserts in this order.
  tables: [
    Workspaces, Accounts, Categories, Employees, StaffEntries, Settlements, Debts, //
    RecurringRules, Transactions, Budgets, Assets, Goals, GoalContributions, //
    ExchangeRates, Settings, SmsItems,
  ],
  daos: [LedgerDao, PlanningDao, HrDao, SettingsDao],
)
class MintDatabase extends _$MintDatabase {
  MintDatabase([QueryExecutor? executor]) : super(executor ?? driftDatabase(name: 'mint'));

  @override
  int get schemaVersion => 1;

  /// To change the schema: edit tables.dart, bump [schemaVersion], run
  /// `dart run drift_dev make-migrations`, then add the step below.
  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seed();
        },
        onUpgrade: (m, from, to) async {
          // if (from < 2) await m.addColumn(accounts, accounts.newColumn);
          throw UnsupportedError('No migration from schema $from to $to');
        },
        beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
      );

  Future<void> _seed() async {
    const personal = {
      'groceries': 'Groceries', 'food': 'Eating out', 'coffee': 'Coffee', 'transport': 'Transport', //
      'home': 'Rent & home', 'bills': 'Bills & utilities', 'phone': 'Phone & internet', 'shopping': 'Shopping',
      'health': 'Health', 'education': 'Education', 'fun': 'Entertainment', 'subscription': 'Subscriptions',
      'installment': 'Installments', 'family': 'Family & gifts', 'travel': 'Travel', 'other': 'Other',
    };
    const hr = {
      'salary': 'Salaries', 'staff': 'Staff expenses', 'office': 'Office', 'transport': 'Transport', 'other': 'Other', //
    };
    Future<void> add(String name, WorkspaceKind kind, Map<String, String> expense, Map<String, String> income) async {
      final ws = await into(workspaces).insert(WorkspacesCompanion.insert(name: name, kind: kind));
      await into(accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: 'Cash', type: AccountType.cash, currency: 'EGP'));
      for (final (map, isIncome) in [(expense, false), (income, true)]) {
        for (final e in map.entries) {
          await into(categories).insert(CategoriesCompanion.insert(
              workspaceId: ws, name: e.value, icon: Value(e.key), isIncome: Value(isIncome)));
        }
      }
    }

    await add('Personal', WorkspaceKind.personal, personal,
        {'salary': 'Salary', 'business': 'Business', 'gift': 'Gifts', 'other': 'Other income'});
    await add('HR', WorkspaceKind.hr, hr, {'business': 'Funding', 'other': 'Other income'});
  }
}
