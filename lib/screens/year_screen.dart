import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/insights.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/insight_widgets.dart';
import '../widgets/theme.dart';
import '../widgets/txn_tile.dart';
import 'budgets_screen.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

class YearScreen extends ConsumerStatefulWidget {
  const YearScreen({super.key});
  @override
  ConsumerState<YearScreen> createState() => _YearScreenState();
}

class _YearScreenState extends ConsumerState<YearScreen> {
  late int _year = ref.read(todayProvider).year;
  late TxFilter _filter = _inYear(_year);

  static TxFilter _inYear(int y) => TxFilter(from: DateTime(y), to: DateTime(y + 1));
  void _go(int year) => setState(() {
        _year = year;
        _filter = _inYear(year);
      });

  @override
  Widget build(BuildContext context) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final today = ref.watch(todayProvider);
    final txns = ref.watch(transactionsProvider(_filter)).value;
    final first = ref.watch(firstDateProvider).value;
    final categories = categoryMap(ref);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text('Year in review'.tr())),
      body: ListView(padding: pagePadding, children: [
        Pager('$_year',
            previous: 'Previous year'.tr(),
            next: 'Next year'.tr(),
            onPrevious: first == null || _year <= first.year ? null : () => _go(_year - 1),
            onNext: _year >= today.year ? null : () => _go(_year + 1)),
        gap,
        if (txns == null)
          const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
        else if (txns.isEmpty)
          EmptyHint('Nothing recorded in {year}.'.tr({'year': _year}))
        else
          ..._review(
              context,
              YearReview(countedTxns(txns, ref.watch(refundsProvider).value ?? const [], ref.watch(partsProvider).value ?? const []), ref.watch(ratesProvider), _year, today,
                  firstDate: first,
                  subscriptionRules: {
                    for (final r in ref.watch(rulesProvider).value ?? const <RecurringRule>[]) if (r.isSubscription) r.id,
                  },
                  subscriptionCategories: {
                    for (final e in categories.entries) if (e.value.icon == 'subscription') e.key,
                  }),
              base,
              categories,
              text,
              txns),
      ]),
    );
  }

  List<Widget> _review(BuildContext context, YearReview y, String base,
      Map<int, ({String name, String icon})> categories, TextTheme text, List<Txn> recorded) {
    TxFilter spending({int? category, bool uncategorised = false, String? title, DateTime? from, DateTime? to}) => TxFilter(
        types: const {TxType.expense}, categoryId: category, uncategorised: uncategorised, title: title,
        from: from ?? _filter.from, to: to ?? _filter.to);
    final income = y.total.income;
    final busiest = y.busiestMonth, day = y.priciestDay, big = y.biggestPurchase, run = y.quietRun;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
            MoneyStats([('Income'.tr(), income), ('Spending'.tr(), y.total.expense), ('Saved'.tr(), y.saved)], base),
            if (income > 0 && y.saved > 0)
              Text('You kept {percent}% of what came in.'.tr({'percent': (y.saved * 100 / income).round()}),
                  style: text.bodySmall),
            MonthlyBars(
              months: y.months,
              currency: base,
              selected: busiest == null
                  ? y.months.first.$1
                  : y.months[busiest.month.month - 1].$1,
              onSelect: (p) => openTxns(context, monthYear(p.start), TxFilter(from: p.start, to: p.end)),
            ),
          ]),
        ),
      ),
      MissingRates(y.total.missingRates, onTap: () => openRates(context)),
      Section('Top categories'.tr(), children: [
        if (y.categories.isEmpty) EmptyHint('No spending this year.'.tr()),
        for (final s in y.categories.take(5))
          ShareRow(
            leading: Mark.category(categories[s.key]?.icon, size: 36),
            label: categories[s.key]?.name ?? 'No category'.tr(),
            value: formatMoney(s.total, base),
            fraction: s.total / y.total.expense,
            detail: trCount(s.count, '1 payment', '{n} payments'),
            onTap: () => openTxns(context, categories[s.key]?.name ?? 'No category'.tr(),
                spending(category: s.key, uncategorised: s.key == null)),
          ),
      ]),
      if (y.shops.isNotEmpty)
        Section('Top shops and titles'.tr(), children: [
          for (final s in y.shops.take(5))
            ShareRow(
              leading: Mark(const ('🏬', Color(0xFFEC4899)), size: 36, name: s.label),
              label: shownTitle(s.label),
              value: formatMoney(s.total, base),
              fraction: s.total / y.total.expense,
              detail: trCount(s.count, '1 payment', '{n} payments'),
              onTap: () => openTxns(context, shownTitle(s.label), spending(title: s.key)),
            ),
        ]),
      if (big != null) Section('Biggest purchase'.tr(), children: [TxnTile(recorded.firstWhere((t) => t.id == big.id), showDate: true)]),
      Section('Highlights'.tr(), children: [
        if (day != null)
          ListTile(
            leading: const Mark(('🔺', Color(0xFFEF4444)), size: 36),
            title: Text('Priciest day'.tr()),
            subtitle: Text(shortDate(day.key)),
            trailing: RowMoney(formatMoney(day.total, base)),
            onTap: () => openTxns(context, shortDate(day.key), spending(from: day.key, to: plusDays(day.key, 1))),
          ),
        if (busiest != null)
          ListTile(
            leading: const Mark(('📆', Color(0xFF3B82F6)), size: 36),
            title: Text('Busiest month'.tr()),
            subtitle: Text(trCount(busiest.count, '1 payment', '{n} payments')),
            trailing: Text(DateFormat.MMMM().format(busiest.month).tr()),
          ),
        ListTile(
          leading: const Mark(('🌿', Color(0xFF10B981)), size: 36),
          title: Text('Longest time without spending'.tr()),
          subtitle: Text(run == null
              ? 'You spent something every day.'.tr()
              : run.length == 1
                  ? shortDate(run.first)
                  : '{from} to {to}'.tr({'from': shortDate(run.first), 'to': shortDate(run.last)})),
          trailing: run == null ? null : Text(trCount(run.length, '1 day', '{n} days')),
        ),
        ListTile(
          leading: const Mark(('🔁', Color(0xFF06B6D4)), size: 36),
          title: Text('Subscriptions'.tr()),
          subtitle: Text('Everything paid for them this year'.tr()),
          trailing: RowMoney(formatMoney(y.subscriptions, base)),
        ),
      ]),
    ];
  }
}
