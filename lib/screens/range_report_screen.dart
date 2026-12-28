import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/insights.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/insight_widgets.dart';
import '../widgets/theme.dart';
import 'budgets_screen.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

enum _By { category, account, title, tag }

class RangeReportScreen extends ConsumerStatefulWidget {
  const RangeReportScreen({super.key});
  @override
  ConsumerState<RangeReportScreen> createState() => _RangeReportScreenState();
}

class _RangeReportScreenState extends ConsumerState<RangeReportScreen> {
  late DateTime _from = ref.read(currentPeriodProvider).start, _to = ref.read(todayProvider);
  late TxFilter _filter = _both();
  _By _by = _By.category;
  TxType _type = TxType.expense;

  /// This range and the one it is compared with.
  TxFilter _both() => TxFilter(from: RangeReport.startBefore(_from, _to), to: plusDays(_to, 1));

  void _range(DateTime from, DateTime to) => setState(() {
        _from = dayOf(from);
        _to = dayOf(to);
        _filter = _both();
      });

  @override
  Widget build(BuildContext context) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final rates = ref.watch(ratesProvider);
    final today = ref.watch(todayProvider);
    final period = ref.watch(currentPeriodProvider);
    final txns = ref.watch(transactionsProvider(_filter)).value;
    final text = Theme.of(context).textTheme;
    final categories = categoryMap(ref);
    final accounts = {for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) a.id: a};
    final report = RangeReport(countedTxns(txns ?? const [], ref.watch(refundsProvider).value ?? const [], ref.watch(partsProvider).value ?? const []), rates, _from, _to);

    Object? keyOf(Txn t) => switch (_by) {
          _By.category => t.categoryId,
          _By.account => t.accountId,
          _By.title || _By.tag => titleKey(t.title),
        };
    final tags = {for (final t in ref.watch(tagsProvider).value ?? const <Tag>[]) t.id: t.name};
    final tagged = ref.watch(txnTagsProvider).value ?? const <int, Set<int>>{};
    // What has two tags is in both, so they can add up to more than the total.
    List<Slice<Object?>> grouped(List<Txn> txns) => _by != _By.tag
        ? slices(txns, rates, keyOf, type: _type)
        : ([
            for (final tag in tags.keys)
              ...slices(txns.where((t) => tagged[t.id]?.contains(tag) ?? false), rates, (_) => tag, type: _type),
          ]..sort((a, b) => b.total.compareTo(a.total)));
    final rows = grouped(report.current);
    final before = {for (final s in grouped(report.earlier)) s.key: s};
    // What stopped is a change too.
    final shown = {for (final r in rows) r.key};
    rows.addAll([for (final s in before.values) if (!shown.contains(s.key)) Slice(s.key, s.label, 0, 0)]);
    final total = _type == TxType.expense ? report.now.expense : report.now.income;

    String nameOf(Slice<Object?> s) => switch (_by) {
          _By.category => categories[s.key]?.name ?? 'No category'.tr(),
          _By.account => accounts[s.key]?.name.tr() ?? 'No account'.tr(),
          _By.tag => '#${tags[s.key]}',
          _By.title => s.label.isEmpty ? 'No title'.tr() : shownTitle(s.label),
        };
    void open(Slice<Object?> s) => openTxns(
        context,
        nameOf(s),
        TxFilter(
            types: {_type}, from: report.from, to: report.end,
            categoryId: _by == _By.category ? s.key as int? : null,
            uncategorised: _by == _By.category && s.key == null,
            tagId: _by == _By.tag ? s.key as int? : null,
            accountId: _by == _By.account ? s.key as int? : null,
            title: _by == _By.title ? s.key as String : null));

    final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
      // With the gap, room for the fields' floating labels.
      const SizedBox.shrink(),
      Row(spacing: 12, children: [
        // Moving one end past the other makes it a single day.
        Expanded(child: DateField(_from, (d) => _range(d, dayOf(d).isAfter(_to) ? d : _to), label: 'From'.tr())),
        Expanded(child: DateField(_to, (d) => _range(dayOf(d).isBefore(_from) ? d : _from, d), label: 'To'.tr())),
      ]),
      Wrap(spacing: 8, children: [
        for (final (label, from, to) in [
          ('This month', period.start, today),
          ('Last month', period.shift(-1).start, plusDays(period.start, -1)),
          ('This year', DateTime(today.year), today),
        ])
          ActionChip(label: Text(label.tr()), onPressed: () => _range(from, to)),
      ]),
      if (txns == null)
        const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
      else ...[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
              MoneyStats([
                ('Income'.tr(), report.now.income),
                ('Spending'.tr(), report.now.expense),
                ('Saved'.tr(), report.now.income - report.now.expense),
              ], base),
              Text(
                  'Compared with {from} to {to}'
                      .tr({'from': shortDate(report.previousFrom), 'to': shortDate(plusDays(report.from, -1))}),
                  style: text.bodySmall),
              for (final (label, now, then) in [
                ('Income', report.now.income, report.before.income),
                ('Spending', report.now.expense, report.before.expense),
              ])
                Text('${label.tr()}: ${changeText(now, then, base)}', style: text.bodySmall),
            ]),
          ),
        ),
        MissingRates({...report.now.missingRates, ...report.before.missingRates}, onTap: () => openRates(context)),
        PillTabs(
            items: {TxType.expense: 'Spending'.tr(), TxType.income: 'Income'.tr()},
            value: _type,
            onChanged: (t) => setState(() => _type = t)),
        PillTabs(
            items: {_By.category: 'Category'.tr(), _By.account: 'Account'.tr(), _By.title: 'Title'.tr(), if (tags.isNotEmpty) _By.tag: 'Tag'.tr()},
            value: _by,
            onChanged: (b) => setState(() => _by = b)),
        if (rows.isEmpty) EmptyHint('Nothing in these dates.'.tr()) else const SizedBox.shrink(),
      ],
    ]);

    return Scaffold(
      appBar: AppBar(title: Text('Report for any dates'.tr())),
      body: ListView.builder(
        padding: pagePadding,
        itemCount: 1 + rows.length,
        itemBuilder: (_, i) {
          if (i == 0) return header;
          final s = rows[i - 1];
          return CardSlice(
            first: i == 1,
            last: i == rows.length,
            child: ShareRow(
              leading: switch (_by) {
                _By.category => Mark.category(categories[s.key]?.icon, size: 36),
                _By.account => Mark(accountEmoji[accounts[s.key]?.type] ?? categoryEmoji['other']!, size: 36, name: accounts[s.key]?.name ?? ''),
                _By.tag => const Mark(('🏷️', Color(0xFF6366F1)), size: 36),
                _By.title => Mark(const ('🏪', Color(0xFFEC4899)), size: 36, name: s.label),
              },
              label: nameOf(s),
              value: formatMoney(s.total, base),
              fraction: total == 0 ? 0 : s.total / total,
              detail: '${trCount(s.count, '1 transaction', '{n} transactions')} · '
                  '${changeText(s.total, before[s.key]?.total ?? 0, base)}',
              onTap: s.count == 0 || _by == _By.account && s.key == null ? null : () => open(s),
            ),
          );
        },
      ),
    );
  }
}
