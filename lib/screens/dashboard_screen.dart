import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/txn_tile.dart';
import '../widgets/upcoming_tile.dart';
import 'budgets_screen.dart';
import 'settings_screen.dart';
import 'sms_review_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final period = ref.watch(currentPeriodProvider);
    final month = ref.watch(summaryProvider(period));
    final worth = ref.watch(netWorthProvider);
    final budgets = ref.watch(budgetStatusProvider(period));
    final overall = budgets.where((b) => b.budget.categoryId == null).firstOrNull;
    final alerts = budgets.where((b) => b.state != BudgetState.ok);
    final sms = ref.watch(pendingSmsProvider).value?.length ?? 0;
    final upcoming = ref.watch(upcomingProvider);
    final recent = (ref.watch(historyProvider).value ?? const <Txn>[]).take(5);
    final categories = categoryMap(ref);
    final daysLeft = daysBetween(ref.watch(todayProvider), period.end);

    return ListView(padding: pagePadding, children: [
      BalanceCard(
        label: 'Total balance',
        value: formatMoney(worth.cash, base),
        footnote: worth.total == worth.cash ? null : 'Net worth ${formatMoney(worth.total, base)}',
        stats: [
          ('Income', formatMoney(month.income, base)),
          ('Spent', formatMoney(month.expense, base)),
          if (overall != null)
            (overall.remaining >= 0 ? 'Budget left' : 'Over budget', formatMoney(overall.remaining.abs(), base)),
        ],
      ),
      if (overall != null && overall.remaining > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
              '${formatMoney(overall.remaining ~/ daysLeft, base)} a day for the next $daysLeft ${daysLeft == 1 ? 'day' : 'days'}',
              style: Theme.of(context).textTheme.bodySmall),
        ),
      MissingRates({...worth.missing, ...month.missingRates}, onTap: () => openRates(context)),
      if (sms > 0)
        Notice(
            icon: Icons.sms_outlined,
            text: '$sms bank ${sms == 1 ? 'message' : 'messages'} to review',
            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SmsReviewScreen()))),
      for (final b in alerts)
        Notice(
          icon: Icons.warning_amber_rounded,
          warning: b.state == BudgetState.over,
          text: '${b.budget.categoryId == null ? 'Monthly budget' : categories[b.budget.categoryId]?.name ?? 'Budget'}: '
              '${(b.ratio * 100).round()}% used',
        ),
      if (upcoming.isNotEmpty)
        Section('Coming up', children: [for (final u in upcoming.take(4)) UpcomingTile(u)]),
      Section('Spending in ${DateFormat.MMMM().format(period.start)}', children: [
        CategoryBreakdown(summary: month, categories: categories, currency: base, limit: 4),
      ]),
      Section('Recent', children: [
        if (recent.isEmpty) const EmptyHint('Nothing here yet. Tap + to add your first transaction.'),
        for (final t in recent) TxnTile(t, showDate: true),
      ]),
    ]);
  }
}

class BalanceCard extends StatelessWidget {
  const BalanceCard({super.key, required this.label, required this.value, this.footnote, required this.stats});
  final String label, value;
  final String? footnote;
  final List<(String, String)> stats;

  @override
  Widget build(BuildContext context) {
    const ink = Colors.white, soft = Color(0xFFBFE3D5);
    final text = Theme.of(context).textTheme;
    return Card(
      color: const Color(0xFF0B5D47),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: text.bodyMedium?.copyWith(color: soft)),
          BigMoney(value, style: text.headlineLarge?.copyWith(color: ink, fontWeight: FontWeight.w700)),
          if (footnote != null) Text(footnote!, style: text.bodySmall?.copyWith(color: soft)),
          const SizedBox(height: 20),
          Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            for (final (name, amount) in stats)
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: text.bodySmall?.copyWith(color: soft)),
                  BigMoney(amount, style: text.titleMedium?.copyWith(color: ink)),
                ]),
              ),
          ]),
        ]),
      ),
    );
  }
}
