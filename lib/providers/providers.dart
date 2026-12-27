import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../repositories/hr_repository.dart';
import '../repositories/ledger_repository.dart';
import '../repositories/planning_repository.dart';
import '../repositories/settings_repository.dart';
import '../services/backup/backup_service.dart';
import '../services/reminder_service.dart';

final dbProvider = Provider<MintDatabase>((ref) {
  final db = MintDatabase();
  ref.onDispose(db.close);
  return db;
});

final ledgerProvider = Provider((ref) => LedgerRepository(ref.watch(dbProvider)));
final planningProvider = Provider((ref) => PlanningRepository(ref.watch(dbProvider), ref.watch(ledgerProvider)));
final hrProvider = Provider((ref) => HrRepository(ref.watch(dbProvider)));
final settingsRepoProvider = Provider((ref) => SettingsRepository(ref.watch(dbProvider)));
final backupProvider = Provider((ref) => BackupService(ref.watch(dbProvider)));
final reminderProvider = Provider((ref) => ReminderService());

// Settings

final _settingsStream = StreamProvider((ref) => ref.watch(dbProvider).settingsDao.watchSettings());
final settingsProvider = Provider((ref) => AppSettings(ref.watch(_settingsStream).value ?? const {}));
final _ratesStream = StreamProvider((ref) => ref.watch(dbProvider).settingsDao.watchRates());
final ratesProvider =
    Provider((ref) => Rates(ref.watch(settingsProvider).baseCurrency, ref.watch(_ratesStream).value ?? const {}));

/// Completes when the data that start-up work and the entry sheet read is loaded.
final settingsReadyProvider = FutureProvider((ref) async {
  await ref.watch(_settingsStream.future);
  await ref.watch(_ratesStream.future);
  await ref.watch(workspacesProvider.future);
  await ref.watch(accountsProvider.future);
});

/// Today at midnight. Refreshed when the app resumes, so screens left open
/// overnight roll over.
final todayProvider = NotifierProvider<TodayNotifier, DateTime>(TodayNotifier.new);

class TodayNotifier extends Notifier<DateTime> {
  @override
  DateTime build() => dayOf(DateTime.now());
  void refresh() => state = dayOf(DateTime.now());
}

// Workspace. Everything below is scoped to the active one.

final workspacesProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchWorkspaces());

/// Null only while the database opens.
final workspaceProvider = Provider<Workspace?>((ref) {
  final all = ref.watch(workspacesProvider).value ?? const [];
  final saved = ref.watch(settingsProvider.select((s) => s.workspaceId));
  return all.where((w) => w.id == saved).firstOrNull ?? all.firstOrNull;
});

final _ws = Provider((ref) => ref.watch(workspaceProvider)?.id ?? -1);
final isHrProvider = Provider((ref) => ref.watch(workspaceProvider)?.kind == WorkspaceKind.hr);

final accountsProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchAccounts(ref.watch(_ws)));
final balancesProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchBalances(ref.watch(_ws)));
final categoriesProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchCategories(ref.watch(_ws)));
final transactionsProvider = StreamProvider.autoDispose.family<List<Txn>, TxFilter>(
    (ref, filter) => ref.watch(dbProvider).ledgerDao.watchTransactions(ref.watch(_ws), filter));
final budgetsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchBudgets(ref.watch(_ws)));
final rulesProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchRules(ref.watch(_ws)));
final _debtsStream = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchDebts(ref.watch(_ws)));
final _debtTxns = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchDebtTransactions(ref.watch(_ws)));
final debtsProvider = Provider((ref) {
  final linked = ref.watch(_debtTxns).value ?? const [];
  return [for (final d in ref.watch(_debtsStream).value ?? const <Debt>[]) DebtStatus(d, linked)];
});
final assetsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchAssets(ref.watch(_ws)));
final goalsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchGoals(ref.watch(_ws)));
final contributionsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchContributions());

final employeesProvider = StreamProvider((ref) => ref.watch(dbProvider).hrDao.watchEmployees(ref.watch(_ws)));
final _entriesStream = StreamProvider((ref) => ref.watch(dbProvider).hrDao.watchEntries(ref.watch(_ws)));
final _settlementsStream = StreamProvider((ref) => ref.watch(dbProvider).hrDao.watchSettlements(ref.watch(_ws)));

/// Ledger lines grouped by employee id, newest first.
final staffLedgerProvider = Provider<Map<int, List<StaffEntryStatus>>>((ref) {
  final settlements = ref.watch(_settlementsStream).value ?? const [];
  final out = <int, List<StaffEntryStatus>>{};
  for (final e in ref.watch(_entriesStream).value ?? const <StaffEntry>[]) {
    out.putIfAbsent(e.employeeId, () => []).add(StaffEntryStatus(e, settlements));
  }
  return out;
});

final pendingSmsProvider = StreamProvider((ref) => ref.watch(dbProvider).settingsDao.watchPendingSms());

// Derived

final currentPeriodProvider = Provider(
    (ref) => Period.containing(ref.watch(todayProvider), ref.watch(settingsProvider.select((s) => s.monthStartDay))));

/// Transactions of the last 12 budget months, for charts and detection.
final historyProvider = StreamProvider((ref) {
  final p = ref.watch(currentPeriodProvider);
  return ref.watch(dbProvider).ledgerDao.watchTransactions(ref.watch(_ws), TxFilter(from: p.shift(-11).start));
});

final summaryProvider = Provider.family<Summary, Period>((ref, period) => Summary(
    (ref.watch(historyProvider).value ?? const []).where((t) => period.contains(t.date)), ref.watch(ratesProvider)));

final budgetStatusProvider = Provider.family<List<BudgetStatus>, Period>(
    (ref, period) => budgetStatuses(ref.watch(budgetsProvider).value ?? const [], ref.watch(summaryProvider(period))));

final upcomingProvider = Provider((ref) {
  final now = ref.watch(todayProvider);
  return upcomingItems(
    now: now,
    until: now.add(upcomingWindow),
    rules: ref.watch(rulesProvider).value ?? const [],
    debts: ref.watch(debtsProvider),
    accounts: ref.watch(accountsProvider).value ?? const [],
    balances: ref.watch(balancesProvider).value ?? const {},
    assets: ref.watch(assetsProvider).value ?? const [],
  );
});

/// What to remind about in all workspaces, updated on every relevant change.
/// Null when reminders are off.
final remindersProvider = StreamProvider<List<Upcoming>?>((ref) async* {
  if (!ref.watch(settingsProvider.select((s) => s.reminders))) {
    yield null;
    return;
  }
  final db = ref.watch(dbProvider);
  final planning = ref.watch(planningProvider);
  final today = ref.watch(todayProvider);
  yield await planning.upcomingEverywhere(today);
  final changes = db.tableUpdates(
      TableUpdateQuery.onAllTables([db.recurringRules, db.debts, db.transactions, db.accounts, db.assets]));
  await for (final _ in changes) {
    yield await planning.upcomingEverywhere(today);
  }
});

final suggestionsProvider = Provider((ref) => detectRecurring(
    ref.watch(historyProvider).value ?? const [], ref.watch(rulesProvider).value ?? const [], ref.watch(todayProvider)));

/// Net worth of the workspace in the base currency.
final netWorthProvider = Provider((ref) {
  final rates = ref.watch(ratesProvider);
  final balances = ref.watch(balancesProvider).value ?? const {};
  final cash = sumInBase([
    for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) (balances[a.id] ?? 0, a.currency),
  ], rates);
  final assets = sumInBase([
    for (final a in ref.watch(assetsProvider).value ?? const <Asset>[]) (assetValue(a), a.currency),
  ], rates);
  final debts = sumInBase([
    for (final d in ref.watch(debtsProvider))
      if (!d.isSettled)
        (d.debt.direction == DebtDirection.owedToMe ? d.remaining : -d.remaining, d.debt.currency),
  ], rates);
  return (
    cash: cash.total,
    assets: assets.total,
    debts: debts.total,
    total: cash.total + assets.total + debts.total,
    missing: {...cash.missing, ...assets.missing, ...debts.missing},
  );
});

extension RefDb on WidgetRef {
  int get workspaceId => read(workspaceProvider)!.id;
}

/// Lets app-level code (widget shortcut) open sheets.
final navigatorKey = GlobalKey<NavigatorState>();
