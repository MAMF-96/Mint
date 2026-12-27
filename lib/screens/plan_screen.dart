import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import '../widgets/upcoming_tile.dart';
import 'plan_sheets.dart';

/// Bills, subscriptions, debts, installments and goals.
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
            switch (r.frequency) {
              Frequency.weekly => (r.amount * 52 / 12).round(),
              Frequency.monthly => r.amount,
              Frequency.yearly => (r.amount / 12).round(),
            },
            r.currency
          ),
    ], rates);
    final suggestions = ref.watch(suggestionsProvider);
    final debts = [...ref.watch(debtsProvider)]..sort((a, b) => a.isSettled == b.isSettled ? 0 : (a.isSettled ? 1 : -1));
    final goals = ref.watch(goalsProvider).value ?? const [];
    final saved = goalTotals(ref);

    final owed = sumInBase([
      for (final d in debts)
        if (!d.isSettled && d.debt.direction == DebtDirection.owedByMe) (d.remaining, d.debt.currency),
    ], rates);
    final text = Theme.of(context).textTheme;
    final edges = context.series;

    return HeroPage(
      color: evergreen,
      header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
              child: Semantics(header: true, child: Text('Plan', style: text.headlineMedium?.copyWith(color: Colors.white)))),
          HeroButton(Icons.add, 'New debt or installment plan', () => showSheet(context, const DebtSheet())),
        ]),
        const SizedBox(height: 16),
        Text('To pay in the next 45 days', style: text.bodyMedium?.copyWith(color: heroSoft)),
        BigMoney(formatMoney(due.total, base), style: text.displaySmall?.copyWith(color: Colors.white)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(16)),
          child: Row(spacing: 12, children: [
            for (final (label, amount) in [('Subscriptions a month', monthly.total), ('Left to pay off', owed.total)])
              Expanded(
                child: Column(children: [
                  BigMoney(formatMoney(amount, base),
                      alignment: Alignment.center, style: text.titleMedium?.copyWith(color: Colors.white)),
                  Text(label, textAlign: TextAlign.center, style: text.bodySmall?.copyWith(color: heroSoft)),
                ]),
              ),
          ]),
        ),
      ]),
      children: [
      Section('Coming up', children: [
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
        children: [
          if (rules.isEmpty) const EmptyHint('Add a transaction and choose Repeat to create one.'),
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
                      if (d.nextDue case final n?) 'next ${relativeDay(n, today).toLowerCase()}',
                    ].join(' · '),
                    onTap: () => showSheet(context, DebtDetailSheet(d.debt.id)),
                  ),
                ),
              ),
          ]),
      Section('Goals', action: 'Add', onAction: () => showSheet(context, const GoalSheet()), children: [
        if (goals.isEmpty) const EmptyHint('Save toward something. You can back a goal with gold you own.'),
        for (final g in goals)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            leading: RingMark('🎯', saved[g.id]! / g.target),
            title: Text(g.name),
            subtitle: Text('${formatMoney(saved[g.id]!, g.currency)} of ${formatMoney(g.target, g.currency)}\n'
                '${_goalDetail(g, saved[g.id]!, today)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showSheet(context, GoalDetailSheet(g.id)),
          ),
      ]),
      ],
    );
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
