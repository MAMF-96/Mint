import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/insights.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/insight_widgets.dart';
import '../widgets/theme.dart';
import '../widgets/txn_tile.dart';
import '../widgets/upcoming_tile.dart';
import 'budgets_screen.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

class WeekScreen extends ConsumerWidget {
  const WeekScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final today = ref.watch(todayProvider);
    final w = WeekReview(ref.watch(countedProvider), ref.watch(ratesProvider), today,
        firstDate: ref.watch(firstDateProvider).value);
    final categories = categoryMap(ref);
    final due = ref.watch(upcomingProvider).where((u) => u.date.isBefore(plusDays(today, 7)));
    String name(int? id) => categories[id]?.name ?? 'No category'.tr();
    void open(int? id) => openTxns(context, name(id),
        TxFilter(types: const {TxType.expense}, categoryId: id, uncategorised: id == null, from: w.start, to: plusDays(today, 1)));

    return Scaffold(
      appBar: AppBar(title: Text('Weekly review'.tr())),
      body: ListView(padding: pagePadding, children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              Text('Last 7 days, {from} to {to}'.tr({'from': shortDate(w.start), 'to': shortDate(today)}),
                  style: Theme.of(context).textTheme.bodyMedium),
              MoneyStats([
                ('Income'.tr(), w.week.income),
                ('Spending'.tr(), w.week.expense),
                ('Saved'.tr(), w.week.income - w.week.expense),
              ], base),
              Text(
                  'Spending in the 7 days before: {amount}. {change}.'.tr({
                    'amount': formatMoney(w.previous.expense, base),
                    'change': changeText(w.week.expense, w.previous.expense, base),
                  }),
                  style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
        MissingRates({...w.week.missingRates, ...w.previous.missingRates}, onTap: () => openRates(context)),
        Section('Top categories'.tr(), children: [
          if (w.top.isEmpty) EmptyHint('No spending this week.'.tr()),
          for (final s in w.top)
            ShareRow(
              leading: Mark.category(categories[s.key]?.icon, size: 36),
              label: name(s.key),
              value: formatMoney(s.total, base),
              fraction: s.total / w.week.expense,
              detail: trCount(s.count, '1 payment', '{n} payments'),
              onTap: () => open(s.key),
            ),
        ]),
        if (w.changes.isNotEmpty)
          Section('Biggest changes'.tr(), children: [
            for (final c in w.changes.take(5))
              ListTile(
                leading: Mark.category(categories[c.category]?.icon, size: 36),
                title: Text(name(c.category)),
                subtitle: Text('{now} now, {before} before'
                    .tr({'now': formatMoney(c.now, base), 'before': formatMoney(c.before, base)})),
                trailing: RowMoney(formatMoney(c.now - c.before, base, sign: true)),
              ),
          ]),
        if (w.payments.isNotEmpty)
          Section('Biggest payments'.tr(), children: [
            // As recorded: the tile takes off what came back itself.
            for (final p in w.payments)
              for (final t in ref.watch(historyProvider).value ?? const <Txn>[]) if (t.id == p.id) TxnTile(t, showDate: true),
          ]),
        Section('Due in the next 7 days'.tr(), children: [
          if (due.isEmpty) EmptyHint('Nothing is due.'.tr()),
          for (final u in due) UpcomingTile(u),
        ]),
        Section('Days with no spending'.tr(), children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(w.quietDays.isEmpty
                ? 'None this week.'.tr()
                : [for (final d in w.quietDays) _day(d, today)].join('\n')),
          ),
        ]),
      ]),
    );
  }

  static String _day(DateTime d, DateTime today) =>
      daysBetween(d, today) == 0 ? 'Today, so far'.tr() : '{day}, {date}'.tr({'day': DateFormat.EEEE().format(d).tr(), 'date': shortDate(d)});
}
