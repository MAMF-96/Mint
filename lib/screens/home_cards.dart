import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/home_card.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/insight_widgets.dart';
import '../widgets/theme.dart';
import 'budgets_screen.dart';
import 'home_shell.dart';
import 'plan_screen.dart';
import 'settings_screen.dart';

/// The cards that are off until the user turns them on. Each opens the tab it sums up.
class ExtraCard extends ConsumerWidget {
  const ExtraCard(this.card, {super.key});
  final HomeCard card;

  static const _rows = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final (tab, view) = switch (card) {
      HomeCard.income => ('Plan', 0),
      HomeCard.subscriptions => ('Plan', 1),
      HomeCard.goals => ('Plan', 3),
      HomeCard.owned => ('Wealth', 2),
      HomeCard.budgets => ('Insights', 1),
      _ => ('Insights', 0),
    };
    void open() => HomeShell.open(context, tab, view: view);
    Widget stats(List<(String, int)> stats, {String? note}) => InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
              MoneyStats(stats, base),
              if (note != null) Text(note, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        );
    return Section(card.label, action: tab.tr(), onAction: open, children: switch (card) {
      HomeCard.budgets => _budgets(ref, base, open),
      HomeCard.goals => _goals(ref, open),
      HomeCard.subscriptions => _subscriptions(context, ref, stats),
      HomeCard.month => _month(ref, stats),
      HomeCard.income => _income(context, ref, open),
      HomeCard.owned => _owned(ref, stats),
      _ => const [],
    });
  }

  List<Widget> _budgets(WidgetRef ref, String base, VoidCallback open) {
    final categories = categoryMap(ref);
    final budgets = ref.watch(budgetStatusProvider(ref.watch(currentPeriodProvider)));
    return [
      if (budgets.isEmpty) EmptyHint('Set a monthly limit, overall or per category, and Mint warns you before you pass it.'.tr()),
      for (final b in budgets.take(_rows)) BudgetRow(b, categories, base, onTap: open),
    ];
  }

  List<Widget> _goals(WidgetRef ref, VoidCallback open) {
    final saved = goalTotals(ref);
    final goals = ref.watch(goalsProvider).value ?? const <Goal>[];
    bool reached(Goal g) => (saved[g.id] ?? 0) >= g.target;
    return [
      if (goals.isEmpty) EmptyHint('Save toward something, or for Ramadan, Eid and school before they come.'.tr()),
      MissingRates(goalsMissing(ref), onTap: open),
      for (final g in [...goals.where((g) => !reached(g)), ...goals.where(reached)].take(_rows))
        ShareRow(
          leading: Mark((g.season?.emoji ?? '🎯', const Color(0xFF10B981)), size: 36),
          label: g.name,
          value: '${((saved[g.id] ?? 0) * 100 / g.target).floor()}%',
          fraction: (saved[g.id] ?? 0) / g.target,
          detail: '{saved} of {target}'
              .tr({'saved': formatMoney(saved[g.id] ?? 0, g.currency), 'target': formatMoney(g.target, g.currency)}),
          onTap: open,
        ),
    ];
  }

  List<Widget> _subscriptions(BuildContext context, WidgetRef ref, Widget Function(List<(String, int)>) stats) {
    final rates = ref.watch(ratesProvider);
    final active = [
      for (final r in ref.watch(rulesProvider).value ?? const <RecurringRule>[]) if (r.active && r.isSubscription) r,
    ];
    if (active.isEmpty) return [EmptyHint('Subscriptions you add in Plan are added up here.'.tr())];
    final month = sumInBase([for (final r in active) (perMonth(r.amount, r.frequency), r.currency)], rates);
    // Not twelve rounded months.
    final year = sumInBase([for (final r in active) (perMonth(r.amount * 12, r.frequency), r.currency)], rates);
    return [
      stats([('Per month'.tr(), month.total), ('Per year'.tr(), year.total)]),
      if (year.missing.isNotEmpty)
        Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: MissingRates(year.missing, onTap: () => openRates(context))),
    ];
  }

  List<Widget> _month(WidgetRef ref, Widget Function(List<(String, int)>, {String? note}) stats) {
    final period = ref.watch(currentPeriodProvider);
    final month = ref.watch(summaryProvider(period));
    if (month.income == 0 && month.expense == 0) return [EmptyHint('Nothing this month yet.'.tr())];
    final saved = month.income - month.expense;
    return [
      stats([
        ('Spent a day'.tr(), (month.expense / (daysBetween(period.start, ref.watch(todayProvider)) + 1)).round()),
        if (month.income > 0) ('Saved'.tr(), saved),
      ],
          note: month.income == 0
              ? null
              : saved < 0
                  ? 'You spent more than your income.'.tr()
                  : 'You saved {percent}% of your income.'.tr({'percent': (saved * 100 / month.income).round()})),
    ];
  }

  /// The next pay or certificate interest. Loans paid back, gam'eya payouts and
  /// certificates that end bring in money but are not income.
  List<Widget> _income(BuildContext context, WidgetRef ref, VoidCallback open) {
    final today = ref.watch(todayProvider);
    final assets = {for (final a in ref.watch(assetsProvider).value ?? const <Asset>[]) a.id: a};
    final next = ref
        .watch(upcomingUntilProvider(DateTime(today.year + 1, today.month, today.day)))
        .where((u) =>
            u.incoming &&
            (u.kind == UpcomingKind.recurring ||
                u.kind == UpcomingKind.maturity && u.amount == certificatePayout(assets[u.id]!)))
        .firstOrNull;
    if (next == null) return [EmptyHint('Add your salary in Plan as something that repeats, and see when it comes.'.tr())];
    final days = daysBetween(today, next.date);
    return [
      ListTile(
        leading: Mark(const ('💰', Color(0xFF10B981)), name: next.title),
        title: Text(next.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(days < 1
            ? relativeDay(next.date, today)
            : '${shortDate(next.date)} · ${trCount(days, '{n} day left', '{n} days left')}'),
        trailing: RowMoney(formatMoney(next.amount, next.currency), color: context.gain),
        onTap: open,
      ),
    ];
  }

  List<Widget> _owned(WidgetRef ref, Widget Function(List<(String, int)>) stats) {
    final parts = ref.watch(netWorthProvider).parts;
    return [
      if ((ref.watch(assetsProvider).value ?? const []).isEmpty)
        EmptyHint('Add gold, certificates, a home or a car in Wealth.'.tr())
      else
        stats([for (final p in const [WorthPart.savings, WorthPart.property]) (p.label, parts[p]!)]),
    ];
  }
}

/// Shows, hides and orders the cards of Home. Every change is kept at once.
class EditHomePage extends ConsumerStatefulWidget {
  const EditHomePage({super.key});
  @override
  ConsumerState<EditHomePage> createState() => _EditHomePageState();
}

class _EditHomePageState extends ConsumerState<EditHomePage> {
  late Set<HomeCard> _shown = {...ref.read(settingsProvider).homeCards};
  late List<HomeCard> _order = _all(_shown);

  /// The shown ones first. A hidden one keeps its place while this page is open.
  static List<HomeCard> _all(Iterable<HomeCard> shown) => {...shown, ...HomeCard.values}.toList();

  void _change(VoidCallback change) {
    setState(change);
    guarded(
        context,
        () => ref
            .read(dbProvider)
            .settingsDao
            .put('homeCards', [for (final c in _order) if (_shown.contains(c)) c.name].join(',')));
  }

  void _move(int from, int to) => _change(() => _order.insert(to, _order.removeAt(from)));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Edit Home'.tr())),
        body: ReorderableListView(
          padding: pagePadding,
          header: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('Choose what Home shows. Hold a card and drag it, or use the arrows.'.tr(),
                style: Theme.of(context).textTheme.bodySmall),
          ),
          footer: Center(
            child: TextButton(
                onPressed: () => _change(() {
                      _shown = {...HomeCard.usual};
                      _order = _all(_shown);
                    }),
                child: Text('Back to the usual'.tr())),
          ),
          onReorderItem: _move,
          children: [
            for (final (i, c) in _order.indexed)
              Padding(
                key: ValueKey(c),
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
                    child: Row(children: [
                      Expanded(child: Text(c.label, style: Theme.of(context).textTheme.bodyLarge)),
                      IconButton(
                          tooltip: 'Move {name} up'.tr({'name': c.label}),
                          onPressed: i == 0 ? null : () => _move(i, i - 1),
                          icon: const Icon(Icons.keyboard_arrow_up)),
                      IconButton(
                          tooltip: 'Move {name} down'.tr({'name': c.label}),
                          onPressed: i == _order.length - 1 ? null : () => _move(i, i + 1),
                          icon: const Icon(Icons.keyboard_arrow_down)),
                      MergeSemantics(
                        child: Semantics(
                          label: c.label,
                          child: Switch(
                              value: _shown.contains(c),
                              onChanged: (on) => _change(() => on ? _shown.add(c) : _shown.remove(c))),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// Orders the accounts of Home. Every change is kept at once.
class ArrangeAccountsPage extends ConsumerStatefulWidget {
  const ArrangeAccountsPage({super.key});
  @override
  ConsumerState<ArrangeAccountsPage> createState() => _ArrangeAccountsPageState();
}

class _ArrangeAccountsPageState extends ConsumerState<ArrangeAccountsPage> {
  late final List<Account> _order = [...ref.read(homeAccountsProvider)];

  void _move(int from, int to) {
    setState(() => _order.insert(to, _order.removeAt(from)));
    guarded(context, () => ref.read(dbProvider).settingsDao.put('accountOrder', _order.map((a) => a.id).join(',')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Arrange accounts'.tr())),
        body: ReorderableListView(
          padding: pagePadding,
          header: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('This is their order on Home. Hold an account and drag it, or use the arrows.'.tr(),
                style: Theme.of(context).textTheme.bodySmall),
          ),
          onReorderItem: _move,
          children: [
            for (final (i, a) in _order.indexed)
              Padding(
                key: ValueKey(a.id),
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 8),
                    leading: Mark(accountEmoji[a.type]!, name: a.name),
                    title: Text(a.name.tr()),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                          tooltip: 'Move {name} up'.tr({'name': a.name.tr()}),
                          onPressed: i == 0 ? null : () => _move(i, i - 1),
                          icon: const Icon(Icons.keyboard_arrow_up)),
                      IconButton(
                          tooltip: 'Move {name} down'.tr({'name': a.name.tr()}),
                          onPressed: i == _order.length - 1 ? null : () => _move(i, i + 1),
                          icon: const Icon(Icons.keyboard_arrow_down)),
                    ]),
                  ),
                ),
              ),
          ],
        ),
      );
}
