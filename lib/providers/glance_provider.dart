import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/plans.dart';
import '../models/reports.dart';
import '../repositories/settings_repository.dart';
import '../services/auto_backup.dart';
import '../services/glance_native.dart';
import '../services/reminder_service.dart';
import '../widgets/common.dart';
import 'lock_provider.dart';
import 'providers.dart';

final autoBackupProvider =
    Provider((ref) => AutoBackup(ref.watch(dbProvider).settingsDao, ref.watch(backupProvider)));

/// What the home-screen widgets show, as JSON for Glance.kt. Null while that is not known yet.
final glanceProvider = Provider<String?>((ref) {
  final lock = ref.watch(lockProvider);
  if (lock.status == LockStatus.loading || !ref.watch(loadedProvider)) return null;
  // An unreadable PIN counts as a PIN.
  final hidden = (lock.hasPin || lock.status == LockStatus.storageError) &&
      !ref.watch(settingsProvider.select((s) => s.widgetAmounts));
  ref.watch(arabicProvider);
  ref.watch(hideAmountsProvider);
  return jsonEncode({
    'rtl': useArabic,
    'stale': 'Open Mint to update'.tr(),
    'hidden': 'Hidden. Tap to open Mint.'.tr(),
    if (!hidden) 'widgets': _widgets(ref),
  });
});

/// [from] and [until] bound the time a widget is true for: after that it says so instead.
Map<String, Object?> _widget(String tab, String title, DateTime from, DateTime until,
        {String? big, String? note, int? bar, int? mark, List<List<String>> rows = const []}) =>
    {
      'tab': tab, 'title': title, 'from': from.millisecondsSinceEpoch, 'until': until.millisecondsSinceEpoch, //
      'big': ?big, 'note': ?note, 'bar': ?bar, 'mark': ?mark, 'rows': rows,
    };

/// Keeps an amount in one piece inside Arabic text.
String _money(int minor, String currency) => '\u2066${formatMoney(minor, currency)}\u2069';

String? _missing(Set<String> currencies) => currencies.isEmpty
    ? null
    : '{c} not included. Set the exchange rate.'.tr({'c': currencies.join(', ')});

Map<String, Object?> _widgets(Ref ref) {
  final base = ref.watch(settingsProvider.select((s) => s.baseCurrency));
  final rates = ref.watch(ratesProvider);
  final today = ref.watch(todayProvider), period = ref.watch(currentPeriodProvider);
  final month = ref.watch(summaryProvider(period));
  final upcoming = ref.watch(upcomingProvider);
  final balances = ref.watch(balancesProvider).value ?? const {};
  final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
  DateTime dayAfter(DateTime d) => DateTime(d.year, d.month, d.day + 1);

  Map<String, Object?> safe() {
    final overall = ref
        .watch(budgetStatusProvider(period))
        .where((b) => b.budget.categoryId == null && b.budget.name == null)
        .firstOrNull;
    if (overall == null) {
      return _widget('Home', 'Safe to spend today'.tr(), today, period.end, note: 'Set a monthly budget in Mint'.tr());
    }
    final free = overall.remaining - billsBefore(period.end, upcoming, rates);
    final daysLeft = daysBetween(today, period.end);
    final spent = (overall.ratio * 100).round();
    return _widget(
        'Home',
        (free >= 0
                ? 'Safe to spend today'
                : overall.remaining < 0
                    ? 'Over your plan by'
                    : 'Bills will put you over by')
            .tr(),
        today,
        dayAfter(today),
        big: _money(
            free < 0 ? -free : safeToSpend(overall: overall, upcoming: upcoming, rates: rates, today: today, end: period.end),
            base),
        bar: spent.clamp(0, 100),
        mark: (100 * (1 - daysLeft / daysBetween(period.start, period.end))).round(),
        note: _missing({
              ...month.missingRates,
              for (final u in upcoming)
                if (u.isSpending && u.amount > 0 && u.date.isBefore(period.end) && rates.rateOf(u.currency) == null) u.currency,
            }) ??
            trCount(daysLeft, '{p}% spent, 1 day left', '{p}% spent, {n} days left', {'p': spent}));
  }

  Map<String, Object?> bills() {
    final next = [for (final u in upcoming) if (!u.incoming && u.kind != UpcomingKind.warranty) u].take(3).toList();
    final ahead = next.where((u) => !u.date.isBefore(today)).firstOrNull;
    return _widget('Plan', 'Next bills'.tr(), today,
        // Whether the next one was paid is not known after its day.
        ahead == null || next.first.date.isBefore(today) ? dayAfter(today) : dayAfter(ahead.date),
        note: next.isEmpty ? 'No bills coming up'.tr() : null,
        rows: [
          for (final u in next)
            [
              u.title.tr(),
              u.date.isBefore(today) ? 'Late, {d}'.tr({'d': shortDate(u.date)}) : shortDate(u.date),
              if (u.amount > 0) _money(u.amount, u.currency),
            ],
        ]);
  }

  Map<String, Object?> balance() {
    final cash = moneyIn(accounts, balances, rates);
    return _widget('Home', 'Balance'.tr(), today, period.end,
        big: _money(cash.money, base),
        note: _missing({...cash.missing, ...month.missingRates}),
        rows: [
          ['Spent this month'.tr(), '', _money(month.expense, base)],
          if (cash.owed > 0) ['You owe on cards'.tr(), '', _money(cash.owed, base)],
        ]);
  }

  Map<String, Object?> goal() {
    final contributions = ref.watch(contributionsProvider).value ?? const <GoalContribution>[];
    final open = <(Goal, int, String?)>[];
    for (final g in ref.watch(goalsProvider).value ?? const <Goal>[]) {
      if (g.deadline == null || g.deadline!.isBefore(today)) continue;
      final saved = goalSaved(g,
          contributions: contributions,
          sources: ref.watch(goalSourcesProvider).value ?? const [],
          assets: ref.watch(assetsProvider).value ?? const [],
          circles: ref.watch(circlesProvider),
          rates: rates);
      if (saved.total < g.target) open.add((g, saved.total, _missing(saved.missing)));
    }
    if (open.isEmpty) {
      return _widget('Plan', 'Goal'.tr(), today, period.end, note: 'Set a goal with a date in Mint'.tr());
    }
    final (g, saved, missing) = open.reduce((a, b) => a.$1.deadline!.isAfter(b.$1.deadline!) ? b : a);
    final percent = (saved * 100 / g.target).floor().clamp(0, 100);
    final until = dayAfter(g.deadline!);
    return _widget('Plan', g.name, today, until.isBefore(period.end) ? until : period.end,
        big: _money(saved, g.currency),
        bar: percent,
        note: missing ??
            '{p}% of {t}, by {d}'.tr({'p': percent, 't': _money(g.target, g.currency), 'd': shortDate(g.deadline!)}));
  }

  return {
    'safe': safe(),
    'bills': bills(),
    'balance': balance(),
    'accounts': _widget('Wealth', 'Accounts'.tr(), today, period.end, rows: [
      for (final a in accounts.where((a) => !a.archived).take(4)) [a.name.tr(), '', _money(balances[a.id] ?? 0, a.currency)],
    ]),
    'goal': goal(),
  };
}

/// An alert, and the [key] that keeps it from coming twice.
typedef DueAlert = ({Alert alert, String key, String body});

/// The monthly budgets and those for other dates that are running.
final alertBudgetsProvider = Provider<List<BudgetStatus>>((ref) {
  final today = ref.watch(todayProvider);
  return [
    ...ref.watch(budgetStatusProvider(ref.watch(currentPeriodProvider))),
    for (final b in ref.watch(dateBudgetsProvider)) if (b.window!.contains(today)) b,
  ];
});

String _stamp(DateTime start) => '${start.year}-${start.month}-${start.day}';

/// What to tell the user now, given what [sent] says was told. Each alert comes
/// once in a budget month, or in a budget's own dates. Texts carry no names or amounts.
List<DueAlert> dueAlerts({
  required AppSettings settings,
  required Period period,
  required Iterable<BudgetStatus> budgets,
  required List<(DateTime, int)>? line,
  required Iterable<Account> accounts,
  required Map<int, int> balances,
  required Set<String> sent,
}) {
  final out = <DueAlert>[];
  void add(Alert alert, String what, String body, [DateTime? since]) {
    final key = '${alert.name}:$what:${_stamp(since ?? period.start)}';
    if (!sent.contains(key)) out.add((alert: alert, key: key, body: body.tr()));
  }

  if (settings.budgetAlerts) {
    for (final b in budgets) {
      if (b.ratio >= 1) add(Alert.budget, '${b.budget.id}:full', 'A budget is used up. Open Mint to see it.', b.window?.start);
      if (b.ratio * 100 >= b.budget.alertPercent) {
        add(Alert.budget, '${b.budget.id}:near', 'A budget is close to its limit. Open Mint to see it.', b.window?.start);
      }
    }
  }
  if (settings.runOutAlerts && line != null && line.first.$2 >= 0 && line.any((d) => d.$2 < 0)) {
    add(Alert.runOut, '', 'At this pace it will not last. Open Mint to see when.');
  }
  if (settings.cardAlerts) {
    for (final a in accounts) {
      final limit = a.creditLimit ?? 0;
      if (!a.archived && limit > 0 && -(balances[a.id] ?? 0) * 10 >= limit * 9) {
        add(Alert.card, '${a.id}', 'You have used 90% of a card limit or more. Open Mint to see it.');
      }
    }
  }
  return out;
}

Future<void> _checkAlerts(Ref ref) async {
  if (!ref.read(loadedProvider)) return;
  final period = ref.read(currentPeriodProvider);
  final settings = ref.read(settingsProvider);
  final budgets = ref.read(alertBudgetsProvider);
  final due = dueAlerts(
    settings: settings,
    period: period,
    budgets: budgets,
    line: ref.read(forecastProvider)?.line,
    accounts: ref.read(accountsProvider).value ?? const [],
    balances: ref.read(balancesProvider).value ?? const {},
    sent: settings.alertsSent,
  );
  if (due.isEmpty) return;
  final service = ref.read(reminderProvider);
  final dao = ref.read(dbProvider).settingsDao;
  if (!await service.hasPermission()) return;
  // First, so a crash loses one alert instead of repeating it on every open.
  final current = {_stamp(period.start), for (final b in budgets) if (b.window case final w?) _stamp(w.start)};
  await dao.put('alertsSent', [...settings.alertsSent.where((k) => current.contains(k.split(':').last)), for (final d in due) d.key].join(','));
  // One notification of each kind, the most serious first.
  for (final alert in Alert.values) {
    if (due.where((d) => d.alert == alert).firstOrNull case final d?) await service.show(alert, d.body);
  }
}

/// Keeps the widgets, the alerts and the flip sensor in step with the app.
/// main.dart watches it.
final glanceSyncProvider = Provider<void>((ref) {
  Timer? timer;
  ref.onDispose(() => timer?.cancel());
  void attempt(Future<void> Function() action) => action().catchError((Object e, StackTrace s) =>
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: s, library: 'mint glance')));

  String? shown;
  Future<void> push() async {
    final next = ref.read(glanceProvider);
    if (next == null || next == shown) return;
    await GlanceNative.push(next);
    shown = next;
  }

  // One change arrives as several, so wait until the numbers agree with each other.
  void soon() {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 800), () {
      attempt(push);
      attempt(() => _checkAlerts(ref));
    });
  }

  ref.listen(glanceProvider, fireImmediately: true, (_, next) {
    // Hiding cannot wait.
    if (next != null && !next.contains('"widgets":')) attempt(push);
    soon();
  });
  ref.listen(settingsProvider.select((s) => (s.budgetAlerts, s.runOutAlerts, s.cardAlerts)), (_, _) => soon());
  ref.listen(forecastProvider, (_, _) => soon());
  ref.listen(alertBudgetsProvider, (_, _) => soon());

  // A new PIN hides the widgets even if amounts were allowed under an earlier one.
  ref.listen(lockProvider, (old, next) {
    if (old == null || old.status == LockStatus.loading || old.hasPin || !next.hasPin) return;
    attempt(() => ref.read(dbProvider).settingsDao.put('widgetAmounts', 'false'));
  });

  ref.listen(settingsProvider.select((s) => s.flipToHide), fireImmediately: true, (old, on) {
    if (old == null && !on) return;
    attempt(() => GlanceNative.watchFlip(
        on ? () => ref.read(dbProvider).settingsDao.put('hideAmounts', 'true') : null));
  });
});
