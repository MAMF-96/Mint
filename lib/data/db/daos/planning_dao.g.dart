// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'planning_dao.dart';

// ignore_for_file: type=lint
mixin _$PlanningDaoMixin on DatabaseAccessor<MintDatabase> {
  $WorkspacesTable get workspaces => attachedDatabase.workspaces;
  $CategoriesTable get categories => attachedDatabase.categories;
  $BudgetsTable get budgets => attachedDatabase.budgets;
  $AccountsTable get accounts => attachedDatabase.accounts;
  $RecurringRulesTable get recurringRules => attachedDatabase.recurringRules;
  $DebtsTable get debts => attachedDatabase.debts;
  $AssetsTable get assets => attachedDatabase.assets;
  $GoalsTable get goals => attachedDatabase.goals;
  $GoalContributionsTable get goalContributions =>
      attachedDatabase.goalContributions;
  $EmployeesTable get employees => attachedDatabase.employees;
  $StaffEntriesTable get staffEntries => attachedDatabase.staffEntries;
  $SettlementsTable get settlements => attachedDatabase.settlements;
  $TransactionsTable get transactions => attachedDatabase.transactions;
  PlanningDaoManager get managers => PlanningDaoManager(this);
}

class PlanningDaoManager {
  final _$PlanningDaoMixin _db;
  PlanningDaoManager(this._db);
  $$WorkspacesTableTableManager get workspaces =>
      $$WorkspacesTableTableManager(_db.attachedDatabase, _db.workspaces);
  $$CategoriesTableTableManager get categories =>
      $$CategoriesTableTableManager(_db.attachedDatabase, _db.categories);
  $$BudgetsTableTableManager get budgets =>
      $$BudgetsTableTableManager(_db.attachedDatabase, _db.budgets);
  $$AccountsTableTableManager get accounts =>
      $$AccountsTableTableManager(_db.attachedDatabase, _db.accounts);
  $$RecurringRulesTableTableManager get recurringRules =>
      $$RecurringRulesTableTableManager(
        _db.attachedDatabase,
        _db.recurringRules,
      );
  $$DebtsTableTableManager get debts =>
      $$DebtsTableTableManager(_db.attachedDatabase, _db.debts);
  $$AssetsTableTableManager get assets =>
      $$AssetsTableTableManager(_db.attachedDatabase, _db.assets);
  $$GoalsTableTableManager get goals =>
      $$GoalsTableTableManager(_db.attachedDatabase, _db.goals);
  $$GoalContributionsTableTableManager get goalContributions =>
      $$GoalContributionsTableTableManager(
        _db.attachedDatabase,
        _db.goalContributions,
      );
  $$EmployeesTableTableManager get employees =>
      $$EmployeesTableTableManager(_db.attachedDatabase, _db.employees);
  $$StaffEntriesTableTableManager get staffEntries =>
      $$StaffEntriesTableTableManager(_db.attachedDatabase, _db.staffEntries);
  $$SettlementsTableTableManager get settlements =>
      $$SettlementsTableTableManager(_db.attachedDatabase, _db.settlements);
  $$TransactionsTableTableManager get transactions =>
      $$TransactionsTableTableManager(_db.attachedDatabase, _db.transactions);
}
