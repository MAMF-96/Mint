import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'planning_dao.g.dart';

/// Budgets, recurring rules, debts, assets, goals and what else is tracked.
@DriftAccessor(tables: [Budgets, RecurringRules, Debts, Assets, Goals, GoalContributions, Transactions, Circles, PriceItems, PricePoints, Warranties, WarrantyPhotos])
class PlanningDao extends DatabaseAccessor<MintDatabase> with _$PlanningDaoMixin {
  PlanningDao(super.db);

  Stream<List<Budget>> watchBudgets(int ws) => (select(budgets)..where((b) => b.workspaceId.equals(ws))).watch();

  /// Replaces the limit for this category (null = whole month).
  Future<void> setBudget(int ws, int? categoryId, int amount, int alertPercent) => transaction(() async {
        await (delete(budgets)..where((b) => b.workspaceId.equals(ws) & b.categoryId.equalsNullable(categoryId))).go();
        if (amount > 0) {
          await into(budgets).insert(BudgetsCompanion.insert(
              workspaceId: ws, categoryId: Value(categoryId), amount: amount, alertPercent: Value(alertPercent)));
        }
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
