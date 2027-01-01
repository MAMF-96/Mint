import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/dial.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/brand.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'budgets_screen.dart';
import 'dashboard_screen.dart';
import 'home_shell.dart';
import 'transactions_screen.dart';

/// The dial on Home. It is always there, and a swipe changes what it is about.
class HomeDial extends ConsumerStatefulWidget {
  const HomeDial({super.key});
  @override
  ConsumerState<HomeDial> createState() => _HomeDialState();
}

class _HomeDialState extends ConsumerState<HomeDial> {
  DialView? _picked;

  @override
  Widget build(BuildContext context) {
    final period = ref.watch(currentPeriodProvider);
    final overall = ref.watch(budgetStatusProvider(period)).where((b) => b.isOverall).firstOrNull;
    // Cards alone hold no money that could run out.
    final money = (ref.watch(accountsProvider).value ?? const <Account>[]).any((a) => isCounted(a) && a.creditLimit == null && a.dueDay == null);
    final views = [
      for (final v in DialView.values)
        if (switch (v) { DialView.budget => overall != null, DialView.lasts => money, _ => true }) v,
    ];
    final picked = _picked ?? ref.watch(settingsProvider.select((s) => s.homeDial));
    final view = views.contains(picked) ? picked! : views.first;
    final at = views.indexOf(view);
    void go(int i) {
      if (i < 0 || i >= views.length || i == at) return;
      setState(() => _picked = views[i]);
      guarded(context, () => ref.read(dbProvider).settingsDao.put('homeDial', views[i].name));
    }

    final rtl = Directionality.of(context) == TextDirection.rtl;
    final soft = context.hero.soft;
    return Column(children: [
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragEnd: (d) {
          final speed = d.primaryVelocity ?? 0;
          if (speed.abs() > 100) go(speed < 0 == rtl ? at - 1 : at + 1);
        },
        child: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
          child: KeyedSubtree(
            key: ValueKey(view),
            child: switch (view) {
              DialView.budget => _budget(period, overall!),
              DialView.income => _income(period, overall != null),
              DialView.usual => _usual(period),
              DialView.lasts => _lasts(period),
              DialView.spending => _spending(period),
            },
          ),
        ),
      ),
      Row(mainAxisAlignment: MainAxisAlignment.center, spacing: 4, children: [
        IconButton(
            tooltip: 'Previous view'.tr(), color: soft, onPressed: at == 0 ? null : () => go(at - 1), icon: const Icon(Icons.chevron_left)),
        Semantics(
          label: '{n} of {total}'.tr({'n': at + 1, 'total': views.length}),
          child: Row(spacing: 6, children: [
            for (final v in views)
              Container(
                  width: v == view ? 16 : 6,
                  height: 6,
                  decoration: BoxDecoration(color: v == view ? context.hero.accent : context.hero.track, borderRadius: BorderRadius.circular(3))),
          ]),
        ),
        IconButton(
            tooltip: 'Next view'.tr(), color: soft, onPressed: at == views.length - 1 ? null : () => go(at + 1), icon: const Icon(Icons.chevron_right)),
      ]),
    ]);
  }

  String get _base => ref.watch(settingsProvider).baseCurrency;
  String _money(int v) => formatMoney(v, _base);

  /// The month at a glance: what is spent, what bills will take, what is free,
  /// and how far the month has gone.
  Widget _budget(Period period, BudgetStatus overall) {
    final today = ref.watch(todayProvider), rates = ref.watch(ratesProvider), upcoming = ref.watch(upcomingProvider);
    final bills = billsBefore(period.end, upcoming, rates), free = overall.remaining - bills;
    final elapsed = _elapsed(period, today), spent = (overall.ratio * 100).round();
    return _Dial(
      parts: _spentAndBills(shareOf(overall.spent, overall.limit), shareOf(bills, overall.limit)),
      mark: elapsed,
      label: '{spent}% of the budget spent, {gone}% of the month gone'.tr({'spent': spent, 'gone': (elapsed * 100).round()}),
      title: (free < 0 ? (overall.remaining < 0 ? 'Over your plan by' : 'Bills will put you over by') : 'Safe to spend today').tr(),
      value: _money(free < 0
          ? -free
          : safeToSpend(overall: overall, upcoming: upcoming, rates: rates, today: today, end: period.end)),
      warning: free < 0,
      note: _daysLeft(period, today),
      legend: [
        (context.hero.accent, '{p}% spent'.tr({'p': spent}), null),
        if (bills > 0) (context.hero.warm, '{amount} for bills'.tr({'amount': _money(bills)}), null),
        if (free > 0) (context.hero.track, '{amount} free'.tr({'amount': _money(free)}), null),
      ],
      markName: 'Today'.tr(),
    );
  }

  Widget _income(Period period, bool budgeted) {
    final today = ref.watch(todayProvider), rates = ref.watch(ratesProvider);
    final month = ref.watch(summaryProvider(period));
    final income = dialIncome(month.income, ref.watch(summaryProvider(period.shift(-1))).income);
    final bills = billsBefore(period.end, ref.watch(upcomingProvider), rates);
    final elapsed = _elapsed(period, today);
    // One question at a time: first the cash, then the first entry, then this.
    final action = budgeted || (ref.watch(historyProvider).value?.isEmpty ?? true)
        ? null
        : ('Set a monthly budget to see what is safe to spend'.tr(), () => showSheet<void>(context, const BudgetSheet()));
    if (income.amount == 0) {
      // Without any income to compare with, the money there is.
      final money = ref.watch(netWorthProvider).money, whole = month.expense + (money > 0 ? money : 0);
      final spent = (shareOf(month.expense, whole) * 100).round();
      return _Dial(
        parts: _spentAndBills(shareOf(month.expense, whole), 0),
        mark: elapsed,
        label: '{p}% spent'.tr({'p': spent}),
        title: 'Money you can use'.tr(),
        value: _money(money),
        note: _daysLeft(period, today),
        legend: [(context.hero.accent, '{p}% spent'.tr({'p': spent}), null)],
        markName: 'Today'.tr(),
        action: action,
      );
    }
    final free = income.amount - month.expense - bills, spent = (month.expense * 100 / income.amount).round();
    return _Dial(
      parts: _spentAndBills(shareOf(month.expense, income.amount), shareOf(bills, income.amount)),
      mark: elapsed,
      label: '{spent}% of the income spent, {gone}% of the month gone'.tr({'spent': spent, 'gone': (elapsed * 100).round()}),
      title: (free >= 0
              ? (income.last ? "Left from last month's income" : 'Left from your income')
              : month.expense > income.amount
                  ? (income.last ? "Over last month's income by" : 'Over your income by')
                  : 'Bills will put you over by')
          .tr(),
      value: _money(free.abs()),
      warning: free < 0,
      note: _daysLeft(period, today),
      legend: [
        (context.hero.accent, '{p}% spent'.tr({'p': spent}), null),
        if (bills > 0) (context.hero.warm, '{amount} for bills'.tr({'amount': _money(bills)}), null),
      ],
      markName: 'Today'.tr(),
      action: action,
    );
  }

  Widget _usual(Period period) {
    final today = ref.watch(todayProvider), rates = ref.watch(ratesProvider);
    final month = ref.watch(summaryProvider(period)), counted = ref.watch(countedProvider);
    // An average without what has no rate would be too low.
    final known = [for (var i = 1; i <= 3; i++) ref.watch(summaryProvider(period.shift(-i)))].every((m) => m.missingRates.isEmpty);
    final usual = !known ? null : usualSpending(
      spent: [for (final t in counted) if (t.type.isExpense) (t.date, rates.valueOf(t) ?? 0)],
      first: counted.map((t) => t.date).fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a),
      period: period,
      today: today,
    );
    if (usual == null) {
      return _Dial(
          parts: const [],
          label: 'Spent this month'.tr(),
          title: 'Spent this month'.tr(),
          value: _money(month.expense),
          hint: (known
                  ? 'After one whole month, Mint shows here if you spend more or less than usual.'
                  : 'Add the missing exchange rates to compare with your usual month.')
              .tr());
    }
    final less = usual.byToday - month.expense, over = month.expense > usual.month;
    return _Dial(
      parts: [(share: shareOf(month.expense, usual.month), color: less < 0 ? context.hero.warm : context.hero.accent, thin: false)],
      mark: shareOf(usual.byToday, usual.month),
      label: '{p}% of your usual month spent'.tr({'p': (month.expense * 100 / usual.month).round()}),
      title: (less == 0 ? 'As much as usual' : less < 0 ? 'More than usual by' : 'Less than usual by').tr(),
      value: _money(less == 0 ? month.expense : less.abs()),
      warning: over,
      note: 'up to this day'.tr(),
      legend: [
        (less < 0 ? context.hero.warm : context.hero.accent, '{amount} spent'.tr({'amount': _money(month.expense)}), null),
        (context.hero.track, '{amount} in a usual month'.tr({'amount': _money(usual.month)}), null),
      ],
      markName: 'Usual by today'.tr(),
    );
  }

  Widget _lasts(Period period) {
    final today = ref.watch(todayProvider), upcoming = ref.watch(upcomingProvider);
    final plan = forecast(
      accounts: ref.watch(accountsProvider).value ?? const [],
      balances: ref.watch(balancesProvider).value ?? const {},
      // What the money has to last without.
      upcoming: upcoming.where((u) => !u.incoming),
      rules: ref.watch(rulesProvider).value ?? const [],
      txns: ref.watch(countedProvider),
      assets: ref.watch(assetsProvider).value ?? const [],
      rates: ref.watch(ratesProvider),
      today: today,
      until: today.add(upcomingWindow),
    );
    if (plan == null) {
      return _Dial(
          parts: const [],
          label: 'Money you can use'.tr(),
          title: 'Money you can use'.tr(),
          value: _money(ref.watch(netWorthProvider).money),
          hint: 'After two weeks of spending, Mint shows here how long your money lasts.'.tr());
    }
    final lasts = moneyLasts(plan.line), income = nextIncome(upcoming, today, ref.watch(ratesProvider));
    final until = daysBetween(today, income?.date ?? period.end), enough = lasts.more || lasts.days >= until;
    final share = enough ? 1.0 : shareOf(lasts.days, until);
    final days = trCount(lasts.days, '{n} day', '{n} days');
    return _Dial(
      parts: [
        (share: share, color: context.hero.accent, thin: false),
        if (!enough) (share: 1 - share, color: context.hero.warm, thin: true),
      ],
      label: 'Your money lasts'.tr(),
      title: 'Your money lasts'.tr(),
      value: lasts.more ? 'Over {days}'.tr({'days': days}) : days,
      warning: !enough,
      note: 'at your pace'.tr(),
      legend: [
        (context.hero.accent, '{amount} a day, and your bills'.tr({'amount': _money(plan.daily)}), null),
        (
          enough ? context.hero.accent : context.hero.warm,
          income == null
              ? trCount(until, 'The month ends in {n} day', 'The month ends in {n} days')
              : trCount(until, '{name} in {n} day', '{name} in {n} days', {'name': income.title}),
          null,
        ),
      ],
    );
  }

  Widget _spending(Period period) {
    final month = ref.watch(summaryProvider(period)), categories = categoryMap(ref);
    final all = month.byCategory.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = all.take(4).toList();
    final rest = all.skip(top.length).fold(0, (s, e) => s + e.value);
    String name(int? id) => (categories[id]?.name ?? 'No category').tr();
    void open(int i) => i >= top.length
        ? HomeShell.open(context, 'Insights')
        : openTxns(context, name(top[i].key),
            TxFilter(types: const {TxType.expense}, categoryId: top[i].key, uncategorised: top[i].key == null, from: period.start, to: period.end));
    return _Dial(
      parts: [
        for (final (i, e) in top.indexed) (share: shareOf(e.value, month.expense), color: context.series[i], thin: false),
        if (rest > 0) (share: shareOf(rest, month.expense), color: context.otherSeries, thin: false),
      ],
      label: 'Spent this month'.tr(),
      title: 'Spent this month'.tr(),
      value: _money(month.expense),
      note: top.isEmpty ? null : 'Tap a colour to see it'.tr(),
      hint: top.isEmpty ? 'No spending in this month yet.'.tr() : null,
      onPart: open,
      legend: [
        for (final (i, e) in top.indexed)
          (context.series[i], '${name(e.key)} ${(e.value * 100 / month.expense).round()}%', () => open(i)),
        if (rest > 0) (context.otherSeries, trCount(all.length - top.length, '{n} more', '{n} more'), () => open(top.length)),
      ],
    );
  }

  List<DialPart> _spentAndBills(double spent, double bills) => [
        (share: spent, color: context.hero.accent, thin: false),
        if (bills > 0) (share: bills, color: context.hero.warm, thin: true),
      ];
}

double _elapsed(Period period, DateTime today) => 1 - daysBetween(today, period.end) / daysBetween(period.start, period.end);
String _daysLeft(Period period, DateTime today) => trCount(daysBetween(today, period.end), '{n} day left', '{n} days left');

/// The dial of one account: how much of what came in was spent, or how much of a card's limit is used.
class AccountDial extends ConsumerWidget {
  const AccountDial(this.account, this.month, {super.key});
  final Account account;
  final Summary month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(currentPeriodProvider), today = ref.watch(todayProvider);
    final balance = ref.watch(balancesProvider).value?[account.id] ?? 0;
    final limit = account.creditLimit ?? 0;
    final used = limit > 0 ? shareOf(-balance, limit) : shareOf(month.expense, month.income);
    final text = (limit > 0
            ? '{p}% of the limit used'
            : month.income > 0
                ? '{p}% of what came in is spent'
                : 'Nothing came in this month')
        .tr({'p': limit > 0 ? (balance < 0 ? -balance * 100 / limit : 0).round() : (month.expense * 100 / (month.income > 0 ? month.income : 1)).round()});
    final empty = limit <= 0 && month.income <= 0;
    return _Dial(
      parts: [if (!empty) (share: used, color: context.hero.accent, thin: false)],
      mark: _elapsed(period, today),
      label: text,
      title: account.name.tr(),
      value: formatMoney(balance, account.currency),
      note: _daysLeft(period, today),
      legend: [(empty ? context.hero.track : context.hero.accent, text, null)],
      markName: 'Today'.tr(),
      action: ('Open account'.tr(), () => push(context, AccountPage(account.id))),
    );
  }
}

/// A dial with its headline inside and what its colours mean under it.
class _Dial extends StatelessWidget {
  const _Dial({
    required this.parts,
    required this.label,
    required this.title,
    required this.value,
    this.warning = false,
    this.note,
    this.hint,
    this.mark,
    this.markName,
    this.legend = const [],
    this.onPart,
    this.action,
  });
  final List<DialPart> parts;
  final String label, title, value;
  final bool warning;

  /// [note] is inside the dial, [hint] under it.
  final String? note, hint, markName;
  final double? mark;
  final List<(Color, String, VoidCallback?)> legend;
  final ValueChanged<int>? onPart;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, hero = context.hero;
    final soft = text.bodyMedium?.copyWith(color: hero.soft), small = text.bodySmall?.copyWith(color: hero.soft);
    return Column(children: [
      MintDial(
        parts: parts,
        mark: mark,
        label: label,
        onPart: onPart,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(title, style: soft),
          Text(value, style: text.displaySmall?.copyWith(color: warning ? hero.warning : hero.ink)),
          if (note case final note?) Text(note, style: soft),
        ]),
      ),
      const SizedBox(height: 12),
      if (hint case final hint?) Text(hint, style: small, textAlign: TextAlign.center),
      Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 16, runSpacing: 4, children: [
        for (final (color, label, onTap) in legend)
          InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: onTap == null ? 0 : 40),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                Flexible(child: Text(label, style: small)),
              ]),
            ),
          ),
        if (markName case final name?)
          Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [const MintMark(size: 14), Flexible(child: Text(name, style: small))]),
      ]),
      if (action case (final label, final onTap))
        TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.primary),
            onPressed: onTap,
            child: Text(label, textAlign: TextAlign.center)),
    ]);
  }
}
