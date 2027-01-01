
import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show Intl;

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../repositories/capture_repository.dart';
import '../repositories/draft_repository.dart';
import '../repositories/ledger_repository.dart';
import '../repositories/planning_repository.dart';
import '../repositories/settings_repository.dart';
import '../services/capture.dart';
import '../services/backup/backup_service.dart';
import '../services/logo_service.dart';
import '../services/price_service.dart';
import '../services/reminder_service.dart';
import '../services/update_service.dart';
import '../widgets/common.dart' show dateLocale;

final dbProvider = Provider<MintDatabase>((ref) {
  final db = MintDatabase();
  ref.onDispose(db.close);
  return db;
});

final ledgerProvider = Provider((ref) => LedgerRepository(ref.watch(dbProvider)));
final planningProvider = Provider((ref) => PlanningRepository(ref.watch(dbProvider), ref.watch(ledgerProvider)));
final draftsRepoProvider =
    Provider((ref) => DraftRepository(ref.watch(dbProvider), ref.watch(ledgerProvider), ref.watch(planningProvider)));
final logoServiceProvider = Provider((ref) => LogoService(ref.watch(dbProvider)));

/// The logos the user found, as they are kept.
final logosProvider = Provider((ref) => ref.watch(_settingsStream.select((s) => s.value?['logos'])));

final onlinePricesProvider = Provider((ref) => PriceService(ref.watch(dbProvider), ref.watch(planningProvider)));
final settingsRepoProvider = Provider((ref) => SettingsRepository(ref.watch(dbProvider)));
final captureProvider = Provider((ref) => CaptureRepository(ref.watch(dbProvider)));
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
  await ref.watch(_workspaceStream.future);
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

/// True while the settings load too, so hidden amounts never flash at start.
/// Sets [hideAmounts] itself: whatever watches this then formats correctly.
final hideAmountsProvider = Provider((ref) =>
    hideAmounts = ref.watch(_settingsStream.select((s) => s.value == null || s.value!['hideAmounts'] == 'true')));

/// The app's language. Sets [useArabic] itself, as [hideAmountsProvider] does.
final arabicProvider = Provider((ref) {
  useArabic = ref.watch(settingsProvider.select((s) => s.arabic));
  // For a DateFormat made without dateFormat().
  Intl.defaultLocale = dateLocale;
  return useArabic;
});

/// Whether all that widgets and alerts count with is loaded. Half of it could raise a false alarm.
final loadedProvider = Provider((ref) =>
    ref.watch(workspaceProvider) != null &&
    [
      _settingsStream, _ratesStream, accountsProvider, balancesProvider, historyProvider, refundsProvider, partsProvider, txnTagsProvider, budgetsProvider, budgetGroupsProvider, rulesProvider, //
      _debtsStream, _debtTxns, _circlesStream, _circleTxns, assetsProvider, warrantiesProvider, goalsProvider,
      contributionsProvider, goalSourcesProvider,
    ].every((p) => ref.watch(p.select((v) => v.hasValue && !v.isLoading))));

// Data

final _workspaceStream = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchWorkspace());

/// Null only while the database opens.
final workspaceProvider = Provider<Workspace?>((ref) => ref.watch(_workspaceStream).value);

/// Why the data cannot be opened, if it cannot.
final openErrorProvider = Provider<Object?>((ref) => ref.watch(_workspaceStream).error);
final _ws = Provider((ref) => ref.watch(workspaceProvider)?.id ?? -1);

final accountsProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchAccounts(ref.watch(_ws)));
final balancesProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchBalances(ref.watch(_ws)));
final categoriesProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchCategories(ref.watch(_ws)));
final transactionsProvider = StreamProvider.autoDispose.family<List<Txn>, TxFilter>(
    (ref, filter) => ref.watch(dbProvider).ledgerDao.watchTransactions(ref.watch(_ws), filter));
final budgetsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchBudgets(ref.watch(_ws)));
final budgetGroupsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchBudgetGroups());
final rulesProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchRules(ref.watch(_ws)));
final _debtsStream = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchDebts(ref.watch(_ws)));
final _debtTxns = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchDebtTransactions(ref.watch(_ws)));
final debtsProvider = Provider((ref) {
  final linked = ref.watch(_debtTxns).value ?? const [];
  return [for (final d in ref.watch(_debtsStream).value ?? const <Debt>[]) DebtStatus(d, linked)];
});
final _circlesStream = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchCircles(ref.watch(_ws)));
final _circleTxns = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchCircleTransactions(ref.watch(_ws)));
final circlesProvider = Provider((ref) {
  final linked = ref.watch(_circleTxns).value ?? const [];
  return [for (final c in ref.watch(_circlesStream).value ?? const <Circle>[]) CircleStatus(c, linked)];
});
final warrantiesProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchWarranties(ref.watch(_ws)));
final assetsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchAssets(ref.watch(_ws)));
final goalsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchGoals(ref.watch(_ws)));
final contributionsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchContributions());

/// What each asset was over time, oldest first.
final assetPointsProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchAssetPoints());
final goalSourcesProvider = StreamProvider((ref) => ref.watch(dbProvider).planningDao.watchGoalSources());
final refundsProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchRefunds());
final partsProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchParts());
final tagsProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchTags(ref.watch(_ws)));

/// The tags of each transaction that has any.
final txnTagsProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchTxnTags());
final templatesProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchTemplates(ref.watch(_ws)));

/// Transactions with a receipt photo.
final photoIdsProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchPhotoIds());
final firstDateProvider = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchFirstDate(ref.watch(_ws)));

final pendingSmsProvider = StreamProvider((ref) => ref.watch(dbProvider).settingsDao.watchPendingSms());

/// Money sent or received whose other end may be another account of the user, newest
/// first, with the account where the same amount moved the other way. Two that may be
/// one transfer are asked about once. One that stayed in its bank is not asked about when the
/// user has no other account there.
final transferQuestionsProvider = Provider<List<({Txn txn, Account? likely})>>((ref) {
  final ids = ref.watch(settingsProvider.select((s) => s.askTransfers.join(',')));
  if (ids.isEmpty) return const [];
  final asked = {for (final id in ids.split(',')) int.parse(id)};
  final oneBank = ref.watch(settingsProvider).oneBank;
  // One question at a time about each: its account first.
  final unsure = {for (final q in ref.watch(accountQuestionsProvider)) for (final t in q.txns) t.id};
  final waiting = readCaptures(
      items: ref.watch(pendingSmsProvider).value ?? const [],
      accounts: ref.watch(accountsProvider).value ?? const [],
      rules: ref.watch(captureRulesProvider).value ?? const [],
      senders: ref.watch(settingsProvider).smsSenders,
      txns: const []);
  final accounts = {for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) a.id: a};
  final open = [
    for (final t in ref.watch(historyProvider).value ?? const <Txn>[])
      if (asked.contains(t.id) && !unsure.contains(t.id) && (t.type == TxType.expense || t.type == TxType.income) && t.accountId != null) t,
  ]..sort((a, b) => b.date.compareTo(a.date));
  final result = <({Txn txn, Account? likely})>[], told = <int>{};
  for (final t in open) {
    if (told.contains(t.id)) continue;
    final end = open.where((x) => !told.contains(x.id) && isOtherEndOf(x, t)).firstOrNull;
    if (end != null) told.add(end.id);
    final likely = end == null ? otherEnd(t, waiting)?.side : accounts[end.accountId], own = accounts[t.accountId];
    if (likely == null && own != null && oneBank.contains(t.id) && !accounts.values.any((a) => mayShareBank(own, a))) continue;
    result.add((txn: t, likely: likely));
  }
  return result;
});

/// Bank messages recorded in the likeliest account, newest first: those that one answer settles together.
typedef AccountQuestion = ({List<Txn> txns, String key, Account likely});
final accountQuestionsProvider = Provider<List<AccountQuestion>>((ref) {
  final asked = ref.watch(settingsProvider).askAccounts;
  if (asked.isEmpty) return const [];
  final accounts = [for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) if (!a.archived) a];
  final groups = <String, List<Txn>>{};
  for (final t in ref.watch(historyProvider).value ?? const <Txn>[]) {
    final q = asked[t.id];
    // Moved by hand since: that was the answer.
    if (q == null || t.accountId != q.account) continue;
    groups.putIfAbsent(q.key.isEmpty ? '${t.id}' : q.key, () => []).add(t);
  }
  return [
    for (final txns in groups.values)
      if (asked[txns.first.id]!.key case final key)
        if ((key.startsWith('#') ? matchAccount(accounts, key.substring(1)) : null) ?? accounts.where((a) => a.id == txns.first.accountId).firstOrNull case final likely?)
          (txns: txns..sort((a, b) => b.date.compareTo(a.date)), key: key, likely: likely),
  ]..sort((a, b) => b.txns.first.date.compareTo(a.txns.first.date));
});
final captureRulesProvider = StreamProvider((ref) => ref.watch(captureProvider).watchRules());

// Derived

final currentPeriodProvider = Provider(
    (ref) => Period.containing(ref.watch(todayProvider), ref.watch(settingsProvider.select((s) => s.monthStartDay))));

/// Transactions of the last 12 budget months, for charts and detection.
final historyProvider = StreamProvider((ref) {
  final p = ref.watch(currentPeriodProvider);
  return ref.watch(dbProvider).ledgerDao.watchTransactions(ref.watch(_ws), TxFilter(from: p.shift(-11).start));
});

/// [historyProvider] as it counts in reports: see [countedTxns].
final countedProvider = Provider((ref) => countedTxns(ref.watch(historyProvider).value ?? const [],
    ref.watch(refundsProvider).value ?? const [], ref.watch(partsProvider).value ?? const []));

final summaryProvider = Provider.family<Summary, Period>((ref, period) => Summary(
    ref.watch(countedProvider).where((t) => period.contains(t.date)), ref.watch(ratesProvider)));

final _spendingSince = StreamProvider.autoDispose.family<List<Txn>, DateTime>((ref, from) =>
    ref.watch(dbProvider).ledgerDao.watchTransactions(ref.watch(_ws), TxFilter(types: const {TxType.expense}, from: from)));

/// What counts as spending since [from], which may be before the months in [countedProvider].
final _countedSince = Provider.autoDispose.family<List<Txn>, DateTime>((ref, from) =>
    from.isBefore(ref.watch(currentPeriodProvider).shift(-11).start)
        ? countedTxns(ref.watch(_spendingSince(from)).value ?? const [], ref.watch(refundsProvider).value ?? const [],
            ref.watch(partsProvider).value ?? const [])
        : ref.watch(countedProvider));

/// What the budget with this id has left over from the months before the period.
final carryProvider = Provider.family<int, (int, Period)>((ref, key) {
  final all = ref.watch(budgetsProvider).value ?? const <Budget>[];
  final budget = all.where((b) => b.id == key.$1).firstOrNull;
  if (budget?.rolloverFrom == null) return 0;
  final startDay = ref.watch(settingsProvider.select((s) => s.monthStartDay));
  final txns = ref.watch(_countedSince(Period.containing(budget!.rolloverFrom!, startDay).start));
  final rates = ref.watch(ratesProvider);
  final groups = ref.watch(budgetGroupsProvider).value ?? const {};
  return carryInto(budget, key.$2,
      startDay: startDay, all: all, spent: (m) => spentOn(budget, Summary(txns.where((t) => m.contains(t.date)), rates), groups));
});

final budgetStatusProvider = Provider.family<List<BudgetStatus>, Period>(
    (ref, period) => budgetStatuses(budgetsFor(ref.watch(budgetsProvider).value ?? const [], period), ref.watch(summaryProvider(period)),
        ref.watch(budgetGroupsProvider).value ?? const {},
        (b) => b.rolloverFrom == null ? 0 : ref.watch(carryProvider((b.id, period)))));

/// Budgets that are not for a month, by when they start.
final dateBudgetsProvider = Provider<List<BudgetStatus>>((ref) {
  final groups = ref.watch(budgetGroupsProvider).value;
  final tags = ref.watch(txnTagsProvider).value;
  if (groups == null || tags == null) return const [];
  final today = ref.watch(todayProvider);
  final rates = ref.watch(ratesProvider);
  return [
    for (final b in ref.watch(budgetsProvider).value ?? const <Budget>[])
      if (budgetWindow(b, today) case final window?)
        () {
          final members = groups[b.id] ?? const <int>{};
          final spending = Summary([
            for (final t in ref.watch(_countedSince(window.start)))
              if (t.type.isExpense && window.contains(t.date) &&
                  (b.tagId == null || (tags[t.id]?.contains(b.tagId) ?? false)) &&
                  (members.isEmpty || members.contains(t.categoryId)))
                t,
          ], rates);
          return BudgetStatus(b, spending.expense, window: window, missingRates: spending.missingRates);
        }(),
  ]..sort((a, b) => a.window!.start.compareTo(b.window!.start));
});

final upcomingProvider = Provider((ref) => ref.watch(upcomingUntilProvider(ref.watch(todayProvider).add(upcomingWindow))));

/// What is easy to forget, told at the top of Home: zakat from a month before until it is
/// paid, and a warranty in its last two weeks, when the phone reminds of it too.
final homeRemindersProvider = Provider((ref) {
  final today = ref.watch(todayProvider), zakat = ref.watch(zakatProvider);
  return [
    for (final u in ref.watch(upcomingProvider))
      if (switch (u.kind) {
        // Without a gold price nobody knows yet whether it is due.
        UpcomingKind.zakat => daysBetween(today, u.date) <= 30 && (zakat.nisab == null || zakat.due > 0),
        UpcomingKind.warranty => daysBetween(today, u.date) <= 14,
        _ => false,
      })
        u,
  ];
});

final upcomingUntilProvider = Provider.autoDispose.family<List<Upcoming>, DateTime>((ref, until) {
  final now = ref.watch(todayProvider);
  return upcomingItems(
    now: now,
    until: until,
    txns: ref.watch(historyProvider).value ?? const [],
    rules: ref.watch(rulesProvider).value ?? const [],
    debts: ref.watch(debtsProvider),
    accounts: ref.watch(accountsProvider).value ?? const [],
    balances: ref.watch(balancesProvider).value ?? const {},
    assets: ref.watch(assetsProvider).value ?? const [],
    circles: ref.watch(circlesProvider),
    warranties: ref.watch(warrantiesProvider).value ?? const [],
    rates: ref.watch(ratesProvider),
    zakat: switch (ref.watch(settingsProvider.select((s) => (s.zakatDue, s.baseCurrency)))) {
      (final due?, final base) => (date: due, amount: ref.watch(zakatProvider).due, currency: base),
      _ => null,
    },
  );
});

final zakatProvider = Provider((ref) {
  final s = ref.watch(settingsProvider);
  return Zakat(
    accounts: ref.watch(accountsProvider).value ?? const [],
    balances: ref.watch(balancesProvider).value ?? const {},
    assets: ref.watch(assetsProvider).value ?? const [],
    debts: ref.watch(debtsProvider),
    circles: ref.watch(circlesProvider),
    rates: ref.watch(ratesProvider),
    goldPrice: s.goldPrice,
    skip: s.zakatSkip,
    paid: [for (final t in ref.watch(historyProvider).value ?? const <Txn>[]) if (s.zakatPaid.contains(t.id)) ?ref.watch(ratesProvider).valueOf(t)].fold(0, (a, b) => a + b),
  );
});

final forecastProvider = Provider((ref) {
  final today = ref.watch(todayProvider);
  return forecast(
    accounts: ref.watch(accountsProvider).value ?? const [],
    balances: ref.watch(balancesProvider).value ?? const {},
    upcoming: ref.watch(upcomingProvider),
    rules: ref.watch(rulesProvider).value ?? const [],
    txns: ref.watch(countedProvider),
    assets: ref.watch(assetsProvider).value ?? const [],
    rates: ref.watch(ratesProvider),
    today: today,
    until: today.add(upcomingWindow),
  );
});

/// What to remind about, updated on every relevant change.
/// Null when reminders are off.
final remindersProvider = StreamProvider<List<Upcoming>?>((ref) async* {
  if (!ref.watch(settingsProvider.select((s) => s.reminders))) {
    yield null;
    return;
  }
  final db = ref.watch(dbProvider);
  final planning = ref.watch(planningProvider);
  final today = ref.watch(todayProvider);
  yield await planning.upcoming(today);
  final changes = db.tableUpdates(
      TableUpdateQuery.onAllTables([
    db.recurringRules, db.debts, db.transactions, db.accounts, db.assets, db.circles, db.warranties, db.settings, //
  ]));
  await for (final _ in changes) {
    yield await planning.upcoming(today);
  }
});

/// Every notification to schedule, and when. Null while the reminders load.
final reminderPlanProvider = Provider<ReminderPlan?>((ref) {
  final items = ref.watch(remindersProvider);
  final (minutes, days, weekly) =
      ref.watch(settingsProvider.select((s) => (s.reminderMinutes, s.reminderDays, s.weeklyDay)));
  ref.watch(arabicProvider);
  // A new list, so a change of language alone also counts as a new plan.
  return items.hasValue ? (items: [...?items.value], minutes: minutes, daysBefore: days, weeklyDay: weekly) : null;
});

// Long enough to see three yearly charges.
final _pastSpending = StreamProvider((ref) => ref.watch(dbProvider).ledgerDao.watchTransactions(
    ref.watch(_ws), TxFilter(types: const {TxType.expense}, from: ref.watch(currentPeriodProvider).shift(-25).start)));

final suggestionsProvider = Provider((ref) => detectRecurring(
    countedTxns(ref.watch(_pastSpending).value ?? const [], ref.watch(refundsProvider).value ?? const []),
    ref.watch(rulesProvider).value ?? const [], ref.watch(todayProvider),
    icons: {for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) c.id: c.icon},
    declined: ref.watch(settingsProvider).notRepeats,
    links: ref.watch(settingsProvider).repeatLinks));

/// The open accounts in the order the user gave them on Home.
final homeAccountsProvider = Provider((ref) {
  final order = ref.watch(settingsProvider.select((s) => s.accountOrder.join(','))).split(',');
  final open = [for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) if (!a.archived) a];
  int place(Account a) => switch (order.indexOf('${a.id}')) { -1 => order.length, final i => i };
  return [...open]..sort((a, b) => place(a) != place(b) ? place(a) - place(b) : open.indexOf(a) - open.indexOf(b));
});

/// Net worth in the base currency. [money] is what can be spent, [owed] is what
/// credit cards are owed, and [total] leaves out the parts turned off.
final netWorthProvider = Provider((ref) {
  final rates = ref.watch(ratesProvider);
  final skip = ref.watch(settingsProvider.select((s) => s.worthSkip.map((p) => p.name).join(','))).split(',');
  final cash = moneyIn(
      ref.watch(accountsProvider).value ?? const [], ref.watch(balancesProvider).value ?? const {}, rates);
  final assets = ref.watch(assetsProvider).value ?? const <Asset>[];
  final [savings, property] = [
    for (final part in [WorthPart.savings, WorthPart.property])
      sumInBase([for (final a in assets) if (a.kind.part == part) (assetValue(a), a.currency)], rates),
  ];
  final open = ref.watch(debtsProvider).where((d) => !d.isSettled);
  final circles = ref.watch(circlesProvider);
  final lent = sumInBase([
    for (final d in open) if (d.debt.direction == DebtDirection.owedToMe) (d.remaining, d.debt.currency),
    for (final c in circles) if (c.balance > 0) (c.balance, c.circle.currency),
  ], rates);
  final loans = sumInBase([for (final d in open) if (d.debt.direction != DebtDirection.owedToMe) (d.remaining, d.debt.currency)], rates);
  final shares = sumInBase([for (final c in circles) if (c.balance < 0) (-c.balance, c.circle.currency)], rates);
  final parts = {
    WorthPart.money: cash.money + cash.overpaid - cash.owed,
    WorthPart.savings: savings.total,
    WorthPart.property: property.total,
    WorthPart.debts: lent.total - loans.total - shares.total,
  };
  bool counts(WorthPart p) => !skip.contains(p.name);
  return (
    // What is had and what is owed, which make [total] together.
    has: {
      if (counts(WorthPart.money)) WorthLine.accounts: cash.money + cash.overpaid + cash.below,
      if (counts(WorthPart.savings)) WorthLine.savings: savings.total,
      if (counts(WorthPart.property)) WorthLine.property: property.total,
      if (counts(WorthPart.debts)) WorthLine.lent: lent.total,
    },
    owes: {
      if (counts(WorthPart.money)) ...{WorthLine.overdrawn: cash.below, WorthLine.cards: cash.owed},
      if (counts(WorthPart.debts)) ...{WorthLine.loans: loans.total, WorthLine.circles: shares.total},
    },
    money: cash.money,
    owed: cash.owed,
    parts: parts,
    total: parts.entries.fold(0, (s, e) => skip.contains(e.key.name) ? s : s + e.value),
    missing: {...cash.missing, ...savings.missing, ...property.missing, ...lent.missing, ...loans.missing, ...shares.missing},
  );
});

extension RefDb on WidgetRef {
  int get workspaceId => read(workspaceProvider)!.id;
}

/// Lets app-level code (widget shortcut) open sheets.
final navigatorKey = GlobalKey<NavigatorState>();

/// A newer Mint on GitHub, or null. Asked once each time the app starts.
final updateProvider = FutureProvider((ref) async {
  await ref.watch(settingsReadyProvider.future);
  if (!ref.watch(settingsProvider.select((s) => s.checkUpdates))) return null;
  try {
    return await UpdateService.newer();
  } catch (_) {
    return null; // No connection. The next start asks again.
  }
});

/// Which part of a tab is shown, by the tab's name. Kept until Mint closes.
final tabViewProvider = NotifierProvider.family<TabView, int, String>((_) => TabView());

class TabView extends Notifier<int> {
  @override
  int build() => 0;
  void show(int view) => state = view;
}
