import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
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

    return ListView(padding: pagePadding, children: [
      Section('Next 45 days', children: [
        if (upcoming.isEmpty) const EmptyHint('Bills, installments and card payments will show here.'),
        if (due.total > 0)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('${formatMoney(due.total, base)} to pay', style: Theme.of(context).textTheme.titleLarge)),
        for (final u in upcoming) UpcomingTile(u),
      ]),
      if (suggestions.isNotEmpty)
        Section('Looks recurring', children: [
          for (final s in suggestions)
            ListTile(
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
          if (monthly.total > 0)
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text('Subscriptions cost ${formatMoney(monthly.total, base)} a month')),
          for (final r in rules)
            ListTile(
              leading: Icon(r.active ? Icons.autorenew : Icons.pause_circle_outline),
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
      Section('Debts & installments', action: 'Add', onAction: () => showSheet(context, const DebtSheet()), children: [
        if (debts.isEmpty) const EmptyHint('Track money you lent, money you owe, and installment plans.'),
        for (final d in debts)
          ShareRow(
            icon: d.debt.direction == DebtDirection.owedToMe ? Icons.call_received : Icons.call_made,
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
      ]),
      Section('Goals', action: 'Add', onAction: () => showSheet(context, const GoalSheet()), children: [
        if (goals.isEmpty) const EmptyHint('Save toward something. You can back a goal with gold you own.'),
        for (final g in goals)
          ShareRow(
            icon: Icons.flag_outlined,
            label: g.name,
            value: '${formatMoney(saved[g.id]!, g.currency)} of ${formatMoney(g.target, g.currency)}',
            fraction: saved[g.id]! / g.target,
            detail: _goalDetail(g, saved[g.id]!, today),
            onTap: () => showSheet(context, GoalDetailSheet(g.id)),
          ),
      ]),
    ]);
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
