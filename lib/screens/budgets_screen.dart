import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

Map<int, ({String name, String icon})> categoryMap(WidgetRef ref) => {
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) c.id: (name: c.name, icon: c.icon),
    };

class BudgetsScreen extends ConsumerStatefulWidget {
  const BudgetsScreen({super.key});
  @override
  ConsumerState<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends ConsumerState<BudgetsScreen> {
  int _offset = 0;

  @override
  Widget build(BuildContext context) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final now = ref.watch(currentPeriodProvider);
    final period = now.shift(_offset);
    final month = ref.watch(summaryProvider(period));
    final budgets = ref.watch(budgetStatusProvider(period));
    final categories = categoryMap(ref);
    // Six bars at a time from the twelve months loaded.
    final last = _offset < -5 ? -6 : 0;
    final months = [
      for (var i = last - 5; i <= last; i++) (now.shift(i), ref.watch(summaryProvider(now.shift(i)))),
    ];
    final previous = ref.watch(summaryProvider(period.shift(-1)));
    final change = month.expense - previous.expense;
    final lastDay = DateTime(period.end.year, period.end.month, period.end.day - 1);

    return TitledPage('Insights', children: [
      Container(
        decoration: ShapeDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, shape: const StadiumBorder()),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          IconButton(
              tooltip: 'Previous month',
              onPressed: _offset <= -11 ? null : () => setState(() => _offset--),
              icon: const Icon(Icons.chevron_left)),
          Flexible(
              child: Text(
                  period.start.day == 1
                      ? DateFormat.yMMMM().format(period.start)
                      : '${shortDate(period.start)} – ${shortDate(lastDay)}',
                  style: Theme.of(context).textTheme.bodyLarge)),
          IconButton(
              tooltip: 'Next month',
              onPressed: _offset >= 0 ? null : () => setState(() => _offset++),
              icon: const Icon(Icons.chevron_right)),
        ]),
      ),
      gap,
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(spacing: 12, children: [
              for (final (l, v) in [
                ('Income', month.income),
                ('Spending', month.expense),
                ('Saved', month.income - month.expense),
              ])
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l, style: Theme.of(context).textTheme.bodySmall),
                    BigMoney(formatMoney(v, base), style: Theme.of(context).textTheme.titleMedium),
                  ]),
                ),
            ]),
            if (previous.expense > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    change == 0
                        ? 'Same spending as the month before'
                        : '${formatMoney(change.abs(), base)} ${change > 0 ? 'more' : 'less'} than the month before',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            const SizedBox(height: 20),
            MonthlyBars(
              months: months,
              currency: base,
              selected: period,
              onSelect: (p) => setState(() {
                for (var i = -11; i <= 0; i++) {
                  if (now.shift(i) == p) _offset = i;
                }
              }),
            ),
          ]),
        ),
      ),
      MissingRates(month.missingRates, onTap: () => openRates(context)),
      Section('Budgets', action: 'Add', onAction: () => showSheet(context, const BudgetSheet()), children: [
        if (budgets.isEmpty) const EmptyHint('Set a monthly limit, overall or per category, and Mint warns you before you pass it.'),
        for (final b in budgets)
          ShareRow(
            leading: b.budget.categoryId == null
                ? const Mark(('🎯', Color(0xFF0A7EA4)), size: 36)
                : Mark.category(categories[b.budget.categoryId]?.icon, size: 36),
            label: b.budget.categoryId == null ? 'Whole month' : categories[b.budget.categoryId]?.name ?? 'Budget',
            value: formatMoney(b.spent, base),
            fraction: b.ratio,
            state: b.state,
            detail: '${formatMoney(b.remaining.abs(), base)} ${b.remaining >= 0 ? 'left of' : 'over'} '
                '${formatMoney(b.budget.amount, base)}, ${(b.ratio * 100).round()}% used',
            onTap: () => showSheet(context, BudgetSheet(edit: b.budget)),
          ),
      ]),
      Section('Where it went', children: [
        CategoryBreakdown(
          summary: month,
          categories: categories,
          currency: base,
          rows: true,
          onTap: (id) => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(title: Text(categories[id]?.name ?? 'Category')),
                body: TransactionsScreen(filter: TxFilter(categoryId: id, from: period.start, to: period.end)),
              ),
            ),
          ),
        ),
      ]),
    ]);
  }
}

class BudgetSheet extends ConsumerStatefulWidget {
  const BudgetSheet({super.key, this.edit});
  final Budget? edit;
  @override
  ConsumerState<BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends ConsumerState<BudgetSheet> {
  late final _base = ref.read(settingsProvider).baseCurrency;
  late final _amount =
      TextEditingController(text: widget.edit == null ? '' : moneyToInput(widget.edit!.amount, _base));
  late int? _category = widget.edit?.categoryId;
  late double _alert = (widget.edit?.alertPercent ?? 80).toDouble();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dao = ref.read(dbProvider).planningDao;
    return FormSheet(
      title: widget.edit == null ? 'New budget' : 'Edit budget',
      onSave: () => dao.setBudget(ref.workspaceId, _category, readMoney(_amount, _base), _alert.round()),
      onDelete: widget.edit == null
          ? null
          : () async {
              await dao.setBudget(ref.workspaceId, _category, 0, 0);
              return true;
            },
      children: [
        Picker<int?>(
          label: 'For',
          value: _category,
          items: {
            null: 'Whole month',
            for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
              if (!c.isIncome) c.id: c.name,
          },
          onChanged: widget.edit != null ? null : (v) => setState(() => _category = v),
        ),
        MoneyField(_amount, _base, label: 'Monthly limit'),
        Text('Warn me at ${_alert.round()}%'),
        Slider(
            value: _alert, min: 50, max: 100, divisions: 10, label: '${_alert.round()}%', onChanged: (v) => setState(() => _alert = v)),
      ],
    );
  }
}
