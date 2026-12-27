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
import 'plan_sheets.dart';

String circleDetail(CircleStatus c, DateTime today) => c.isDone
    ? 'Finished'.tr()
    : [
        '{n} of {m} paid'.tr({'n': c.sharesPaid, 'm': c.circle.members}),
        if (c.nextDue case final next?) nextDay(next, today),
        c.isReceived ? 'pot received'.tr() : 'pot in turn {n}, {date}'.tr({'n': c.nextTurn, 'date': shortDate(c.payoutDate)}),
      ].join(' · ');

class CircleSheet extends ConsumerStatefulWidget {
  const CircleSheet({super.key});
  @override
  ConsumerState<CircleSheet> createState() => _CircleSheetState();
}

class _CircleSheetState extends ConsumerState<CircleSheet> {
  final _name = TextEditingController(), _share = TextEditingController();
  final _members = TextEditingController(text: '10'), _turn = TextEditingController();
  final _extra = TextEditingController(), _pots = TextEditingController(text: '0');
  final _paid = TextEditingController(text: '0');
  late String _currency = ref.read(settingsProvider).baseCurrency;
  DateTime _start = dayOf(DateTime.now());
  bool _received = false;

  @override
  void dispose() {
    for (final c in [_name, _share, _members, _turn, _extra, _pots, _paid]) {
      c.dispose();
    }
    super.dispose();
  }

  static int _count(TextEditingController c) => int.tryParse(asciiDigits(c.text.trim())) ?? 0;

  @override
  Widget build(BuildContext context) {
    final running = _start.isBefore(dayOf(DateTime.now()));
    final extra = asciiDigits(_extra.text).split(RegExp('[,،\\s]+')).where((t) => t.isNotEmpty).join(',');
    return FormSheet(
      title: "New gam'eya".tr(),
      onSave: () async {
        final members = _count(_members);
        if (members < 2 || members > 120) throw RuleException('Enter how many shares there are, from 2 to 120.'.tr());
        await ref.read(planningProvider).addCircle(
            CirclesCompanion.insert(
              workspaceId: ref.workspaceId,
              name: readText(_name, 'name'),
              share: readMoney(_share, _currency),
              currency: _currency,
              members: members,
              myTurn: _count(_turn),
              extraTurns: Value(extra),
              startDate: _start,
            ),
            sharesPaid: running ? _count(_paid) : 0,
            potsReceived: !running
                ? 0
                : extra.isEmpty
                    ? (_received ? 1 : 0)
                    : _count(_pots),
            rates: ref.read(ratesProvider));
      },
      children: [
        TextInput(_name, 'Name'.tr(), hint: "Work gam'eya".tr()),
        Row(children: [
          Expanded(child: MoneyField(_share, _currency, label: 'Monthly share'.tr())),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
        ]),
        TextInput(_members, 'Number of shares'.tr(), keyboard: TextInputType.number),
        TextInput(_turn, 'Your turn, from 1'.tr(), keyboard: TextInputType.number),
        TextInput(_extra, 'Your other turns, if you hold more shares'.tr(),
            hint: '7, 9', keyboard: TextInputType.text, onChanged: (_) => setState(() {})),
        if (extra.isNotEmpty)
          Text('The share above is for one. You pay it once for each turn.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        DateField(_start, (d) => setState(() => _start = dayOf(d)), label: 'First payment'.tr()),
        if (running) ...[
          TextInput(_paid, extra.isEmpty ? 'Shares you already paid'.tr() : 'Months you already paid'.tr(),
              keyboard: TextInputType.number),
          if (extra.isEmpty)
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
          MoneyField(_amount, circle.currency),
          Picker<int?>(
              label: _type == TxType.circleIn ? 'Received into'.tr() : 'Paid from'.tr(),
              value: _account,
              items: {null: 'Do not change any balance'.tr(), ...accountItems(accounts)},
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          OutlinedButton.icon(
              onPressed: () => showSheet(context, LinkTxnSheet(circle: circle)),
              icon: const Icon(Icons.link),
              label: Text('Use a transaction you already added'.tr())),
        ],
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
