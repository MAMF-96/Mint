import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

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
import '../widgets/upcoming_tile.dart';
import 'settings_screen.dart';

/// A month of bills and money in, with the chosen day listed below.
class BillsCalendarPage extends ConsumerStatefulWidget {
  const BillsCalendarPage({super.key});
  @override
  ConsumerState<BillsCalendarPage> createState() => _BillsCalendarPageState();
}

class _BillsCalendarPageState extends ConsumerState<BillsCalendarPage> {
  late DateTime _day = ref.read(todayProvider);
  late DateTime _month = DateTime(_day.year, _day.month);
  var _filter = BillFilter.all;

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    final end = DateTime(_month.year, _month.month + 1);
    final items = ref.watch(upcomingUntilProvider(end));
    final byDay = <DateTime, List<Upcoming>>{};
    final shown = items.where(_filter.shows).toList();
    for (final u in shown) {
      (byDay[dayOf(u.date)] ??= []).add(u);
    }
    final month = [for (final u in shown) if (!u.date.isBefore(_month)) u];
    final rates = ref.watch(ratesProvider);
    final toPay = sumInBase([for (final u in month) if (!u.incoming && !BillFilter.isMove(u)) (u.amount, u.currency)], rates);
    final toCome = sumInBase([for (final u in month) if (u.incoming) (u.amount, u.currency)], rates);
    final earlier = _month == DateTime(today.year, today.month)
        ? sumInBase([for (final u in shown) if (!u.incoming && !BillFilter.isMove(u) && u.date.isBefore(_month)) (u.amount, u.currency)], rates).total
        : 0;
    final kinds = {for (final u in month) BillFilter.of(u)};
    // Back to the oldest unpaid bill, and a year ahead.
    final now = DateTime(today.year, today.month);
    final oldest = items.isEmpty || items.first.date.isAfter(now) ? now : items.first.date;
    final text = Theme.of(context).textTheme;
    final local = MaterialLocalizations.of(context);
    final first = local.firstDayOfWeekIndex;
    final blanks = (_month.weekday - first) % 7;
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    void go(int months) => setState(() {
          _month = DateTime(_month.year, _month.month + months);
          _day = _month == now ? today : _month;
        });

    return Scaffold(
      appBar: AppBar(title: Text('Bills calendar'.tr())),
      body: ListView(padding: pagePadding.copyWith(left: 0, right: 0), children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            IconButton(
                tooltip: 'Previous month'.tr(),
                onPressed: _month.isAfter(oldest) ? () => go(-1) : null,
                icon: const Icon(Icons.chevron_left)),
            Expanded(
                child: Semantics(
                    header: true,
                    liveRegion: true,
                    child: Text(monthYear(_month), textAlign: TextAlign.center, style: text.titleMedium))),
            IconButton(
                tooltip: 'Next month'.tr(),
                onPressed: _month.isBefore(DateTime(now.year + 1, now.month)) ? () => go(1) : null,
                icon: const Icon(Icons.chevron_right)),
          ]),
        ),
        Padding(
          // Narrow edges keep each day 48 wide on a 360 screen.
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                MoneyStats([('Left to pay this month'.tr(), toPay.total), ('To come in'.tr(), toCome.total)],
                    ref.watch(settingsProvider).baseCurrency),
                if (earlier > 0)
                  Text('{amount} from earlier months is not paid yet.'.tr({'amount': formatMoney(earlier, ref.watch(settingsProvider).baseCurrency)}),
                      style: text.bodySmall),
                if (kinds.contains(BillFilter.cards) && (kinds.contains(BillFilter.bills) || kinds.contains(BillFilter.debts)))
                  Text('What you pay by card can be in a card bill too, so it can count twice here.'.tr(), style: text.bodySmall),
                MissingRates({...toPay.missing, ...toCome.missing}, onTap: () => openRates(context)),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(spacing: 8, children: [
                for (final f in BillFilter.values)
                  ChoiceChip(
                      showCheckmark: false,
                      label: Text(f.label),
                      selected: f == _filter,
                      onSelected: (_) => setState(() => _filter = f)),
              ]),
            ),
            ExcludeSemantics(
              child: Row(children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                      child: Text(local.narrowWeekdays[(first + i) % 7],
                          textAlign: TextAlign.center, style: text.labelMedium)),
              ]),
            ),
            for (var start = 1 - blanks; start <= days; start += 7)
              Row(children: [
                for (var d = start; d < start + 7; d++)
                  Expanded(
                    child: d < 1 || d > days
                        ? const SizedBox(height: 56)
                        : _DayCell(
                            DateTime(_month.year, _month.month, d),
                            byDay[DateTime(_month.year, _month.month, d)] ?? const [],
                            selected: d == _day.day,
                            isToday: DateTime(_month.year, _month.month, d) == today,
                            onTap: () => setState(() => _day = DateTime(_month.year, _month.month, d))),
                  ),
              ]),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(spacing: 16, runSpacing: 4, alignment: WrapAlignment.center, children: [
            for (final (icon, label) in [(Icons.remove_circle, 'To pay'.tr()), (Icons.add_circle_outline, 'Money in'.tr())])
              Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                Icon(icon, size: 16, color: icon == Icons.add_circle_outline ? context.gain : null),
                Text(label, style: text.bodySmall),
              ]),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Section(relativeDay(_day, today) == shortDate(_day) ? shortDate(_day) : '{day}, {date}'.tr({'day': relativeDay(_day, today), 'date': shortDate(_day)}), children: [
            if (byDay[_day] == null) EmptyHint('Nothing on this day.'.tr()),
            for (final u in byDay[_day] ?? const <Upcoming>[]) UpcomingTile(u),
          ]),
        ),
      ]),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell(this.day, this.items, {required this.selected, required this.isToday, required this.onTap});
  final DateTime day;
  final List<Upcoming> items;
  final bool selected, isToday;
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
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            color: selected ? scheme.secondaryContainer : null,
            border: selected ? Border.all(color: scheme.primary, width: 1.5) : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${day.day}',
                  style: text.bodyMedium?.copyWith(
                      color: selected ? scheme.onSecondaryContainer : null,
                      fontWeight: isToday ? FontWeight.w700 : null,
                      decoration: isToday ? TextDecoration.underline : null)),
              SizedBox(
                height: 16,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (bills) Icon(Icons.remove_circle, size: 14, color: selected ? scheme.onSecondaryContainer : null),
                  if (money) Icon(Icons.add_circle_outline, size: 14, color: context.gain),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
