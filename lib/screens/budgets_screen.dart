import 'package:flutter/foundation.dart' show setEquals;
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
int allocated(List<BudgetStatus> budgets, Map<int, Set<int>> groups) {
  final own = {for (final b in budgets) if (b.budget.name == null && b.budget.categoryId != null) b.budget.categoryId!: b.limit};
  var total = 0;
  for (final b in budgets) {
    if (b.budget.name == null) continue;
    final inside = (groups[b.budget.id] ?? const {}).fold(0, (s, c) => s + (own.remove(c) ?? 0));
    total += inside > b.limit ? inside : b.limit;
  }
  return own.values.fold(total, (s, v) => s + v);
}

class BudgetRow extends StatelessWidget {
  const BudgetRow(this.status, this.categories, this.currency, {super.key, this.today, required this.onTap});

  /// Needed by a budget with dates of its own.
  final DateTime? today;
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
              ? Mark((b.window == null ? '🗂️' : '🗓️', const Color(0xFF6366F1)), size: 36)
              : Mark.category(category?.icon, size: 36),
      label: b.isOverall ? 'Whole month'.tr() : b.budget.name ?? category?.name ?? 'Budget'.tr(),
      value: formatMoney(b.spent, currency),
      fraction: b.ratio,
      state: b.state,
      detail: [
        if (b.window case final w?) ...[
          ?b.budget.every?.label,
          {shortDate(w.start), shortDate(plusDays(w.end, -1))}.join(' – '),
        ],
        if (b.budget.month != null) 'Only this month'.tr(),
        (b.remaining >= 0 ? '{amount} left of {limit}, {percent}% used' : '{amount} over {limit}, {percent}% used').tr({
          'amount': formatMoney(b.remaining.abs(), currency),
          'limit': formatMoney(b.limit, currency),
          'percent': (b.ratio * 100).round(),
        }),
        if (b.carry > 0) '{amount} moved from last month'.tr({'amount': formatMoney(b.carry, currency)}),
        if ((b.window, today) case (final w?, final today?))
          if (today.isBefore(w.start))
            'Starts {date}'.tr({'date': shortDate(w.start)})
          else if (daysBetween(today, w.end) case final days when days > 0) ...[
            trCount(days, '{n} day left', '{n} days left'),
            if (b.remaining > 0) '{amount} a day'.tr({'amount': formatMoney(b.remaining ~/ days, currency)}),
          ],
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
  bool _showUnlimited = false, _showFinished = false;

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
    final over = overall == null ? 0 : allocated(budgets, groups) - overall.limit;
    final limited = {for (final b in budgets) ...[?b.budget.categoryId, ...?groups[b.budget.id]]};
    final unlimited = [
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
        if (!c.isIncome && !limited.contains(c.id)) (c, month.byCategory[c.id] ?? 0),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final today = ref.watch(todayProvider);
    final dated = ref.watch(dateBudgetsProvider);
    bool isOver(BudgetStatus b) => !today.isBefore(b.window!.end);
    final finished = [for (final b in dated.reversed) if (isOver(b)) b];
    Widget dateRow(BudgetStatus b) =>
        BudgetRow(b, categories, base, today: today, onTap: () => showSheet(context, BudgetSheet(edit: b.budget)));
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
        MissingRates({for (final b in dated) ...b.missingRates}.difference(month.missingRates), onTap: () => openRates(context)),
        Section('Other dates'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const BudgetSheet(dates: true)), children: [
          if (dated.isEmpty) EmptyHint('Set a limit for a trip, a wedding, or for every week.'.tr()),
          for (final b in dated) if (!isOver(b)) dateRow(b),
          if (finished.isNotEmpty)
            Semantics(
              expanded: _showFinished,
              child: ListTile(
                title: Text('Finished'.tr()),
                trailing: Icon(_showFinished ? Icons.expand_less : Icons.expand_more),
                onTap: () => setState(() => _showFinished = !_showFinished),
              ),
            ),
          if (_showFinished) for (final b in finished) dateRow(b),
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
  const BudgetSheet({super.key, this.edit, this.category, this.period, this.dates = false});
  final Budget? edit;

  /// Whether a new budget starts as one for other dates than a month.
  final bool dates;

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
  late bool _isGroup = _dates ? _members.isNotEmpty : widget.edit?.name != null;
  late final _name = TextEditingController(text: widget.edit?.name);
  late final Set<int> _members = {...?ref.read(budgetGroupsProvider).value?[widget.edit?.id]};

  // Dates of its own.
  static const _newTag = -1;
  late bool _dates = widget.edit == null ? widget.dates : widget.edit!.start != null;
  late DateTime _start = dayOf(widget.edit?.start ?? ref.read(todayProvider));
  late DateTime _lastDay = dayOf(widget.edit?.lastDay ?? plusDays(_start, 6));
  late Frequency? _every = widget.edit?.every;
  late int? _tag = widget.edit?.tagId;
  final _tagName = TextEditingController();

  /// Null until the switch is touched.
  bool? _rollover;

  /// The budget for every month that saving replaces.
  Budget? _usual() => _isGroup
      ? widget.edit
      : (ref.read(budgetsProvider).value ?? const <Budget>[])
          .where((b) => b.name == null && b.month == null && b.categoryId == _category)
          .firstOrNull;

  bool _movesOn() => _rollover ?? _usual()?.rolloverFrom != null;

  /// What to store so that what is left moves on.
  ({DateTime? from, int carried}) _moveOn(int amount) {
    if (!_movesOn()) return (from: null, carried: 0);
    final old = _usual(), now = ref.read(currentPeriodProvider);
    if (old?.rolloverFrom == null) return (from: now.start, carried: 0);
    if (old!.amount == amount && (!_isGroup || setEquals(_members, ref.read(budgetGroupsProvider).value?[old.id]))) {
      return (from: old.rolloverFrom, carried: old.carried);
    }
    // What is left so far was counted with the old limit, and stays.
    return (from: now.start, carried: ref.read(carryProvider((old.id, now))));
  }

  Future<void> _saveDates(int amount, String name) async {
    final db = ref.read(dbProvider), ws = ref.workspaceId;
    if (_isGroup && _members.isEmpty) throw RuleException('Choose the categories this budget covers.'.tr());
    final tag = _tag == _newTag ? await ref.read(ledgerProvider).tag(ws, readText(_tagName, 'name')) : _tag;
    await db.planningDao.saveBudgetGroup(ws, name, _isGroup ? _members : const {}, amount, _alert.round(),
        id: widget.edit?.id, start: _start, lastDay: _every == null ? _lastDay : null, every: _every, tagId: tag);
  }

  /// By id, because the day in [Budget.month] is another one after the start of the month changed.
  Future<void> _saveLimit(int amount) {
    final db = ref.read(dbProvider), ws = ref.workspaceId;
    final move = _onlyMonth ? (from: null, carried: 0) : _moveOn(amount);
    return db.transaction(() async {
      for (final b in await db.select(db.budgets).get()) {
        if (b.workspaceId == ws && b.name == null && b.categoryId == _category && b.month != null && _period.contains(b.month!)) {
          await db.planningDao.deleteBudget(b.id);
        }
      }
      await db.planningDao.setBudget(ws, _category, amount, _alert.round(), 
          month: _onlyMonth ? _period.start : null, rolloverFrom: move.from, carried: move.carried);
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _name.dispose();
    _tagName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dao = ref.read(dbProvider).planningDao;
    final categories = [
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) if (!c.isIncome) c,
    ];
    ref.watch(budgetsProvider);
    // So it is loaded when saving reads it.
    if (_usual() case final b?) ref.watch(carryProvider((b.id, ref.watch(currentPeriodProvider))));
    return FormSheet(
      title: widget.edit == null ? 'New budget'.tr() : 'Edit budget'.tr(),
      onSave: () {
        final amount = readMoney(_amount, _base);
        if (!_isGroup && !_dates) return _saveLimit(amount);
        final name = readText(_name, 'name');
        if (_dates) return _saveDates(amount, name);
        if (_members.isEmpty) throw RuleException('Choose the categories this budget covers.'.tr());
        final move = _moveOn(amount);
        return dao.saveBudgetGroup(ref.workspaceId, name, _members, amount, _alert.round(),
            id: widget.edit?.id, rolloverFrom: move.from, carried: move.carried);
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
        if (widget.edit == null)
          PillTabs<bool>(
              items: {false: 'Monthly'.tr(), true: 'Other dates'.tr()},
              value: _dates,
              onChanged: (v) => setState(() {
                    _dates = v;
                    if (_category case final c? when v) {
                      _members.add(c);
                      _isGroup = true;
                      _category = null;
                    }
                  })),
        if (_dates) ...[
          TextInput(_name, 'Name'.tr(), hint: 'Trip to Aswan'.tr()),
          Picker<Frequency?>(
              label: 'Repeat'.tr(),
              value: _every,
              items: {null: 'Does not repeat'.tr(), for (final f in Frequency.values) f: f.label},
              onChanged: (v) => setState(() => _every = v)),
          // Moving one end past the other makes it a single day.
          Row(spacing: 12, children: [
            Expanded(
                child: DateField(_start, label: _every == null ? 'From' : 'First day', (d) => setState(() {
                          _start = dayOf(d);
                          if (_lastDay.isBefore(_start)) _lastDay = _start;
                        }))),
            if (_every == null)
              Expanded(
                  child: DateField(_lastDay, label: 'To', (d) => setState(() {
                            _lastDay = dayOf(d);
                            if (_lastDay.isBefore(_start)) _start = _lastDay;
                          }))),
          ]),
        ],
        Picker<int?>(
          label: 'For'.tr(),
          value: _isGroup ? _several : _category,
          items: {
            null: (_dates ? 'All spending' : 'Whole month').tr(),
            _several: (_dates ? 'Some categories' : 'Several categories together').tr(),
            if (!_dates) for (final c in categories) c.id: c.name.tr(),
          },
          onChanged: widget.edit != null && !_dates
              ? null
              : (v) => setState(() {
                    _isGroup = v == _several;
                    _category = _isGroup ? null : v;
                  }),
        ),
        if (_isGroup) ...[
          if (!_dates) TextInput(_name, 'Name'.tr(), hint: 'Eating'.tr()),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final c in categories)
              FilterChip(
                  label: Text(c.name.tr()),
                  selected: _members.contains(c.id),
                  onSelected: (on) => setState(() => on ? _members.add(c.id) : _members.remove(c.id))),
          ]),
        ],
        if (_dates) ...[
          Picker<int?>(
              label: 'Only with the tag'.tr(),
              value: _tag,
              items: {
                null: 'With any tag or none'.tr(),
                for (final t in ref.watch(tagsProvider).value ?? const <Tag>[]) t.id: t.name,
                _newTag: 'A new tag'.tr(),
              },
              onChanged: (v) => setState(() => _tag = v)),
          if (_tag == _newTag) TextInput(_tagName, 'Name of the tag'.tr()),
        ],
        if (!_isGroup && !_dates)
          PillTabs<bool>(
              items: {false: 'Every month'.tr(), true: 'Only {month}'.tr({'month': dateFormat('MMMM').format(_period.start)})},
              value: _onlyMonth,
              onChanged: (v) => setState(() => _onlyMonth = v)),
        MoneyField(_amount, _base, label: _dates ? 'Limit' : 'Monthly limit'),
        if (!_dates && (_isGroup || !_onlyMonth))
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Move what is left to the next month'.tr()),
              subtitle: Text('Spending too much does not lower the next month'.tr()),
              value: _movesOn(),
              onChanged: (v) => setState(() => _rollover = v)),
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
