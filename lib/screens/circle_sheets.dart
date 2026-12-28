import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/outcome.dart';
import 'plan_sheets.dart';

String circleDetail(CircleStatus c, DateTime today) => c.isDone
    ? 'Finished'.tr()
    : [
        '{n} of {m} paid'.tr({'n': c.sharesPaid, 'm': c.circle.members}),
        if (c.nextDue case final next?) nextDay(next, today),
        c.isReceived ? 'pot received'.tr() : 'pot in turn {n}, {date}'.tr({'n': c.nextTurn, 'date': shortDate(c.payoutDate)}),
      ].join(' · ');

class CircleSheet extends ConsumerStatefulWidget {
  const CircleSheet({super.key, this.edit});
  final Circle? edit;
  @override
  ConsumerState<CircleSheet> createState() => _CircleSheetState();
}

class _CircleSheetState extends ConsumerState<CircleSheet> {
  late final c = widget.edit;
  late final _name = TextEditingController(text: c?.name);
  late final _share = TextEditingController(text: c == null ? '' : moneyToInput(c!.share, c!.currency));
  late final _members = TextEditingController(text: '${c?.members ?? 10}');
  final _pots = TextEditingController(text: '0'), _paid = TextEditingController(text: '0');
  late final _chosen = {if (c != null) ...CircleStatus(c!, const []).turns};
  late String _currency = c?.currency ?? ref.read(settingsProvider).baseCurrency;
  late DateTime _start = c?.startDate ?? dayOf(DateTime.now());
  bool _received = false;

  @override
  void dispose() {
    for (final c in [_name, _share, _members, _pots, _paid]) {
      c.dispose();
    }
    super.dispose();
  }

  static int _count(TextEditingController c) => int.tryParse(asciiDigits(c.text.trim())) ?? 0;

  @override
  Widget build(BuildContext context) {
    final running = c == null && _start.isBefore(dayOf(DateTime.now()));
    final members = _count(_members), valid = members >= 2 && members <= 120;
    // Turns past the last share come back if the number was only being retyped.
    final turns = [for (final t in _chosen) if (t <= members) t]..sort();
    final several = turns.length > 1;
    final share = parseMoney(_share.text, _currency) ?? 0;
    return FormSheet(
      outcome: Outcome(lines: [
        if (valid && share > 0 && turns.isNotEmpty) ...[
          'You pay {amount} a month for {n} months, until {month}.'.tr({
            'amount': formatMoney(share * turns.length, _currency), 'n': members,
            'month': dateFormat('yMMMM').format(addMonths(_start, members - 1)), //
          }),
          for (final t in turns.take(3))
            'You take {amount} in {month}.'.tr({
              'amount': formatMoney(share * members, _currency), 'month': dateFormat('yMMMM').format(addMonths(_start, t - 1)), //
            }),
          if (turns.length > 3) 'And {n} more.'.tr({'n': turns.length - 3}),
        ],
      ]),
      title: c == null ? "New gam'eya".tr() : 'Edit {name}'.tr({'name': c!.name}),
      onSave: () async {
        if (!valid) throw RuleException('Enter how many shares there are, from 2 to 120.'.tr());
        final name = readText(_name, 'name'), share = readMoney(_share, _currency);
        if (turns.isEmpty) throw RuleException('Choose the month you take the pot.'.tr());
        if (c != null && turns.length < _chosen.length) {
          setState(() => _chosen.removeWhere((t) => t > members));
          throw RuleException('One of your turns is past the last share. Choose your turns again.'.tr());
        }
        final row = CirclesCompanion.insert(
          workspaceId: ref.workspaceId,
          name: name,
          share: share,
          currency: _currency,
          members: members,
          myTurn: turns.first,
          extraTurns: Value(turns.skip(1).join(',')),
          startDate: _start,
        );
        if (c != null) return ref.read(planningProvider).saveCircle(c!, row);
        await ref.read(planningProvider).addCircle(row,
            sharesPaid: running ? _count(_paid) : 0,
            potsReceived: !running
                ? 0
                : several
                    ? _count(_pots)
                    : (_received ? 1 : 0),
            rates: ref.read(ratesProvider));
      },
      children: [
        TextInput(_name, 'Name'.tr(), hint: "Work gam'eya".tr()),
        Row(children: [
          Expanded(child: MoneyField(_share, _currency, label: 'Monthly share'.tr(), onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, c == null ? (v) => setState(() => _currency = v) : null)),
        ]),
        CountField(_members, 'Number of shares'.tr(), min: 2, max: 120, onChanged: () => setState(() {})),
        DateField(_start, (d) => setState(() => _start = dayOf(d)), label: 'First payment'.tr()),
        if (valid) ...[
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('When do you take the pot?'.tr(), style: Theme.of(context).textTheme.titleSmall),
            Text('Choose more than one month if you hold more shares.'.tr(), style: Theme.of(context).textTheme.bodySmall),
          ]),
          _TurnGrid(
              start: _start,
              members: members,
              turns: turns,
              onTap: (n) => setState(() {
                    _chosen.removeWhere((t) => t > members);
                    if (!_chosen.remove(n)) _chosen.add(n);
                  })),
        ],
        if (several)
          Text('The share above is for one. You pay it once for each turn.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        if (running) ...[
          TextInput(_paid, several ? 'Months you already paid'.tr() : 'Shares you already paid'.tr(),
              keyboard: TextInputType.number),
          if (!several)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('I already took the pot'.tr()),
                value: _received,
                onChanged: (v) => setState(() => _received = v))
          else
            TextInput(_pots, 'Pots you already took'.tr(), keyboard: TextInputType.number),
          Text('These do not change your account balances.'.tr(), style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
  }
}

/// The months of the gam'eya as a calendar, a heading for each year.
class _TurnGrid extends StatelessWidget {
  const _TurnGrid({required this.start, required this.members, required this.turns, required this.onTap});
  final DateTime start;
  final int members;
  final List<int> turns;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme, text = Theme.of(context).textTheme;
    final years = <int, List<int>>{};
    for (var n = 1; n <= members; n++) {
      (years[addMonths(start, n - 1).year] ??= []).add(n);
    }
    Widget cell(int n, double width) {
      final month = addMonths(start, n - 1), on = turns.contains(n);
      final ink = on ? scheme.onPrimary : scheme.onSurface;
      return SizedBox(
        width: width,
        child: Semantics(
          button: true,
          selected: on,
          label: 'Turn {n}, {month}'.tr({'n': n, 'month': dateFormat('yMMMM').format(month)}),
          excludeSemantics: true,
          onTap: () => onTap(n),
          child: Material(
            color: on ? scheme.primary : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('turn $n'),
              onTap: () => onTap(n),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                child: Column(children: [
                  Text(dateFormat('MMM').format(month),
                      maxLines: 1, overflow: TextOverflow.fade, softWrap: false,
                      style: text.titleSmall!.copyWith(color: ink)),
                  Text('$n', style: text.bodySmall!.copyWith(color: ink)),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      final across = (box.maxWidth ~/ MediaQuery.textScalerOf(context).scale(72)).clamp(2, 6);
      final width = ((box.maxWidth - 8 * (across - 1)) / across).floorToDouble();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        for (final MapEntry(key: year, value: months) in years.entries) ...[
          Text('$year', style: text.labelLarge),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final n in months) cell(n, width)]),
        ],
      ]);
    });
  }
}

class CircleDetailSheet extends ConsumerStatefulWidget {
  const CircleDetailSheet(this.id, {super.key});
  final int id;
  @override
  ConsumerState<CircleDetailSheet> createState() => _CircleDetailSheetState();
}

class _CircleDetailSheetState extends ConsumerState<CircleDetailSheet> {
  CircleStatus? _status() => ref.read(circlesProvider).where((c) => c.circle.id == widget.id).firstOrNull;

  late TxType _type = _next();
  TxType _next() {
    final c = _status()!;
    final potIsNext = !c.isReceived && (c.isPaid || c.payoutDate.isBefore(c.nextDue!));
    return potIsNext ? TxType.circleIn : TxType.circleOut;
  }
  late final _amount = TextEditingController(text: _suggested());
  late int? _account = (ref.read(accountsProvider).value ?? const []).where((a) => !a.archived).firstOrNull?.id;
  DateTime _date = DateTime.now();

  String _suggested() {
    final c = _status()!;
    final amount = _type == TxType.circleIn ? c.potLeft : c.nextAmount;
    return moneyToInput(amount, c.circle.currency);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(circlesProvider).where((c) => c.circle.id == widget.id).firstOrNull;
    if (c == null) return const SizedBox.shrink();
    // A payment deleted below changes what comes next.
    ref.listen(circlesProvider, (old, _) {
      if (_status() == null || old == null) return;
      setState(() {
        _type = _next();
        _amount.text = _suggested();
      });
    });
    final circle = c.circle;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final today = ref.watch(todayProvider);
    return FormSheet(
      outcome: c.isDone
          ? null
          : Outcome(changes: [
              if (parseMoney(_amount.text, circle.currency) case final amount? when amount > 0)
                balanceChange(ref, accounts.where((a) => a.id == _account).firstOrNull,
                    _type == TxType.circleIn ? amount : -amount, circle.currency),
            ]),
      title: circle.name,
      saveLabel: c.isDone ? 'Close'.tr() : 'Save'.tr(),
      onDelete: () async {
        if (!await confirm(context, 'Delete "{name}"?'.tr({'name': circle.name}),
            trCount(c.moves.length, 'Its {n} transactions are deleted too, and account balances change back.',
              'Its {n} transactions are deleted too, and account balances change back.'))) {
          return false;
        }
        final db = ref.read(dbProvider);
        await (db.delete(db.circles)..where((x) => x.id.equals(circle.id))).go();
        return true;
      },
      onSave: () async {
        if (c.isDone) return;
        final amount = readMoney(_amount, circle.currency);
        final left = c.total - (_type == TxType.circleIn ? c.received : c.paid);
        if (amount > left) throw RuleException('Only {amount} is left.'.tr({'amount': formatMoney(left, circle.currency)}));
        await ref.read(planningProvider).moveCircle(circle, _type, amount,
            account: accounts.where((a) => a.id == _account).firstOrNull, date: _date, rates: ref.read(ratesProvider));
      },
      children: [
        Text(circleDetail(c, today)),
        Text('Pot: {amount}'.tr({'amount': formatMoney(c.pot, circle.currency)})),
        if (c.turns.length > 1)
          Text('You hold {n} shares, turns {turns}: {amount} a month'.tr({
            'n': c.turns.length,
            'turns': c.turns.join(', '),
            'amount': formatMoney(c.monthly, circle.currency),
          })),
        if (!c.isPaid && c.nextAmount < c.monthly)
          Text('{amount} already paid toward the next month'
              .tr({'amount': formatMoney(c.monthly - c.nextAmount, circle.currency)})),
        if (!c.isReceived && c.potLeft < c.pot)
          Text('{got} of the pot received, {left} still to come'.tr({
            'got': formatMoney(c.pot - c.potLeft, circle.currency),
            'left': formatMoney(c.potLeft, circle.currency),
          })),
        if (!c.isDone) ...[
          PillTabs<TxType>(
            items: {
              if (!c.isPaid) TxType.circleOut: 'Pay a share'.tr(),
              if (!c.isReceived) TxType.circleIn: 'Take the pot'.tr(),
            },
            value: _type,
            onChanged: (t) => setState(() {
              _type = t;
              _amount.text = _suggested();
            }),
          ),
          MoneyField(_amount, circle.currency, onChanged: (_) => setState(() {})),
          AccountField(
              label: _type == TxType.circleIn ? 'Received into'.tr() : 'Paid from'.tr(),
              accounts: accounts,
              selected: _account,
              none: 'Do not change any balance'.tr(),
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          OutlinedButton.icon(
              onPressed: () => showSheet(context, LinkTxnSheet(circle: circle)),
              icon: const Icon(Icons.link),
              label: Text('Use a transaction you already added'.tr())),
        ],
        OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              showSheet(context, CircleSheet(edit: circle));
            },
            child: Text('Edit'.tr())),
        if (c.moves.isNotEmpty) Text('History'.tr(), style: Theme.of(context).textTheme.titleSmall),
        for (final t in c.moves)
          Row(children: [
            Expanded(child: Text('${shortDate(t.date)} · ${(t.type == TxType.circleIn ? 'Pot' : 'Share').tr()}')),
            RowMoney(formatMoney(t.amount, t.currency)),
            UnlinkButton(t),
            IconButton(
                tooltip: 'Delete payment'.tr(),
                icon: const Icon(Icons.close, size: 20),
                onPressed: () async {
                  if (await confirm(context, 'Delete this payment?'.tr(), 'The balance will be recalculated.'.tr())) {
                    await ref.read(ledgerProvider).deleteTxn(t);
                  }
                }),
          ]),
      ],
    );
  }
}
