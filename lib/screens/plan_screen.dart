import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/plans.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import '../widgets/upcoming_tile.dart';
import 'bills_calendar.dart';
import 'circle_sheets.dart';
import 'income_page.dart';
import 'plan_sheets.dart';
import 'settings_screen.dart' show openRates;
import 'quick_entry_sheet.dart';
import 'subscription_sheet.dart';
import 'warranty_sheet.dart';

/// Bills, subscriptions, debts, gam'eyas, goals and warranties.
class PlanScreen extends ConsumerStatefulWidget {
  const PlanScreen({super.key});
  @override
  ConsumerState<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends ConsumerState<PlanScreen> {
  static const _few = 6;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(tabViewProvider('Plan'));
    final base = ref.watch(settingsProvider).baseCurrency;
    final rates = ref.watch(ratesProvider);
    final today = ref.watch(todayProvider);
    final upcoming = ref.watch(upcomingProvider);
    final due = sumInBase([for (final u in upcoming) if (!u.incoming) (u.amount, u.currency)], rates);
    final rules = ref.watch(rulesProvider).value ?? const [];
    final monthly = sumInBase([
      for (final r in rules)
        if (r.active && r.isSubscription)
          (
            perMonth(r.amount, r.frequency),
            r.currency
          ),
    ], rates);
    final suggestions = ref.watch(suggestionsProvider);
    final debts = [...ref.watch(debtsProvider)]..sort((a, b) => a.isSettled == b.isSettled ? 0 : (a.isSettled ? 1 : -1));
    final goals = ref.watch(goalsProvider).value ?? const [];
    final saved = goalTotals(ref);
    final circles = [...ref.watch(circlesProvider)]..sort((a, b) => a.isDone == b.isDone ? 0 : (a.isDone ? 1 : -1));
    // Ended ones go last.
    final (ended, valid) = _split(ref.watch(warrantiesProvider).value ?? const [], today);
    final warranties = [...valid, ...ended];

    final owed = sumInBase([
      for (final d in debts)
        if (!d.isSettled && d.debt.direction == DebtDirection.owedByMe) (d.remaining, d.debt.currency),
    ], rates);
    final text = Theme.of(context).textTheme;
    final edges = context.series;

    return HeroPage(
      header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
              child: Semantics(header: true, child: Text('Plan'.tr(), style: text.headlineMedium?.copyWith(color: context.hero.ink)))),
          HeroButton(Icons.add, 'Add to your plan'.tr(), () => _add(context, ref)),
        ]),
        const SizedBox(height: 16),
        Text('To pay in the next 45 days'.tr(), style: text.bodyMedium?.copyWith(color: context.hero.soft)),
        BigMoney(formatMoney(due.total, base), style: text.displaySmall?.copyWith(color: context.hero.ink)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: context.hero.button, borderRadius: BorderRadius.circular(16)),
          child: Row(spacing: 12, children: [
            for (final (label, amount) in [('Subscriptions a month'.tr(), monthly.total), ('Left to pay off'.tr(), owed.total)])
              Expanded(
                child: Column(children: [
                  BigMoney(formatMoney(amount, base),
                      alignment: Alignment.center, style: text.titleMedium?.copyWith(color: context.hero.ink)),
                  Text(label, textAlign: TextAlign.center, style: text.bodySmall?.copyWith(color: context.hero.soft)),
                ]),
              ),
          ]),
        ),
      ]),
      children: [
      const SizedBox(height: 16),
      PillTabs<int>(
          items: {0: 'Coming up'.tr(), 1: 'Repeats'.tr(), 2: 'Debts'.tr(), 3: 'Goals'.tr()},
          value: view,
          onChanged: (v) => ref.read(tabViewProvider('Plan').notifier).show(v)),
      if (view == 0) ...[
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Card(
            child: ListTile(
              leading: Mark(categoryEmoji['salary']!),
              title: Text('Your income'.tr()),
              subtitle: Text('{amount} still to come this month'.tr({'amount': formatMoney(ref.watch(incomeToComeProvider).total, base)})),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const IncomePage())),
            ),
          ),
        ),
        Section('Coming up'.tr(),
            action: 'Calendar'.tr(),
            onAction: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const BillsCalendarPage())),
            children: [
          if (upcoming.isEmpty) EmptyHint('Bills, installments and card payments will show here.'.tr()),
          for (final u in upcoming.take(_all ? upcoming.length : _few)) UpcomingTile(u),
          if (upcoming.length > _few)
            TextButton(
                onPressed: () => setState(() => _all = !_all),
                child: Text(_all ? 'Show fewer'.tr() : 'Show all {n}'.tr({'n': upcoming.length}))),
        ]),
      ] else if (view == 1) ...[
        Section(
          'Recurring & subscriptions'.tr(),
          action: 'Add'.tr(),
          onAction: () => showSheet(context, const QuickEntrySheet(repeat: Frequency.monthly)),
          children: [
            if (rules.isEmpty) EmptyHint('Rent, salary, subscriptions and anything that repeats.'.tr()),
            for (final r in rules)
              ListTile(
                leading: Mark((r.active ? '🔁' : '⏸️', const Color(0xFF06B6D4)), name: r.active ? r.title : ''),
                title: Text(r.title),
                subtitle: Text(r.active
                    ? (r.autoPost ? '{frequency}, next {date}' : '{frequency}, next {date}, confirm by hand').tr({
                        'frequency': r.frequency.label,
                        'date': shortDate(occurrenceDate(r.startDate, r.frequency, r.occurrence)),
                      })
                    : 'Paused'.tr()),
                trailing: RowMoney(formatMoney(r.amount, r.currency)),
                onTap: () => showSheet(context, RuleSheet(r)),
              ),
            ListTile(
              leading: const SizedBox(width: 44, child: Icon(Icons.add)),
              title: Text('Add subscription'.tr()),
              onTap: () => showSheet(context, const SubscriptionSheet()),
            ),
          ],
        ),
        if (suggestions.isNotEmpty)
          Section('Looks recurring'.tr(), children: [
            for (final s in suggestions)
              ListTile(
                leading: Mark(const ('🔁', Color(0xFF06B6D4)), name: s.last.title),
                title: Text(s.last.title),
                subtitle: Text('{amount} every {unit}'
                    .tr({'amount': formatMoney(s.last.amount, s.last.currency), 'unit': s.frequency.unit})),
                trailing: TextButton(
                    onPressed: () => guarded(context, () => ref.read(planningProvider).trackSuggestion(s)),
                    child: Text('Track'.tr())),
              ),
          ]),
      ] else if (view == 2) ...[
        Section('Debts & installments'.tr(),
            action: 'Add'.tr(),
            boxed: debts.isEmpty,
            onAction: () => showSheet(context, const DebtSheet()),
            children: [
              if (debts.isEmpty) EmptyHint('Track money you lent, money you owe, and installment plans.'.tr()),
              for (final (i, d) in debts.indexed)
                Card(
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: edges[i % edges.length], width: 4))),
                    child: ShareRow(
                      leading: Mark(d.debt.direction == DebtDirection.owedToMe
                          ? ('🤝', const Color(0xFF10B981))
                          : ('📅', const Color(0xFF6366F1)), name: d.debt.title),
                      label: d.debt.title,
                      value: d.isSettled ? 'Settled'.tr() : formatMoney(d.remaining, d.debt.currency),
                      fraction: d.paid / d.debt.principal,
                      detail: [
                        d.debt.direction.label,
                        if (d.debt.installments > 1) '{n} of {m} paid'.tr({'n': d.paidInstallments, 'm': d.debt.installments}),
                        if (d.nextDue case final n?) nextDay(n, today),
                      ].join(' · '),
                      onTap: () => showSheet(context, DebtDetailSheet(d.debt.id)),
                    ),
                  ),
                ),
            ]),
        Section("Gam'eya".tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const CircleSheet()), children: [
          if (circles.isEmpty) EmptyHint('Track the shares you pay and the month you take the pot.'.tr()),
          for (final c in circles)
            ShareRow(
              leading: const Mark(circleLook),
              label: c.circle.name,
              value: formatMoney(c.monthly, c.circle.currency),
              fraction: c.paid / c.total,
              detail: circleDetail(c, today),
              onTap: () => showSheet(context, CircleDetailSheet(c.circle.id)),
            ),
        ]),
      ] else ...[
        Section('Goals'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const GoalSheet()), children: [
          if (goals.isEmpty) EmptyHint('Save toward something, or for Ramadan, Eid and school before they come.'.tr()),
          MissingRates(goalsMissing(ref), onTap: () => openRates(context)),
          for (final g in goals)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: Mark((g.season?.emoji ?? '🎯', const Color(0xFF10B981))),
              title: Text(g.name),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${'{saved} of {target}'.tr({
                      'saved': formatMoney(saved[g.id]!, g.currency),
                      'target': formatMoney(g.target, g.currency),
                    })}\n${_goalDetail(g, saved[g.id]!, today)}'),
                Sprig(saved[g.id]! / g.target),
              ]),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showSheet(context, GoalDetailSheet(g.id)),
            ),
        ]),
        Section('Warranties'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const WarrantySheet()), children: [
          if (warranties.isEmpty) EmptyHint('Keep the receipt photo here and know before the warranty ends.'.tr()),
          for (final w in warranties)
            ListTile(
              leading: const Mark(warrantyLook),
              title: Text(w.name),
              subtitle: Text((w.expires.isBefore(today) ? 'Ended {date}' : 'Until {date}').tr({'date': shortDate(w.expires)})),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openWarranty(context, ref, w),
            ),
        ]),
      ],
      ],
    );
  }

  static (List<Warranty>, List<Warranty>) _split(List<Warranty> all, DateTime today) => (
        [for (final w in all) if (w.expires.isBefore(today)) w],
        [for (final w in all) if (!w.expires.isBefore(today)) w],
      );

  static Future<void> _add(BuildContext context, WidgetRef ref) async {
    final sheet = await showSheet<Widget>(
      context,
      SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (look, label, sheet) in const [
            (('🔁', Color(0xFF06B6D4)), 'Bill or salary', QuickEntrySheet(repeat: Frequency.monthly)),
            (('📺', Color(0xFF8B5CF6)), 'Subscription', SubscriptionSheet()),
            (('📅', Color(0xFF6366F1)), 'Debt or installments', DebtSheet()),
            (circleLook, "Gam'eya", CircleSheet()),
            (('🎯', Color(0xFF10B981)), 'Goal', GoalSheet()),
            (warrantyLook, 'Warranty', WarrantySheet()),
          ])
            ListTile(leading: Mark(look), title: Text(label.tr()), onTap: () => Navigator.pop(context, sheet)),
          const SizedBox(height: 12),
        ]),
      ),
    );
    if (sheet != null && context.mounted) await showSheet(context, sheet);
  }

  static String _goalDetail(Goal g, int saved, DateTime today) {
    if (saved >= g.target) return 'Reached'.tr();
    if (g.deadline == null) return '{percent}% saved'.tr({'percent': (saved * 100 / g.target).floor()});
    final months = (daysBetween(today, g.deadline!) / 30.4).ceil();
    return months <= 0
        ? 'Target date passed'.tr()
        : 'Save {amount} a month to finish by {date}'
            .tr({'amount': formatMoney((g.target - saved) ~/ months, g.currency), 'date': shortDate(g.deadline!)});
  }
}

/// What counts toward each goal so far, by goal id.
Map<int, int> goalTotals(WidgetRef ref) => {for (final e in _goalsSaved(ref).entries) e.key: e.value.total};

/// The currencies left out of [goalTotals] because they have no rate.
Set<String> goalsMissing(WidgetRef ref) => {for (final g in _goalsSaved(ref).values) ...g.missing};

Map<int, ({int total, Set<String> missing})> _goalsSaved(WidgetRef ref) => {
      for (final g in ref.watch(goalsProvider).value ?? const <Goal>[])
        g.id: goalSaved(g,
            contributions: ref.watch(contributionsProvider).value ?? const [],
            sources: ref.watch(goalSourcesProvider).value ?? const [],
            assets: ref.watch(assetsProvider).value ?? const [],
            circles: ref.watch(circlesProvider),
            rates: ref.watch(ratesProvider)),
    };
