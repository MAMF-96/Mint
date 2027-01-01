import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/brands.dart';
import '../models/dates.dart';
import '../models/dial.dart';
import '../models/money.dart';
import '../models/plans.dart';
import '../models/reports.dart';
import '../repositories/settings_repository.dart';
import '../services/auth_service.dart';
import '../services/auto_backup.dart';
import '../services/glance_native.dart';
import '../services/logo_service.dart';
import '../services/reminder_service.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import '../widgets/upcoming_tile.dart';
import 'lock_provider.dart';
import 'providers.dart';

final autoBackupProvider =
    Provider((ref) => AutoBackup(ref.watch(dbProvider).settingsDao, ref.watch(backupProvider)));

/// What the home-screen widgets show, as JSON for Glance.kt. Null while that is not known yet.
final glanceProvider = Provider<String?>((ref) {
  final lock = ref.watch(lockProvider);
  if (lock.status == LockStatus.loading || !ref.watch(loadedProvider)) return null;
  // An unreadable PIN hides the amounts. Only a real one takes the widgets off the home screen.
  final hidden = lock.hasPin || lock.status == LockStatus.storageError;
  ref.watch(arabicProvider);
  ref.watch(hideAmountsProvider);
  return jsonEncode({
    'rtl': useArabic,
    'stale': 'As of {d}. Open Mint to update'.tr({'d': shortDate(ref.watch(todayProvider))}),
    'hidden': 'Hidden. Tap to open Mint.'.tr(),
    'off': lock.hasPin,
    if (!hidden) 'widgets': _widgets(ref),
  });
});

/// The logos the user chose, by name.
final _chosenLogos = Provider((ref) => readLogos(ref.watch(logosProvider)));

/// [glanceProvider] worked out once without a screen, when Android asks for it. Null if that takes too long.
Future<String?> glanceNow(MintDatabase db) async {
  AppLock lock;
  try {
    final hasPin = await AuthService().hasPin();
    lock = AppLock(hasPin ? LockStatus.locked : LockStatus.unlocked, hasPin: hasPin);
  } catch (_) {
    lock = const AppLock(LockStatus.storageError);
  }
  final container = ProviderContainer(
      overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(() => _KnownLock(lock))]);
  final settled = Completer<String?>();
  Timer? quiet;
  final limit = Timer(const Duration(seconds: 30), () => settled.complete(null));
  try {
    container.listen(glanceProvider, fireImmediately: true, (_, next) {
      // The numbers load one after the other.
      quiet?.cancel();
      if (next != null) quiet = Timer(const Duration(seconds: 1), () => settled.isCompleted ? null : settled.complete(next));
    });
    return await settled.future;
  } finally {
    quiet?.cancel();
    limit.cancel();
    container.dispose();
  }
}

class _KnownLock extends LockNotifier {
  _KnownLock(this._lock);
  final AppLock _lock;
  @override
  AppLock build() => _lock;
}

/// What GardenPlan.kt draws. [from] and [until] bound the time a widget is true for: after that it says so instead.
Map<String, Object?> _widget(String tab, String title, DateTime from, DateTime until,
        {String? big, String? note, int? bar, bool warning = false, List<List<Object>> rows = const [], Map<String, Object?> more = const {}}) =>
    {
      'tab': tab, 'title': title, 'from': from.millisecondsSinceEpoch, 'until': until.millisecondsSinceEpoch, //
      'big': ?big, 'note': ?note, 'bar': ?bar, 'warning': warning, 'rows': rows, ...more,
    };

/// A line of a widget: its name, date and amount, its picture as an emoji, a colour and a logo, then its [id] and [weight].
List<Object> _row(Map<String, Uint8List> own, String name, String date, String amount, (String, Color) look, {int id = 0, required int weight}) => [
      name, date, amount, look.$1, look.$2.toARGB32(), //
      switch ((ownLogoKey(name, own), brandOf(name))) {
        (final key?, _) => 'data:${base64Encode(own[key]!)}',
        (_, final brand?) => 'assets/logos/$brand.webp',
        _ => '',
      },
      id, weight,
    ];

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
  final own = ref.watch(_chosenLogos);
  final icons = {for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) c.id: c.icon};
  DateTime dayAfter(DateTime d) => DateTime(d.year, d.month, d.day + 1);

  final daysLeft = daysBetween(today, period.end);

  /// What stands next to the leaf.
  Map<String, Object?> beside({int bills = 0}) =>
      {'bills': bills.clamp(0, 100), 'days': trCount(daysLeft, '{n} day left', '{n} days left'), 'side': 'This month'.tr()};
  List<List<Object>> split(int spent, int bills, int free) => [
        ['Spent'.tr(), '', _money(spent, base)],
        ['For bills'.tr(), '', _money(bills, base)],
        if (free >= 0) ['Free'.tr(), '', _money(free, base)],
      ];

  Map<String, Object?> safe() {
    final overall = ref
        .watch(budgetStatusProvider(period))
        .where((b) => b.budget.categoryId == null && b.budget.name == null)
        .firstOrNull;
    final bills = billsBefore(period.end, upcoming, rates);
    final unrated = {
      ...month.missingRates,
      for (final u in upcoming)
        if (u.isSpending && u.amount > 0 && u.date.isBefore(period.end) && rates.rateOf(u.currency) == null) u.currency,
    };
    if (overall == null) {
      // As the dial on Home does without a budget.
      final income = dialIncome(month.income, ref.watch(summaryProvider(period.shift(-1))).income);
      final cash = moneyIn(accounts, balances, rates), money = cash.money;
      final whole = income.amount > 0 ? income.amount : month.expense + (money > 0 ? money : 0);
      final left = income.amount > 0 ? leftOf(income, month.expense, bills) : (amount: money, title: 'Money you can use');
      final spent = whole == 0 ? 0 : (month.expense * 100 / whole).round();
      return _widget('Home', left.title.tr(), today, dayAfter(today),
          big: _money(income.amount > 0 ? left.amount.abs() : left.amount, base),
          bar: spent.clamp(0, 100),
          warning: left.amount < 0,
          note: _missing({...unrated, if (income.amount == 0) ...cash.missing}),
          rows: split(month.expense, bills, income.amount > 0 ? left.amount : money - bills),
          more: beside(bills: income.amount > 0 ? (bills * 100 / whole).round() : 0));
    }
    final free = overall.remaining - bills;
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
        warning: free < 0,
        note: _missing(unrated),
        rows: split(overall.spent, bills, free),
        more: {
          ...beside(bills: overall.limit == 0 ? 0 : (bills * 100 / overall.limit).round()),
          if (free >= 0) ...{
            'short': 'Today'.tr(),
            'month': {'title': 'Left this month'.tr(), 'big': _money(free, base)},
          },
        });
  }

  Map<String, Object?> bills() {
    final next = [for (final u in upcoming) if (!u.incoming && u.kind != UpcomingKind.warranty) u].take(6).toList();
    // Of the first one, the first two and so on: how many a widget shows is up to its size.
    String total(int n) {
      final sum = sumInBase([for (final u in next.take(n)) (u.amount, u.currency)], rates);
      // None when it would leave some out.
      return sum.missing.isEmpty && next.take(n).every((u) => u.amount > 0) ? _money(sum.total, base) : '';
    }

    final days = next.isEmpty ? 0 : daysBetween(today, next.first.date);
    return _widget('Plan', 'Next bills'.tr(), today, dayAfter(today),
        note: next.isEmpty ? 'No bills coming up'.tr() : null,
        rows: [
          for (final u in next)
            _row(own, u.title.tr(), u.date.isBefore(today) ? 'Late, {d}'.tr({'d': shortDate(u.date)}) : shortDate(u.date),
                u.amount > 0 ? _money(u.amount, u.currency) : '', upcomingMark(u, icon: icons[u.categoryId]).look,
                weight: daysBetween(today, u.date)),
        ],
        more: {
          'totals': [for (var n = 1; n <= next.length; n++) total(n)],
          'brief': days < 0 ? 'Late'.tr() : days == 0 ? 'Today'.tr() : days == 1 ? 'Tomorrow'.tr() : trCount(days, 'In {n} days', 'In {n} days'),
        });
  }

  Map<String, Object?> balance() {
    final cash = moneyIn(accounts, balances, rates);
    return _widget('Home', 'Balance'.tr(), today, period.end,
        big: _money(cash.money, base),
        note: _missing({...cash.missing, ...month.missingRates}),
        rows: [
          ['Spent'.tr(), '', _money(month.expense, base)],
          if (cash.owed > 0) ['Cards'.tr(), '', _money(cash.owed, base)],
        ]);
  }

  /// All of them, by date, the late ones last. Which one a widget shows is chosen in its settings.
  Map<String, Object?> goal() {
    final contributions = ref.watch(contributionsProvider).value ?? const <GoalContribution>[];
    final all = [for (final g in ref.watch(goalsProvider).value ?? const <Goal>[]) if (g.target > 0) g]
      ..sort((a, b) => switch ((a.deadline, b.deadline)) {
            (null, null) => 0,
            (null, _) => 1,
            (_, null) => -1,
            (final a?, final b?) => a.isBefore(today) == b.isBefore(today) ? a.compareTo(b) : (a.isBefore(today) ? 1 : -1),
          });
    Map<String, Object?> one(Goal g) {
      final saved = goalSaved(g,
          contributions: contributions,
          sources: ref.watch(goalSourcesProvider).value ?? const [],
          assets: ref.watch(assetsProvider).value ?? const [],
          circles: ref.watch(circlesProvider),
          rates: rates);
      final left = g.target - saved.total;
      return {
        'id': g.id, 'title': g.name, 'big': _money(saved.total, g.currency), //
        'bar': (saved.total * 100 / g.target).floor().clamp(0, 100),
        'note': ?_missing(saved.missing),
        'of': 'of {t}'.tr({'t': _money(g.target, g.currency)}),
        'rows': [
          ['Saved'.tr(), '', _money(saved.total, g.currency)],
          if (left > 0) ['Left'.tr(), '', _money(left, g.currency)],
          if (g.deadline case final day?) ['By'.tr(), shortDate(day), ''],
        ],
      };
    }

    return _widget('Plan', 'Goal'.tr(), today, period.end,
        note: all.isEmpty ? 'Set a goal in Mint'.tr() : null, more: {'goals': [for (final g in all) one(g)]});
  }

  Map<String, Object?> wealth() {
    final open = [for (final a in accounts) if (!a.archived) a];
    final worth = {for (final a in open) a.id: max(rates.toBase(balances[a.id] ?? 0, a.currency) ?? 0, 0)};
    final whole = max(worth.values.fold(0, (a, b) => a + b), 1);
    return _widget('Wealth', 'Accounts'.tr(), today, period.end, rows: [
      for (final a in open)
        _row(own, a.name.tr(), '', _money(balances[a.id] ?? 0, a.currency), accountEmoji[a.type]!,
            id: a.id, weight: (worth[a.id]! * 1000 / whole).round()),
    ]);
  }

  return {'safe': safe(), 'bills': bills(), 'balance': balance(), 'accounts': wealth(), 'goal': goal()};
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

  ref.listen(settingsProvider.select((s) => s.flipToHide), fireImmediately: true, (old, on) {
    if (old == null && !on) return;
    attempt(() => GlanceNative.watchFlip(
        on ? () => ref.read(dbProvider).settingsDao.put('hideAmounts', 'true') : null));
  });
});
