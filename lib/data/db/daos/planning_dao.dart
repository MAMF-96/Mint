import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'planning_dao.g.dart';

/// Budgets, recurring rules, debts, assets and goals.
@DriftAccessor(tables: [Budgets, RecurringRules, Debts, Assets, Goals, GoalContributions, Transactions])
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
}
