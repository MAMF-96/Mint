import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/insights.dart';
import '../models/money.dart';
import '../models/plans.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/insight_widgets.dart';
import '../widgets/theme.dart';
import '../widgets/txn_tile.dart';
import '../widgets/upcoming_tile.dart';
import 'add_menu.dart';
import 'budgets_screen.dart';
import 'settings_screen.dart';

/// Everything to pay and to come in a month: the total, a calendar with the logo
/// of each bill on its day, and the list, which a tap on a day narrows.
class BillsCalendarPage extends ConsumerStatefulWidget {
  const BillsCalendarPage({super.key});
  @override
  ConsumerState<BillsCalendarPage> createState() => _BillsCalendarPageState();
}

class _BillsCalendarPageState extends ConsumerState<BillsCalendarPage> {
  late DateTime _month = () {
    final today = ref.read(todayProvider);
    return DateTime(today.year, today.month);
  }();

  /// Null while the whole month is listed.
  DateTime? _day;
  var _filter = BillFilter.all;
  bool _explained = false;

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    final now = DateTime(today.year, today.month);
    final end = DateTime(_month.year, _month.month + 1);
    final rates = ref.watch(ratesProvider);
    final base = ref.watch(settingsProvider).baseCurrency;
    String money(int v) => formatMoney(v, base);
    final categories = categoryMap(ref);
    final toPay = _filter.counts;
    ({int total, Set<String> missing}) sum(Iterable<Upcoming> list) => sumInBase([for (final u in list) (u.amount, u.currency)], rates);

    // A month further, for what starts after this one.
    final ahead = ref.watch(upcomingUntilProvider(DateTime(end.year, end.month + 1)));
    final all = [for (final u in ahead) if (u.date.isBefore(end)) u];
    final shown = all.where(_filter.shows).toList();
    final month = [for (final u in shown) if (!u.date.isBefore(_month)) u];
    final earlier = _month == now ? [for (final u in shown) if (u.date.isBefore(_month)) u] : const <Upcoming>[];
    // By title too: a gam'eya has shares and a payout, a certificate interest and an end.
    final here = {for (final u in shown) (u.kind, u.id, u.title)};
    final after = <(UpcomingKind, int, String), Upcoming>{};
    for (final u in ahead.where(_filter.shows)) {
      if (!u.date.isBefore(end) && !here.contains((u.kind, u.id, u.title))) after.putIfAbsent((u.kind, u.id, u.title), () => u);
    }
    final settled = _settled();
    final paid = [
      for (final (kind, t) in settled)
        if (!t.date.isBefore(_month) && t.date.isBefore(end) && (_filter == BillFilter.all || _filter == kind)) t,
    ];

    final due = sum(month.where(toPay));
    final toCome = sum(month.where((u) => u.incoming));
    final late = sum(earlier.where(toPay)).total;
    final count = month.where((u) => toPay(u) && u.amount > 0).length;
    final onCards = _filter == BillFilter.all ? sum(month.where((u) => u.card != null)).total : 0;
    // Back to the oldest thing there is to show, and a year ahead.
    final oldest = [
      if (ahead.isNotEmpty) ahead.first.date,
      for (final (_, t) in settled) t.date,
    ].fold(now, (a, b) => b.isBefore(a) ? b : a);

    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final name = dateFormat('MMMM').format(_month);
    void go(int months) => setState(() {
          _month = DateTime(_month.year, _month.month + months);
          _day = null;
        });

    Widget group(String title, Iterable<Upcoming> list) {
      final out = sum(list.where(toPay)).total;
      final into = sum(list.where((u) => u.incoming)).total;
      return list.isEmpty
          ? const SizedBox.shrink()
          : Section(title,
              total: out == 0 && into > 0 ? formatMoney(into, base, sign: true) : money(out),
              children: [for (final u in list) UpcomingTile(u)]);
    }

    final week = DateTime(today.year, today.month, today.day + 7);
    final day = _day;
    return Scaffold(
      appBar: AppBar(title: Text('Bills calendar'.tr()), actions: [
        IconButton(tooltip: 'Add'.tr(), onPressed: () => showAddMenu(context, tab: AddTab.plan), icon: const Icon(Icons.add)),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Pager(monthYear(_month),
              previous: 'Previous month'.tr(),
              next: 'Next month'.tr(),
              onPrevious: _month.isAfter(oldest) ? () => go(-1) : null,
              onNext: _month.isBefore(DateTime(now.year + 1, now.month)) ? () => go(1) : null),
        ),
      ),
      body: ListView(padding: pagePadding.copyWith(left: 0, right: 0), children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              liveRegion: true,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Left to pay in {month}'.tr({'month': name}),
                    style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                BigMoney(money(due.total), style: text.displaySmall),
              ]),
            ),
            if (count == 0 && toCome.total == 0)
              Text('Nothing to pay in {month}.'.tr({'month': name}))
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  iconAlignment: IconAlignment.end,
                  onPressed: () => setState(() => _explained = !_explained),
                  icon: Icon(_explained ? Icons.expand_less : Icons.expand_more),
                  label: Text('${trCount(count, '{n} payment', '{n} payments')} · ${'How it adds up'.tr()}'),
                ),
              ),
            if (_explained)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(spacing: 8, children: [
                    for (final f in BillFilter.values)
                      if (f != BillFilter.all && sum(month.where((u) => toPay(u) && f.shows(u))).total > 0)
                        _SumRow(f.label, money(sum(month.where((u) => toPay(u) && f.shows(u))).total)),
                    _SumRow('Left to pay'.tr(), money(due.total), strong: true),
                    if (toCome.total > 0) _SumRow('To come in'.tr(), money(toCome.total), color: context.gain),
                  ]),
                ),
              ),
            if (late > 0)
              Text('{amount} from earlier months is not paid yet.'.tr({'amount': money(late)}), style: text.bodySmall),
            if (onCards > 0)
              Text('{amount} will be charged to your cards. It counts once, in the card bill.'.tr({'amount': money(onCards)}),
                  style: text.bodySmall),
            MissingRates({...due.missing, ...toCome.missing}, onTap: () => openRates(context)),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(spacing: 8, children: [
            for (final f in BillFilter.values)
              ChoiceChip(
                  showCheckmark: false,
                  label: Text(f.label),
                  selected: f == _filter,
                  onSelected: (_) => setState(() => _filter = f)),
          ]),
        ),
        Padding(
          // Narrow edges keep each day 48 wide on a 360 screen.
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _MonthGrid(_month, today, month, paid, categories,
              selected: day, onTap: (d) => setState(() => _day = d == _day ? null : d)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (day != null)
              Section(
                relativeDay(day, today) == shortDate(day)
                    ? shortDate(day)
                    : '{day}, {date}'.tr({'day': relativeDay(day, today), 'date': shortDate(day)}),
                action: 'Whole month'.tr(),
                onAction: () => setState(() => _day = null),
                children: [
                  for (final u in month) if (dayOf(u.date) == day) UpcomingTile(u),
                  for (final t in paid) if (dayOf(t.date) == day) TxnTile(t, showDate: true),
                  if (!month.any((u) => dayOf(u.date) == day) && !paid.any((t) => dayOf(t.date) == day))
                    EmptyHint('Nothing on this day.'.tr()),
                ],
              )
            else ...[
              if (_month == now) ...[
                group('Late'.tr(), [...earlier, for (final u in month) if (u.date.isBefore(today)) u]),
                group('Next 7 days'.tr(), [for (final u in month) if (!u.date.isBefore(today) && u.date.isBefore(week)) u]),
                group('Later in {month}'.tr({'month': name}), [for (final u in month) if (!u.date.isBefore(week)) u]),
              ] else
                group('In {month}'.tr({'month': name}), month),
              if (paid.isNotEmpty)
                Section('Paid and received'.tr(), children: [for (final t in paid) TxnTile(t, showDate: true)]),
              if (after.isNotEmpty) ...[
                Section('After {month}'.tr({'month': name}), children: [for (final u in after.values) UpcomingTile(u)]),
                Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                    child: Text('Not counted in the total above.'.tr(), style: text.bodySmall)),
              ],
              if (month.isEmpty && earlier.isEmpty && paid.isEmpty && after.isEmpty)
                EmptyHint('Bills, installments and card payments will show here.'.tr()),
            ],
          ]),
        ),
      ]),
    );
  }

  /// Bills, installments, shares and card payments already recorded, newest first.
  /// Only months the history covers in full, so none shows half of what was paid.
  List<(BillFilter, Txn)> _settled() {
    final cards = {
      for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) if (a.type == AccountType.card) a.id,
    };
    final start = ref.watch(currentPeriodProvider).shift(-11).start;
    final from = start.day == 1 ? start : DateTime(start.year, start.month + 1);
    return [
      for (final d in ref.watch(debtsProvider))
        for (final t in d.payments) if (!DebtStatus.isDiscount(d.debt, t)) (BillFilter.debts, t),
      for (final c in ref.watch(circlesProvider)) for (final t in c.moves) (BillFilter.circles, t),
      for (final t in ref.watch(historyProvider).value ?? const <Txn>[])
        if (t.debtId == null && t.circleId == null)
          if (cards.contains(t.toAccountId))
            (BillFilter.cards, t)
          else if (t.recurringId != null)
            (t.type.isExpense ? BillFilter.bills : BillFilter.other, t),
    ].where((x) => !x.$2.date.isBefore(from)).toList()
      ..sort((a, b) => b.$2.date.compareTo(a.$2.date));
  }
}

class _SumRow extends StatelessWidget {
  const _SumRow(this.label, this.amount, {this.strong = false, this.color});
  final String label, amount;
  final bool strong;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = strong ? Theme.of(context).textTheme.titleSmall : Theme.of(context).textTheme.bodyMedium;
    return MergeSemantics(
      child: Row(spacing: 12, children: [
        Expanded(child: Text(label, style: style)),
        Expanded(child: BigMoney(amount, alignment: AlignmentDirectional.centerEnd, style: style?.copyWith(color: color))),
      ]),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid(this.month, this.today, this.items, this.paid, this.categories, {required this.selected, required this.onTap});
  final DateTime month, today;
  final List<Upcoming> items;
  final List<Txn> paid;
  final Map<int, ({String name, String icon})> categories;
  final DateTime? selected;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final local = MaterialLocalizations.of(context);
    final first = local.firstDayOfWeekIndex;
    final blanks = (month.weekday - first) % 7;
    final days = DateTime(month.year, month.month + 1, 0).day;
    final byDay = <int, List<Upcoming>>{};
    for (final u in items) {
      (byDay[u.date.day] ??= []).add(u);
    }
    final done = {for (final t in paid) t.date.day};
    return Column(children: [
      ExcludeSemantics(
        child: Row(children: [
          for (var i = 0; i < 7; i++)
            Expanded(
                child: Text(local.narrowWeekdays[(first + i) % 7],
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium)),
        ]),
      ),
      for (var start = 1 - blanks; start <= days; start += 7)
        Row(children: [
          for (var d = start; d < start + 7; d++)
            Expanded(
              child: d < 1 || d > days
                  ? const SizedBox(height: 68)
                  : _DayCell(DateTime(month.year, month.month, d), byDay[d] ?? const [], categories,
                      paid: done.contains(d),
                      selected: DateTime(month.year, month.month, d) == selected,
                      isToday: DateTime(month.year, month.month, d) == today,
                      onTap: () => onTap(DateTime(month.year, month.month, d))),
            ),
        ]),
    ]);
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell(this.day, this.items, this.categories, {required this.paid, required this.selected, required this.isToday, required this.onTap});
  final DateTime day;
  final List<Upcoming> items;
  final Map<int, ({String name, String icon})> categories;
  final bool paid, selected, isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    // A warranty that ends is listed for its day but is not a bill.
    final bills = items.any((u) => !u.incoming && u.kind != UpcomingKind.warranty);
    final money = items.any((u) => u.incoming);
    return Semantics(
      button: true,
      selected: selected,
      label: [
        '{month} {day}'.tr({'month': DateFormat.MMMM().format(day).tr(), 'day': day.day}),
        if (isToday) 'Today'.tr(),
        if (bills) 'To pay'.tr(),
        if (money) 'Money in'.tr(),
        if (paid) 'Already paid'.tr(),
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            height: 64,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: selected || items.isNotEmpty ? scheme.secondaryContainer : scheme.surfaceContainerHighest.withValues(alpha: 0.4),
              border: selected ? Border.all(color: scheme.primary, width: 2) : null,
              borderRadius: BorderRadius.circular(12),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(mainAxisSize: MainAxisSize.min, spacing: 2, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: isToday ? ShapeDecoration(color: scheme.primary, shape: const StadiumBorder()) : null,
                  child: Text('${day.day}',
                      style: text.bodyMedium?.copyWith(
                          color: isToday ? scheme.onPrimary : items.isNotEmpty || selected ? scheme.onSecondaryContainer : null,
                          fontWeight: isToday ? FontWeight.w700 : null)),
                ),
                SizedBox(
                  height: 30,
                  child: Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: [
                    // One big logo, two side by side, or one and how many more.
                    for (final u in items.take(items.length == 2 ? 2 : 1))
                      upcomingMark(u, size: items.length == 1 ? 30 : 21, icon: categories[u.categoryId]?.icon),
                    if (items.length > 2)
                      Text('+${items.length - 1}',
                          style: text.labelSmall?.copyWith(color: scheme.onSecondaryContainer)),
                    if (items.isEmpty && paid) Icon(Icons.check_circle, size: 16, color: context.gain),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
