import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import '../widgets/upcoming_tile.dart';
import 'bills_calendar.dart';
import 'circle_sheets.dart';
import 'plan_sheets.dart';
import 'quick_entry_sheet.dart';
import 'warranty_sheet.dart';

/// Bills, subscriptions, debts, gam'eyas, goals and warranties.
class PlanScreen extends ConsumerWidget {
  const PlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
              child: Semantics(header: true, child: Text('Plan', style: text.headlineMedium?.copyWith(color: context.hero.ink)))),
          HeroButton(Icons.add, 'Add to your plan', () => _add(context, ref)),
        ]),
        const SizedBox(height: 16),
        Text('To pay in the next 45 days', style: text.bodyMedium?.copyWith(color: context.hero.soft)),
        BigMoney(formatMoney(due.total, base), style: text.displaySmall?.copyWith(color: context.hero.ink)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: context.hero.button, borderRadius: BorderRadius.circular(16)),
          child: Row(spacing: 12, children: [
            for (final (label, amount) in [('Subscriptions a month', monthly.total), ('Left to pay off', owed.total)])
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
      Section('Coming up',
          action: 'Calendar'.tr(),
          onAction: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const BillsCalendarPage())),
          children: [
        if (upcoming.isEmpty) const EmptyHint('Bills, installments and card payments will show here.'),
        for (final u in upcoming) UpcomingTile(u),
      ]),
      if (suggestions.isNotEmpty)
        Section('Looks recurring', children: [
          for (final s in suggestions)
            ListTile(
              leading: const Mark(('🔁', Color(0xFF06B6D4))),
              title: Text(s.last.title),
              subtitle: Text('${formatMoney(s.last.amount, s.last.currency)} every ${s.frequency.unit}'),
              trailing: TextButton(
                  onPressed: () => guarded(context, () => ref.read(planningProvider).trackSuggestion(s)),
                  child: const Text('Track')),
            ),
        ]),
      Section(
        'Recurring & subscriptions',
        action: 'Add',
        onAction: () => showSheet(context, const QuickEntrySheet(repeat: Frequency.monthly)),
        children: [
          if (rules.isEmpty) const EmptyHint('Rent, salary, subscriptions and anything that repeats.'),
          for (final r in rules)
            ListTile(
              leading: Mark((r.active ? '🔁' : '⏸️', const Color(0xFF06B6D4))),
              title: Text(r.title),
              subtitle: Text(r.active
                  ? '${r.frequency.label}, next ${shortDate(occurrenceDate(r.startDate, r.frequency, r.occurrence))}'
                      '${r.autoPost ? '' : ', confirm by hand'}'
                  : 'Paused'),
              trailing: RowMoney(formatMoney(r.amount, r.currency)),
              onTap: () => showSheet(context, RuleSheet(r)),
            ),
        ],
      ),
      Section('Debts & installments',
          action: 'Add',
          boxed: debts.isEmpty,
          onAction: () => showSheet(context, const DebtSheet()),
          children: [
            if (debts.isEmpty) const EmptyHint('Track money you lent, money you owe, and installment plans.'),
            for (final (i, d) in debts.indexed)
              Card(
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: edges[i % edges.length], width: 4))),
                  child: ShareRow(
                    leading: Mark(d.debt.direction == DebtDirection.owedToMe
                        ? ('🤝', const Color(0xFF10B981))
                        : ('📅', const Color(0xFF6366F1))),
                    label: d.debt.title,
                    value: d.isSettled ? 'Settled' : formatMoney(d.remaining, d.debt.currency),
                    fraction: d.paid / d.debt.principal,
                    detail: [
                      d.debt.direction.label,
                      if (d.debt.installments > 1) '${d.paidInstallments} of ${d.debt.installments} paid',
                      if (d.nextDue case final n?) nextDay(n, today),
                    ].join(' · '),
                    onTap: () => showSheet(context, DebtDetailSheet(d.debt.id)),
                  ),
                ),
              ),
          ]),
      Section("Gam'eya", action: 'Add', onAction: () => showSheet(context, const CircleSheet()), children: [
        if (circles.isEmpty) const EmptyHint('Track the shares you pay and the month you take the pot.'),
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
      Section('Goals', action: 'Add', onAction: () => showSheet(context, const GoalSheet()), children: [
        if (goals.isEmpty) const EmptyHint('Save toward something, or for Ramadan, Eid and school before they come.'),
        for (final g in goals)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            leading: RingMark(g.season?.emoji ?? '🎯', saved[g.id]! / g.target),
            title: Text(g.name),
            subtitle: Text('${formatMoney(saved[g.id]!, g.currency)} of ${formatMoney(g.target, g.currency)}\n'
                '${_goalDetail(g, saved[g.id]!, today)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showSheet(context, GoalDetailSheet(g.id)),
          ),
      ]),
      Section('Warranties', action: 'Add', onAction: () => showSheet(context, const WarrantySheet()), children: [
        if (warranties.isEmpty) const EmptyHint('Keep the receipt photo here and know before the warranty ends.'),
        for (final w in warranties)
          ListTile(
            leading: const Mark(warrantyLook),
            title: Text(w.name),
            subtitle: Text(w.expires.isBefore(today) ? 'Ended ${shortDate(w.expires)}' : 'Until ${shortDate(w.expires)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openWarranty(context, ref, w),
          ),
      ]),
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
            (('🔁', Color(0xFF06B6D4)), 'Bill, subscription or salary', QuickEntrySheet(repeat: Frequency.monthly)),
            (('📅', Color(0xFF6366F1)), 'Debt or installments', DebtSheet()),
            (circleLook, "Gam'eya", CircleSheet()),
            (('🎯', Color(0xFF10B981)), 'Goal', GoalSheet()),
            (warrantyLook, 'Warranty', WarrantySheet()),
          ])
            ListTile(leading: Mark(look), title: Text(label), onTap: () => Navigator.pop(context, sheet)),
          const SizedBox(height: 12),
        ]),
      ),
    );
    if (sheet != null && context.mounted) await showSheet(context, sheet);
  }

  static String _goalDetail(Goal g, int saved, DateTime today) {
    if (saved >= g.target) return 'Reached';
    if (g.deadline == null) return '${(saved * 100 / g.target).floor()}% saved';
    final months = (daysBetween(today, g.deadline!) / 30.4).ceil();
    return months <= 0
        ? 'Target date passed'
        : 'Save ${formatMoney((g.target - saved) ~/ months, g.currency)} a month to finish by ${shortDate(g.deadline!)}';
  }
}

/// Contributions plus the value of a linked asset, per goal id.
Map<int, int> goalTotals(WidgetRef ref) {
  final rates = ref.watch(ratesProvider);
  final assets = {for (final a in ref.watch(assetsProvider).value ?? const <Asset>[]) a.id: a};
  final contributions = ref.watch(contributionsProvider).value ?? const [];
  return {
    for (final g in ref.watch(goalsProvider).value ?? const <Goal>[])
      g.id: contributions.where((c) => c.goalId == g.id).fold(0, (s, c) => s + c.amount) +
          switch (assets[g.assetId]) {
            final a? => rates.convert(assetValue(a), a.currency, g.currency) ?? 0,
            null => 0,
          },
  };
}
