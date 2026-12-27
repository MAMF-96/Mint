import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';

String circleDetail(CircleStatus c, DateTime today) => c.isDone
    ? 'Finished'
    : [
        '${c.sharesPaid} of ${c.circle.members} paid',
        if (c.nextDue case final next?) nextDay(next, today),
        c.isReceived ? 'pot received' : 'pot in turn ${c.circle.myTurn}, ${shortDate(c.payoutDate)}',
      ].join(' · ');

class CircleSheet extends ConsumerStatefulWidget {
  const CircleSheet({super.key});
  @override
  ConsumerState<CircleSheet> createState() => _CircleSheetState();
}

class _CircleSheetState extends ConsumerState<CircleSheet> {
  final _name = TextEditingController(), _share = TextEditingController();
  final _members = TextEditingController(text: '10'), _turn = TextEditingController();
  final _paid = TextEditingController(text: '0');
  late String _currency = ref.read(settingsProvider).baseCurrency;
  DateTime _start = dayOf(DateTime.now());
  bool _received = false;

  @override
  void dispose() {
    for (final c in [_name, _share, _members, _turn, _paid]) {
      c.dispose();
    }
    super.dispose();
  }

  static int _count(TextEditingController c) => int.tryParse(asciiDigits(c.text.trim())) ?? 0;

  @override
  Widget build(BuildContext context) {
    final running = _start.isBefore(dayOf(DateTime.now()));
    return FormSheet(
      title: "New gam'eya",
      onSave: () async {
        final members = _count(_members);
        if (members < 2 || members > 120) throw RuleException('Enter how many shares there are, from 2 to 120.');
        await ref.read(planningProvider).addCircle(
            CirclesCompanion.insert(
              workspaceId: ref.workspaceId,
              name: readText(_name, 'name'),
              share: readMoney(_share, _currency),
              currency: _currency,
              members: members,
              myTurn: _count(_turn),
              startDate: _start,
            ),
            sharesPaid: running ? _count(_paid) : 0,
            received: running && _received,
            rates: ref.read(ratesProvider));
      },
      children: [
        TextInput(_name, 'Name', hint: "Work gam'eya"),
        Row(children: [
          Expanded(child: MoneyField(_share, _currency, label: 'Monthly share')),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
        ]),
        TextInput(_members, 'Number of shares', keyboard: TextInputType.number),
        TextInput(_turn, 'Your turn, from 1', keyboard: TextInputType.number),
        DateField(_start, (d) => setState(() => _start = dayOf(d)), label: 'First payment'),
        if (running) ...[
          TextInput(_paid, 'Shares you already paid', keyboard: TextInputType.number),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('I already took the pot'),
              value: _received,
              onChanged: (v) => setState(() => _received = v)),
          Text('These do not change your account balances.', style: Theme.of(context).textTheme.bodySmall),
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
    final amount = _type == TxType.circleIn ? c.pot - c.received : c.nextAmount;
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
      saveLabel: c.isDone ? 'Close' : 'Save',
      onDelete: () async {
        if (!await confirm(context, 'Delete "${circle.name}"?',
            'Its ${c.moves.length} transactions are deleted too, and account balances change back.')) {
          return false;
        }
        final db = ref.read(dbProvider);
        await (db.delete(db.circles)..where((x) => x.id.equals(circle.id))).go();
        return true;
      },
      onSave: () async {
        if (c.isDone) return;
        final amount = readMoney(_amount, circle.currency);
        final left = c.pot - (_type == TxType.circleIn ? c.received : c.paid);
        if (amount > left) throw RuleException('Only ${formatMoney(left, circle.currency)} is left.');
        await ref.read(planningProvider).moveCircle(circle, _type, amount,
            account: accounts.where((a) => a.id == _account).firstOrNull, date: _date, rates: ref.read(ratesProvider));
      },
      children: [
        Text(circleDetail(c, today)),
        Text('Pot: ${formatMoney(c.pot, circle.currency)}'),
        if (!c.isDone) ...[
          PillTabs<TxType>(
            items: {
              if (!c.isPaid) TxType.circleOut: 'Pay a share',
              if (!c.isReceived) TxType.circleIn: 'Take the pot',
            },
            value: _type,
            onChanged: (t) => setState(() {
              _type = t;
              _amount.text = _suggested();
            }),
          ),
          MoneyField(_amount, circle.currency),
          Picker<int?>(
              label: _type == TxType.circleIn ? 'Received into' : 'Paid from',
              value: _account,
              items: {null: 'Do not change any balance', ...accountItems(accounts)},
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
        ],
        if (c.moves.isNotEmpty) Text('History', style: Theme.of(context).textTheme.titleSmall),
        for (final t in c.moves)
          Row(children: [
            Expanded(child: Text('${shortDate(t.date)} · ${t.type == TxType.circleIn ? 'Pot' : 'Share'}')),
            Text(formatMoney(t.amount, t.currency)),
            IconButton(
                tooltip: 'Delete payment',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () async {
                  if (await confirm(context, 'Delete this payment?', 'The balance will be recalculated.')) {
                    await ref.read(ledgerProvider).deleteTxn(t);
                  }
                }),
          ]),
      ],
    );
  }
}
