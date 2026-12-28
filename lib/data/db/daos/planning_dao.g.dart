// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'planning_dao.dart';

// ignore_for_file: type=lint
mixin _$PlanningDaoMixin on DatabaseAccessor<MintDatabase> {
  $WorkspacesTable get workspaces => attachedDatabase.workspaces;
  $CategoriesTable get categories => attachedDatabase.categories;
  $TagsTable get tags => attachedDatabase.tags;
  $BudgetsTable get budgets => attachedDatabase.budgets;
  $AccountsTable get accounts => attachedDatabase.accounts;
  $RecurringRulesTable get recurringRules => attachedDatabase.recurringRules;
  $DebtsTable get debts => attachedDatabase.debts;
  $AssetsTable get assets => attachedDatabase.assets;
  $GoalsTable get goals => attachedDatabase.goals;
  $GoalContributionsTable get goalContributions =>
      attachedDatabase.goalContributions;
  $CirclesTable get circles => attachedDatabase.circles;
  $TransactionsTable get transactions => attachedDatabase.transactions;
  $PriceItemsTable get priceItems => attachedDatabase.priceItems;
  $PricePointsTable get pricePoints => attachedDatabase.pricePoints;
  $WarrantiesTable get warranties => attachedDatabase.warranties;
  $WarrantyPhotosTable get warrantyPhotos => attachedDatabase.warrantyPhotos;
  PlanningDaoManager get managers => PlanningDaoManager(this);
}

class PlanningDaoManager {
  final _$PlanningDaoMixin _db;
  PlanningDaoManager(this._db);
  $$WorkspacesTableTableManager get workspaces =>
      $$WorkspacesTableTableManager(_db.attachedDatabase, _db.workspaces);
  $$CategoriesTableTableManager get categories =>
      $$CategoriesTableTableManager(_db.attachedDatabase, _db.categories);
  $$TagsTableTableManager get tags =>
      $$TagsTableTableManager(_db.attachedDatabase, _db.tags);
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
  $$CirclesTableTableManager get circles =>
      $$CirclesTableTableManager(_db.attachedDatabase, _db.circles);
  $$TransactionsTableTableManager get transactions =>
      $$TransactionsTableTableManager(_db.attachedDatabase, _db.transactions);
  $$PriceItemsTableTableManager get priceItems =>
      $$PriceItemsTableTableManager(_db.attachedDatabase, _db.priceItems);
  $$PricePointsTableTableManager get pricePoints =>
      $$PricePointsTableTableManager(_db.attachedDatabase, _db.pricePoints);
  $$WarrantiesTableTableManager get warranties =>
      $$WarrantiesTableTableManager(_db.attachedDatabase, _db.warranties);
  $$WarrantyPhotosTableTableManager get warrantyPhotos =>
      $$WarrantyPhotosTableTableManager(
        _db.attachedDatabase,
        _db.warrantyPhotos,
      );
}
