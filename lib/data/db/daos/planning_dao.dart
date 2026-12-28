import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'planning_dao.g.dart';

/// Budgets, recurring rules, debts, assets, goals and what else is tracked.
@DriftAccessor(tables: [Budgets, RecurringRules, Debts, Assets, Goals, GoalContributions, Transactions, Circles, PriceItems, PricePoints, Warranties, WarrantyPhotos])
class PlanningDao extends DatabaseAccessor<MintDatabase> with _$PlanningDaoMixin {
  PlanningDao(super.db);

  Stream<List<Budget>> watchBudgets(int ws) => (select(budgets)..where((b) => b.workspaceId.equals(ws))).watch();

  /// Replaces the limit for this category (null = whole month), for every month
  /// or only for the one that starts on [month].
  Future<void> setBudget(int ws, int? categoryId, int amount, int alertPercent,
          {DateTime? month, DateTime? rolloverFrom, int carried = 0}) =>
      transaction(() async {
        await (delete(budgets)
              ..where((b) => b.workspaceId.equals(ws) & b.categoryId.equalsNullable(categoryId) & b.name.isNull() & b.month.equalsNullable(month)))
            .go();
        if (amount > 0) {
          await into(budgets).insert(BudgetsCompanion.insert(
              workspaceId: ws, categoryId: Value(categoryId), amount: amount, alertPercent: Value(alertPercent), month: Value(month),
              rolloverFrom: Value(rolloverFrom), carried: Value(carried)));
        }
      });

  /// The categories of each budget group, by budget id.
  Stream<Map<int, Set<int>>> watchBudgetGroups() => select(attachedDatabase.budgetCategories).watch().map((rows) {
        final out = <int, Set<int>>{};
        for (final r in rows) {
          (out[r.budgetId] ??= {}).add(r.categoryId);
        }
        return out;
      });

  /// Adds a budget over several categories, or replaces the group [id]. With a
  /// [start] it is for other dates than a month, and may have no categories.
  Future<void> saveBudgetGroup(int ws, String name, Set<int> categoryIds, int amount, int alertPercent,
          {int? id, DateTime? start, DateTime? lastDay, Frequency? every, int? tagId, DateTime? rolloverFrom, int carried = 0}) =>
      transaction(() async {
        final row = BudgetsCompanion.insert(
            workspaceId: ws, name: Value(name), amount: amount, alertPercent: Value(alertPercent), start: Value(start),
            lastDay: Value(lastDay), every: Value(every), tagId: Value(tagId), rolloverFrom: Value(rolloverFrom), carried: Value(carried));
        final links = attachedDatabase.budgetCategories;
        final int group;
        if (id == null) {
          group = await into(budgets).insert(row);
        } else {
          group = id;
          await (update(budgets)..where((b) => b.id.equals(id))).write(row);
          await (delete(links)..where((l) => l.budgetId.equals(id))).go();
        }
        for (final c in categoryIds) {
          await into(links).insert(BudgetCategoriesCompanion.insert(budgetId: group, categoryId: c));
        }
      });

  Future<void> deleteBudget(int id) => (delete(budgets)..where((b) => b.id.equals(id))).go();

  /// Deletes a category and the budgets about nothing else. One for other dates
  /// would cover all spending without its last category.
  Future<void> deleteCategory(int id) => transaction(() async {
        final links = attachedDatabase.budgetCategories;
        Expression<bool> covers(Budgets b, Expression<bool> which) =>
            b.id.isInQuery(selectOnly(links)..addColumns([links.budgetId])..where(which));
        await (delete(budgets)
              ..where((b) => b.start.isNotNull() & covers(b, links.categoryId.equals(id)) & covers(b, links.categoryId.equals(id).not()).not()))
            .go();
        await (delete(attachedDatabase.categories)..where((c) => c.id.equals(id))).go();
      });

  Stream<List<RecurringRule>> watchRules(int ws) =>
      (select(recurringRules)..where((r) => r.workspaceId.equals(ws))).watch();

  Stream<List<Debt>> watchDebts(int ws) => (select(debts)..where((d) => d.workspaceId.equals(ws))).watch();

  Stream<List<Txn>> watchDebtTransactions(int ws) => (select(transactions)
        ..where((t) => t.workspaceId.equals(ws) & t.debtId.isNotNull())
        ..orderBy([(t) => OrderingTerm.desc(t.date), (t) => OrderingTerm.desc(t.id)]))
      .watch();

  Stream<List<Asset>> watchAssets(int ws) => (select(assets)..where((a) => a.workspaceId.equals(ws))).watch();

  Stream<List<Goal>> watchGoals(int ws) => (select(goals)..where((g) => g.workspaceId.equals(ws))).watch();

  /// The assets and gam'eyas that count toward goals.
  Stream<List<GoalSource>> watchGoalSources() => select(attachedDatabase.goalSources).watch();

  /// Oldest first.
  Stream<List<AssetPoint>> watchAssetPoints() {
    final points = attachedDatabase.assetPoints;
    return (select(points)..orderBy([(p) => OrderingTerm(expression: p.date), (p) => OrderingTerm(expression: p.id)])).watch();
  }

  Stream<List<GoalContribution>> watchContributions() =>
      (select(goalContributions)..orderBy([(c) => OrderingTerm.desc(c.date), (c) => OrderingTerm.desc(c.id)])).watch();

  Stream<List<Circle>> watchCircles(int ws) => (select(circles)..where((c) => c.workspaceId.equals(ws))).watch();

  Stream<List<Txn>> watchCircleTransactions(int ws) => (select(transactions)
        ..where((t) => t.workspaceId.equals(ws) & t.circleId.isNotNull())
        ..orderBy([(t) => OrderingTerm.desc(t.date), (t) => OrderingTerm.desc(t.id)]))
      .watch();

  Stream<List<PriceItem>> watchPriceItems(int ws) =>
      (select(priceItems)..where((p) => p.workspaceId.equals(ws))).watch();

  Stream<List<PricePoint>> watchPricePoints() =>
      (select(pricePoints)..orderBy([(p) => OrderingTerm(expression: p.date), (p) => OrderingTerm(expression: p.id)])).watch();

  Stream<List<Warranty>> watchWarranties(int ws) => (select(warranties)
        ..where((w) => w.workspaceId.equals(ws))
        ..orderBy([(w) => OrderingTerm(expression: w.expires)]))
      .watch();

  Future<String?> warrantyPhoto(int id) async =>
      (await (select(warrantyPhotos)..where((p) => p.warrantyId.equals(id))).getSingleOrNull())?.jpeg;

  /// Adds or updates a warranty. A null [photo] removes the one it had.
  Future<void> saveWarranty(WarrantiesCompanion row, String? photo) => transaction(() async {
        final int id;
        if (row.id.present) {
          id = row.id.value;
          await (update(warranties)..where((w) => w.id.equals(id))).write(row);
        } else {
          id = await into(warranties).insert(row);
        }
        await (delete(warrantyPhotos)..where((p) => p.warrantyId.equals(id))).go();
        if (photo != null) {
          await into(warrantyPhotos).insert(WarrantyPhotosCompanion.insert(warrantyId: Value(id), jpeg: photo));
        }
      });
}
