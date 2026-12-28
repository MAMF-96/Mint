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
import '../repositories/ledger_repository.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/insight_widgets.dart';
import '../widgets/theme.dart';
import 'price_sheets.dart';
import 'range_report_screen.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';
import 'week_screen.dart';
import 'year_screen.dart';

Map<int, ({String name, String icon})> categoryMap(WidgetRef ref) => {
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) c.id: (name: c.name.tr(), icon: c.icon),
    };

/// The group of each category that has one. Income has none.
Map<int, String> categoryGroupMap(WidgetRef ref) => {
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
        if (!c.isIncome) c.id: groupOf(c.groupName, c.icon),
    };

/// What the limits below the whole month's add up to. A category can have its own limit and be
/// in named budgets too, so each named budget counts as the larger of its limit and the limits
/// of its categories, and each category's limit is counted once.
int allocated(List<Budget> budgets, Map<int, Set<int>> groups) {
  final own = {for (final b in budgets) if (b.name == null && b.categoryId != null) b.categoryId!: b.amount};
  var total = 0;
  for (final b in budgets) {
    if (b.name == null) continue;
    final inside = (groups[b.id] ?? const {}).fold(0, (s, c) => s + (own.remove(c) ?? 0));
    total += inside > b.amount ? inside : b.amount;
  }
  return own.values.fold(total, (s, v) => s + v);
}

class BudgetRow extends StatelessWidget {
  const BudgetRow(this.status, this.categories, this.currency, {super.key, required this.onTap});
  final BudgetStatus status;
  final Map<int, ({String name, String icon})> categories;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = status;
    final category = categories[b.budget.categoryId];
    return ShareRow(
      leading: b.isOverall
          ? const Mark(('🎯', Color(0xFF0A7EA4)), size: 36)
          : b.budget.name != null
              ? const Mark(('🗂️', Color(0xFF6366F1)), size: 36)
              : Mark.category(category?.icon, size: 36),
      label: b.isOverall ? 'Whole month'.tr() : b.budget.name ?? category?.name ?? 'Budget'.tr(),
      value: formatMoney(b.spent, currency),
      fraction: b.ratio,
      state: b.state,
      detail: [
        if (b.budget.month != null) 'Only this month'.tr(),
        (b.remaining >= 0 ? '{amount} left of {limit}, {percent}% used' : '{amount} over {limit}, {percent}% used').tr({
          'amount': formatMoney(b.remaining.abs(), currency),
          'limit': formatMoney(b.budget.amount, currency),
          'percent': (b.ratio * 100).round(),
        }),
      ].join(' · '),
      onTap: onTap,
    );
  }
}

class BudgetsScreen extends ConsumerStatefulWidget {
  const BudgetsScreen({super.key});
  @override
  ConsumerState<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends ConsumerState<BudgetsScreen> {
  int _offset = 0;
  bool _showUnlimited = false;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(tabViewProvider('Insights'));
    final base = ref.watch(settingsProvider).baseCurrency;
    final now = ref.watch(currentPeriodProvider);
    final period = now.shift(_offset);
    final month = ref.watch(summaryProvider(period));
    final budgets = ref.watch(budgetStatusProvider(period));
    final categories = categoryMap(ref);
    final groups = ref.watch(budgetGroupsProvider).value ?? const <int, Set<int>>{};
    final overall = budgets.where((b) => b.isOverall).firstOrNull;
    final over = overall == null ? 0 : allocated([for (final b in budgets) b.budget], groups) - overall.budget.amount;
    final limited = {for (final b in budgets) ...[?b.budget.categoryId, ...?groups[b.budget.id]]};
    final unlimited = [
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
        if (!c.isIncome && !limited.contains(c.id)) (c, month.byCategory[c.id] ?? 0),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final forecast = ref.watch(forecastProvider);
    final prices = ref.watch(pricesProvider);
    final inflation = averageChange(prices);
    // Six bars at a time from the twelve months loaded.
    final last = _offset < -5 ? -6 : 0;
    final months = [
      for (var i = last - 5; i <= last; i++) (now.shift(i), ref.watch(summaryProvider(now.shift(i)))),
    ];
    final previous = ref.watch(summaryProvider(period.shift(-1)));
    final change = month.expense - previous.expense;
    final lastDay = DateTime(period.end.year, period.end.month, period.end.day - 1);

    return TitledPage('Insights'.tr(), children: [
      PillTabs<int>(
          items: {0: 'Month'.tr(), 1: 'Budgets'.tr(), 2: 'Reports'.tr()},
          value: view,
          onChanged: (v) => ref.read(tabViewProvider('Insights').notifier).show(v)),
      if (view < 2) ...[
        gap,
        Pager(
            period.start.day == 1
                ? monthYear(period.start)
                : '${shortDate(period.start)} – ${shortDate(lastDay)}',
            previous: 'Previous month'.tr(),
            next: 'Next month'.tr(),
            onPrevious: _offset <= -11 ? null : () => setState(() => _offset--),
            onNext: _offset >= 0 ? null : () => setState(() => _offset++)),
        MissingRates(month.missingRates, onTap: () => openRates(context)),
      ],
      if (view == 0) ...[
        gap,
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              MoneyStats([
                ('Income'.tr(), month.income),
                ('Spending'.tr(), month.expense),
                ('Saved'.tr(), month.income - month.expense),
              ], base),
              if (previous.expense > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                      change == 0
                          ? 'Same spending as the month before'.tr()
                          : (change > 0 ? '{amount} more than the month before' : '{amount} less than the month before')
                              .tr({'amount': formatMoney(change.abs(), base)}),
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
        Section('Where it went'.tr(), children: [
          CategoryBreakdown(
            summary: month,
            categories: categories,
            groups: categoryGroupMap(ref),
            currency: base,
            rows: true,
            onTap: (id) => openTxns(context, categories[id]?.name ?? 'Category'.tr(),
                TxFilter(categoryId: id, from: period.start, to: period.end)),
          ),
        ]),
        if (_offset == 0 && forecast != null)
          Section('Next {n} days'.tr({'n': upcomingWindow.inDays}), children: [
            Padding(padding: const EdgeInsets.all(16), child: _Forecast(forecast.line, forecast.daily, base, now.end)),
          ]),
      ] else if (view == 1) ...[
        Section('Budgets'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, BudgetSheet(period: period)), children: [
          if (budgets.isEmpty) EmptyHint('Set a monthly limit, overall or per category, and Mint warns you before you pass it.'.tr()),
          for (final b in budgets)
            BudgetRow(b, categories, base, onTap: () => showSheet(context, BudgetSheet(edit: b.budget, period: period))),
          if (over > 0)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                  'The other budgets add up to {amount} more than the whole month allows.'.tr({'amount': formatMoney(over, base)}),
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          if (unlimited.isNotEmpty)
            Semantics(
              expanded: _showUnlimited,
              child: ListTile(
                title: Text((_showUnlimited ? 'Without a budget' : 'Show categories without a budget').tr()),
                trailing: Icon(_showUnlimited ? Icons.expand_less : Icons.expand_more),
                onTap: () => setState(() => _showUnlimited = !_showUnlimited),
              ),
            ),
          if (_showUnlimited)
            for (final (c, spent) in unlimited)
              ListTile(
                leading: Mark.category(c.icon, size: 36),
                title: Text(c.name.tr()),
                subtitle: Text('{amount} spent'.tr({'amount': formatMoney(spent, base)})),
                trailing: TextButton(
                    onPressed: () => showSheet(context, BudgetSheet(category: c.id, period: period)),
                    child: Text('Set'.tr(), semanticsLabel: 'Set a budget for {name}'.tr({'name': c.name.tr()}))),
              ),
        ]),
      ] else ...[
        Section('Look back'.tr(), children: [
          for (final (icon, title, page) in const <(IconData, String, Widget)>[
            (Icons.view_week_outlined, 'Weekly review', WeekScreen()),
            (Icons.emoji_events_outlined, 'Year in review', YearScreen()),
            (Icons.date_range, 'Report for any dates', RangeReportScreen()),
          ])
            ListTile(
                leading: Icon(icon),
                title: Text(title.tr()),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page))),
        ]),
        Section('Prices'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const PriceSheet()), children: [
          if (prices.isEmpty) EmptyHint('Note what you pay for oil, rice or fuel and see how much dearer it gets.'.tr()),
          if (inflation != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your own inflation'.tr(), style: Theme.of(context).textTheme.bodySmall),
                Text(formatChange(inflation), style: Theme.of(context).textTheme.headlineSmall),
                Text('Average change against the oldest price of the last 12 months'.tr(),
                    style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          for (final p in prices) PriceTile(p),
        ]),
      ],
    ]);
  }
}

class BudgetSheet extends ConsumerStatefulWidget {
  const BudgetSheet({super.key, this.edit, this.category, this.period});
  final Budget? edit;

  /// The category a new budget starts with.
  final int? category;

  /// The month "only this month" is about. Null is the current one.
  final Period? period;
  @override
  ConsumerState<BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends ConsumerState<BudgetSheet> {
  late final _base = ref.read(settingsProvider).baseCurrency;
  late final _amount =
      TextEditingController(text: widget.edit == null ? '' : moneyToInput(widget.edit!.amount, _base));
  late int? _category = widget.edit?.categoryId ?? widget.category;
  late final Period _period = widget.period ?? ref.read(currentPeriodProvider);
  late bool _onlyMonth = widget.edit?.month != null;
  late double _alert = (widget.edit?.alertPercent ?? 80).toDouble();

  // A limit over several categories.
  static const _several = -1;
  late bool _isGroup = widget.edit?.name != null;
  late final _name = TextEditingController(text: widget.edit?.name);
  late final Set<int> _members = {...?ref.read(budgetGroupsProvider).value?[widget.edit?.id]};

  /// By id, because the day in [Budget.month] is another one after the start of the month changed.
  Future<void> _saveLimit(int amount) {
    final db = ref.read(dbProvider), ws = ref.workspaceId;
    return db.transaction(() async {
      for (final b in await db.select(db.budgets).get()) {
        if (b.workspaceId == ws && b.name == null && b.categoryId == _category && b.month != null && _period.contains(b.month!)) {
          await db.planningDao.deleteBudget(b.id);
        }
      }
      await db.planningDao.setBudget(ws, _category, amount, _alert.round(), month: _onlyMonth ? _period.start : null);
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dao = ref.read(dbProvider).planningDao;
    final categories = [
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) if (!c.isIncome) c,
    ];
    return FormSheet(
      title: widget.edit == null ? 'New budget'.tr() : 'Edit budget'.tr(),
      onSave: () {
        final amount = readMoney(_amount, _base);
        if (!_isGroup) return _saveLimit(amount);
        final name = readText(_name, 'name');
        if (_members.isEmpty) throw RuleException('Choose the categories this budget covers.'.tr());
        return dao.saveBudgetGroup(ref.workspaceId, name, _members, amount, _alert.round(), id: widget.edit?.id);
      },
      onDelete: widget.edit == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete this budget?'.tr(), 
                  (widget.edit!.month == null ? 'Your transactions stay.' : 'The usual limit, if there is one, is back for this month.').tr(),
                  action: 'Delete'.tr())) {
                return false;
              }
              await dao.deleteBudget(widget.edit!.id);
              return true;
            },
      children: [
        Picker<int?>(
          label: 'For'.tr(),
          value: _isGroup ? _several : _category,
          items: {
            null: 'Whole month'.tr(),
            _several: 'Several categories together'.tr(),
            for (final c in categories) c.id: c.name.tr(),
          },
          onChanged: widget.edit != null
              ? null
              : (v) => setState(() {
                    _isGroup = v == _several;
                    _category = _isGroup ? null : v;
                  }),
        ),
        if (_isGroup) ...[
          TextInput(_name, 'Name'.tr(), hint: 'Eating'.tr()),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final c in categories)
              FilterChip(
                  label: Text(c.name.tr()),
                  selected: _members.contains(c.id),
                  onSelected: (on) => setState(() => on ? _members.add(c.id) : _members.remove(c.id))),
          ]),
        ],
        if (!_isGroup)
          PillTabs<bool>(
              items: {false: 'Every month'.tr(), true: 'Only {month}'.tr({'month': dateFormat('MMMM').format(_period.start)})},
              value: _onlyMonth,
              onChanged: (v) => setState(() => _onlyMonth = v)),
        MoneyField(_amount, _base, label: 'Monthly limit'.tr()),
        Text('Warn me at {percent}%'.tr({'percent': _alert.round()})),
        Slider(
            value: _alert, min: 50, max: 100, divisions: 10, label: '${_alert.round()}%', onChanged: (v) => setState(() => _alert = v)),
      ],
    );
  }
}

class _Forecast extends StatelessWidget {
  const _Forecast(this.line, this.daily, this.currency, this.monthEnd);
  final List<(DateTime, int)> line;
  final int daily;
  final String currency;
  final DateTime monthEnd;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final below = line.where((d) => d.$2 < 0).firstOrNull;
    final end = line.lastWhere((d) => d.$1.isBefore(monthEnd), orElse: () => line.first);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Expected at the end of this month'.tr(), style: text.bodySmall),
      BigMoney(formatMoney(end.$2, currency), style: text.headlineSmall),
      if (below != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(spacing: 6, children: [
            Icon(Icons.warning_amber_rounded, size: 18, color: Theme.of(context).colorScheme.error),
            Expanded(
                child: Text(below == line.first ? 'Below zero now'.tr() : 'Below zero from {date}'.tr({'date': shortDate(below.$1)}),
                    style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error))),
          ]),
        ),
      const SizedBox(height: 12),
      BalanceLine(line, currency),
      const SizedBox(height: 8),
      Text('Bills and income in your plan, and {amount} a day of usual spending. Credit cards are left out.'
              .tr({'amount': formatMoney(daily, currency)}),
          style: text.bodySmall),
    ]);
  }
}
