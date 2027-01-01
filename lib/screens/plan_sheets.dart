import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/plans.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/logo_field.dart';
import '../widgets/outcome.dart';
import '../widgets/theme.dart';
import 'plan_screen.dart';

List<Account> _accounts(WidgetRef ref) => ref.watch(accountsProvider).value ?? const [];

class RuleSheet extends ConsumerStatefulWidget {
  const RuleSheet(this.rule, {super.key});
  final RecurringRule rule;
  @override
  ConsumerState<RuleSheet> createState() => _RuleSheetState();
}

class _RuleSheetState extends ConsumerState<RuleSheet> {
  late final r = widget.rule;
  late final _title = TextEditingController(text: r.title);
  late final _amount = TextEditingController(text: moneyToInput(r.amount, r.currency));
  late final _once = TextEditingController(text: moneyToInput(r.amount, r.currency));
  late int _account = r.accountId;
  late bool _auto = r.autoPost, _active = r.active, _subscription = r.isSubscription;
  bool _busy = false;

  /// Paying is what it is opened for. One that is paused can only be changed.
  late bool _editing = !r.active;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _once.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final planning = ref.read(planningProvider);
    final next = occurrenceDate(r.startDate, r.frequency, r.occurrence);
    Future<void> act(Future<void> Function() f) async {
      setState(() => _busy = true);
      await guarded(context, () async {
        await f();
        if (context.mounted) Navigator.pop(context);
      });
      if (mounted) setState(() => _busy = false);
    }

    if (!_editing) {
      return FormSheet(
        title: r.title,
        saveLabel: r.type == TxType.income ? 'Received' : 'Paid now',
        onSave: () => planning.payOccurrence(r, r.occurrence, ref.read(ratesProvider),
            date: DateTime.now(), amount: readMoney(_once, r.currency)),
        children: [
          Text('Next: {date}'.tr({'date': shortDate(next)})),
          MoneyField(_once, r.currency, label: 'Amount this time', large: true),
          Row(spacing: 8, children: [
            Expanded(
                child: OutlinedButton(
                    onPressed: _busy ? null : () => act(() => planning.setOccurrence(r, r.occurrence + 1)),
                    child: Text('Skip once'.tr()))),
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: () => setState(() => _editing = true),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text('Edit'.tr()))),
          ]),
        ],
      );
    }
    return FormSheet(
      title: r.title,
      onSave: () async {
        await planning.saveRule(RecurringRulesCompanion(
          id: Value(r.id),
          title: Value(readText(_title, 'title')),
          amount: Value(readMoney(_amount, r.currency)),
          accountId: Value(_account),
          autoPost: Value(_auto),
          active: Value(_active),
          isSubscription: Value(_subscription),
        ));
        await planning.postDue(DateTime.now(), ref.read(ratesProvider));
      },
      onDelete: () async {
        if (!await confirm(context, 'Stop tracking this?'.tr(), 'Transactions it already added stay.'.tr(), action: 'Stop'.tr())) return false;
        final db = ref.read(dbProvider);
        await (db.delete(db.recurringRules)..where((x) => x.id.equals(r.id))).go();
        return true;
      },
      children: [
        TextInput(_title, 'Title'.tr()),
        MoneyField(_amount, r.currency),
        AccountField(
            label: 'Account'.tr(),
            accounts: _accounts(ref),
            selected: _account,
            onChanged: (v) => setState(() => _account = v!)),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Add automatically'.tr()),
            subtitle: Text('Off: it waits in Coming up until you confirm'.tr()),
            value: _auto,
            onChanged: (v) => setState(() => _auto = v)),
        if (r.type == TxType.expense)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Subscription'.tr()),
              value: _subscription,
              onChanged: (v) => setState(() => _subscription = v)),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Active'.tr()),
            value: _active,
            onChanged: (v) => setState(() => _active = v)),
      ],
    );
  }
}

/// A payment the user types in a plan of different amounts.
class _Payment {
  _Payment(this.due, String amount) : amount = TextEditingController(text: amount);
  DateTime? due;
  final TextEditingController amount;
}

class DebtSheet extends ConsumerStatefulWidget {
  const DebtSheet({super.key, this.edit, this.installment = false, this.title = '', this.card});

  /// Filled in for a new one.
  final String title;
  final int? card;

  /// Whether a new one starts as paid in parts.
  final bool installment;
  final Debt? edit;
  @override
  ConsumerState<DebtSheet> createState() => _DebtSheetState();
}

class _DebtSheetState extends ConsumerState<DebtSheet> {
  late final d = widget.edit;
  late final _title = TextEditingController(text: d?.title ?? widget.title);
  late final _amount = TextEditingController(text: d == null ? '' : moneyToInput(d!.principal, d!.currency));
  late final _count = TextEditingController(text: '${d?.installments ?? 12}');
  late final _note = TextEditingController(text: d?.note);
  late final _price =
      TextEditingController(text: d == null || d!.fees == 0 ? '' : moneyToInput(d!.principal - d!.fees, d!.currency));
  late final _monthly = TextEditingController(
      text: d == null ? '' : moneyToInput((d!.principal / d!.installments).ceil(), d!.currency));
  late DebtDirection _direction = d?.direction ?? DebtDirection.owedByMe;
  late bool _installment = d == null ? widget.installment : (d!.isInstallment || d!.installments > 1 || d!.schedule.isNotEmpty);
  late PlanKind _kind = d == null ? PlanKind.same : planKind(d!);
  late Frequency _every = d?.frequency ?? Frequency.monthly;
  late final _old = readSchedule(d?.schedule ?? '');
  late final _first = TextEditingController(text: _old.isEmpty ? '' : _input(_old.first.amount));
  late final _last = TextEditingController(text: _old.isEmpty ? '' : _input(_old.last.amount));
  late var _payments = [
    if (d != null && planKind(d!) == PlanKind.different) for (final p in _old) _Payment(p.due, _input(p.amount)),
  ];
  late String _currency = d?.currency ?? ref.read(settingsProvider).baseCurrency;
  int? _account;
  DateTime _date = DateTime.now();
  late DateTime? _due = d?.firstDue;
  late int? _card = d?.cardId ?? widget.card;

  /// Whether to delete the purchase itself, which the installments stand for.
  bool _replace = true;

  /// Whether the card's balance already has the purchase in it. Null until the user says.
  bool? _inBalance;

  static const _things = [('📱', 'Phone'), ('🚗', 'Car'), ('💻', 'Laptop'), ('🛋️', 'Furniture'), ('❄️', 'Air conditioner'), ('🧊', 'Fridge')];
  static const _lenders = ['valU', 'Souhoola', 'MNT-Halan', 'Aman Store', 'Forsa App', 'Sympl', 'CIB', 'NBE', 'Banque Misr'];
  String? _thing, _lender;

  /// Shortcuts that write the name. One typed by hand is kept.
  Widget _picks(String label, Map<String, Widget> items, String? chosen, void Function(String?) set) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(spacing: 8, children: [
            for (final MapEntry(key: name, value: mark) in items.entries)
              ChoiceChip(
                  showCheckmark: false,
                  avatar: ExcludeSemantics(child: mark),
                  label: Text(name),
                  selected: name == chosen,
                  onSelected: (on) => setState(() {
                        String written() => [?_thing, ?_lender].join(' · ');
                        final byHand = _title.text.trim().isNotEmpty && _title.text != written();
                        set(on ? name : null);
                        if (!byHand) _title.text = written();
                      })),
          ]),
        ),
      ]);

  String _input(int amount) => moneyToInput(amount, _currency);
  int _read(TextEditingController c) => max(0, parseMoney(c.text, _currency) ?? 0);

  /// What the form says so far. A payment not typed yet is zero.
  List<PlannedPayment> _planned() {
    final due = _due == null ? null : dayOf(_due!);
    if (_kind == PlanKind.different) return [for (final p in _payments) (due: p.due, amount: _read(p.amount))];
    if (_months < 1 || _months > 600) return const [];
    if (_kind == PlanKind.smaller) {
      return _read(_first) == 0 || _read(_last) == 0
          ? const []
          : steppedPayments(_read(_first), _read(_last), _months, due ?? dayOf(DateTime.now()), _every);
    }
    return _read(_amount) == 0 ? const [] : equalPayments(_read(_amount), _months, due, _every);
  }

  /// Goes on from what was typed for the kind before.
  void _setKind(PlanKind kind) => setState(() {
        final plan = _planned(), total = planTotal(plan);
        if (_kind == PlanKind.different && total > 0) {
          _count.text = '${plan.length}';
          _due = plan.first.due ?? _due;
        }
        if (kind == PlanKind.same && total > 0) {
          _byMonth = false;
          _amount.text = _input(total);
          _monthly.text = _input((total / plan.length).ceil());
        }
        if (kind == PlanKind.different && _payments.every((p) => p.amount.text.isEmpty)) {
          _payments = [for (final p in plan) _Payment(_due == null ? null : p.due, _input(p.amount))];
          if (_payments.isEmpty) _payments = [_Payment(_due ?? dayOf(DateTime.now()), '')];
        }
        _kind = kind;
      });

  /// What the plan leaves to charge to the card from today on.
  int _leftOn(List<PlannedPayment> plan) {
    final today = dayOf(DateTime.now());
    final before = planTotal(plan.where((p) => p.due != null && p.due!.isBefore(today)));
    final paid = ref.watch(debtsProvider).where((x) => x.debt.id == d?.id).firstOrNull?.paid ?? 0;
    return planTotal(plan) - max(before, paid);
  }

  Widget _paymentRow(int i) {
    final p = _payments[i];
    final date = TextButton(
        onPressed: () async {
          final now = DateTime.now();
          final day = await showDatePicker(
              context: context, initialDate: p.due ?? now, firstDate: DateTime(2000), lastDate: DateTime(now.year + 30));
          if (day != null) setState(() => p.due = dayOf(day));
        },
        child: Text(p.due == null ? 'Choose a date'.tr() : shortDate(p.due!)));
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return Column(key: ObjectKey(p), crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (large) date,
      Row(children: [
        if (!large) SizedBox(width: 112, child: date),
        Expanded(
            child: MoneyField(p.amount, _currency,
                label: 'Payment {n}'.tr({'n': i + 1}), onChanged: (_) => setState(() {}))),
        IconButton(
            tooltip: 'Remove payment {n}'.tr({'n': i + 1}),
            onPressed: _payments.length == 1 ? null : () => setState(() => _payments.removeAt(i)),
            icon: const Icon(Icons.close, size: 20)),
      ]),
    ]);
  }

  void _addPayment() => setState(() {
        final dates = [for (final p in _payments) ?p.due];
        _payments.add(_Payment(dates.isEmpty ? null : nextPaymentDate(dates, _every), _payments.last.amount.text));
      });

  /// Purchases already on the card that look like this one.
  List<Txn> _recorded(int? total, int? price) {
    // Deleting one of these would turn its refund into income.
    final refunded = {for (final r in ref.watch(refundsProvider).value ?? const <Refund>[]) r.expenseId};
    return _card == null || d?.cardId != null
      ? const []
      : [
          for (final t in ref.watch(historyProvider).value ?? const <Txn>[])
            if (t.type.isExpense && t.accountId == _card && !refunded.contains(t.id) && t.debtId == null && t.recurringId == null &&
                t.currency == _currency && (t.amount == total || t.amount == price))
              t,
        ].take(1).toList();
  }

  /// Whether the monthly amount was typed last, so the total follows it.
  bool _byMonth = false;

  int get _months => int.tryParse(asciiDigits(_count.text.trim())) ?? 0;

  void _workOut({bool? byMonth}) => setState(() {
        _byMonth = byMonth ?? _byMonth;
        final typed = parseMoney((_byMonth ? _monthly : _amount).text, _currency);
        if (typed == null || typed <= 0 || _months < 1 || _months > 600) return;
        _byMonth
            ? _amount.text = moneyToInput(typed * _months, _currency)
            : _monthly.text = moneyToInput((typed / _months).ceil(), _currency);
      });

  @override
  void dispose() {
    for (final c in [_title, _amount, _count, _note, _price, _monthly, _first, _last, for (final p in _payments) p.amount]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts(ref);
    final toMe = _direction == DebtDirection.owedToMe;
    final sameEach = !_installment || _kind == PlanKind.same;
    final plan = _installment ? _planned() : const <PlannedPayment>[];
    final total = sameEach ? parseMoney(_amount.text, _currency) : planTotal(plan);
    final price = parseMoney(_price.text, _currency);
    final cards = [
      for (final a in accounts)
        if (a.type == AccountType.card && (!a.archived || a.id == _card)) a,
    ];
    final recorded = _installment && !toMe ? _recorded(total, price) : const <Txn>[];
    final card = _installment && !toMe && d?.cardId == null ? accounts.where((a) => a.id == _card).firstOrNull : null;
    final replacing = _replace && recorded.isNotEmpty;
    final onCard = card == null ? null : ref.watch(ratesProvider).convert(_leftOn(plan), _currency, card.currency);
    final inBalance = card != null && !replacing &&
        (_inBalance ?? (onCard != null && onCard > 0 && -(ref.watch(balancesProvider).value?[card.id] ?? 0) >= onCard));
    final cost = total == null || price == null || price <= 0 ? null : extraCostText(total - price, price, _currency);
    final last = [for (final p in plan) ?p.due].fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    return FormSheet(
      outcome: Outcome(changes: [
        if (d == null && total != null && total > 0 && (toMe || !_installment))
          balanceChange(ref, accounts.where((a) => a.id == _account).firstOrNull, toMe ? -total : total, _currency),
      ], lines: [
        if (_installment && total != null && total > 0 && plan.isNotEmpty) ...[
          last == null
              ? trCount(plan.length, '{n} payment.', '{n} payments.')
              : trCount(plan.length, '{n} payment, on {date}.', '{n} payments, the last on {date}.', {'date': shortDate(last)}),
          (toMe ? 'You get back {amount} in all.' : 'You pay back {amount} in all.').tr({'amount': formatMoney(total, _currency)}),
          if (!toMe) ?cost,
        ],
      ]),
      title: d == null ? 'New debt or installment plan'.tr() : 'Edit {name}'.tr({'name': d!.title}),
      onSave: () async {
        final count = !_installment ? 1 : _kind == PlanKind.different ? plan.length : _months;
        if (count < 1 || count > 600) throw RuleException('Enter how many installments there are.'.tr());
        if (_installment && _kind != PlanKind.different && _due == null) throw RuleException('Choose the first due date.'.tr());
        if (!sameEach && _kind == PlanKind.smaller && readMoney(_first, _currency) <= readMoney(_last, _currency)) {
          throw RuleException('The last payment must be less than the first.'.tr());
        }
        if (!sameEach && _kind == PlanKind.different) {
          for (final p in _payments) {
            readMoney(p.amount, _currency);
          }
          if (plan.any((p) => p.due == null)) throw RuleException('Choose a date for each payment.'.tr());
          plan.sort((a, b) => a.due!.compareTo(b.due!));
        }
        final principal = sameEach ? readMoney(_amount, _currency) : total!;
        final due = sameEach ? _due : plan.first.due;
        final schedule = sameEach ? '' : writeSchedule(plan);
        final cash = _installment && !toMe ? readMoney(_price, _currency, allowZero: true, name: 'price') : 0;
        final fees = cash == 0 ? 0 : principal - cash;
        final cardId = _installment && !toMe ? _card : null;
        final replaces = {if (cardId != null && _replace) for (final t in recorded) t.id};
        final planning = ref.read(planningProvider), rates = ref.read(ratesProvider);
        if (d != null) {
          await planning.saveDebt(d!, title: readText(_title, 'name'), principal: principal, installments: count,
              firstDue: due, fees: fees, note: _note.text.trim(), frequency: _every, schedule: schedule, cardId: cardId,
              replaces: replaces, inBalance: inBalance, rates: rates);
          if (cardId != null) await planning.postDue(DateTime.now(), rates);
          return;
        }
        await planning.addDebt(
              DebtsCompanion.insert(
                workspaceId: ref.workspaceId,
                title: readText(_title, 'name'),
                direction: _direction,
                principal: principal,
                fees: Value(fees),
                currency: _currency,
                isInstallment: Value(_installment && !toMe),
                installments: Value(count),
                firstDue: Value(due),
                frequency: Value(_every),
                schedule: Value(schedule),
                note: Value(_note.text.trim()),
                cardId: Value(cardId),
              ),
              replaces: replaces,
              inBalance: inBalance,
              account: toMe || !_installment ? accounts.where((a) => a.id == _account).firstOrNull : null,
              date: _date,
              rates: rates,
            );
        if (cardId != null) await planning.postDue(DateTime.now(), rates);
      },
      children: [
        if (d == null)
          PillTabs<DebtDirection>(
            items: {for (final d in DebtDirection.values) d: d.label},
            value: _direction,
            onChanged: (d) => setState(() => _direction = d),
          )
        else
          Text('Payments you recorded stay as they are.'.tr(), style: Theme.of(context).textTheme.bodySmall),
        LogoField(_title, toMe ? 'Who owes you'.tr() : 'Who or what for'.tr(), const ('📅', Color(0xFF6366F1)), offer: _installment, hint: toMe ? null : 'Laptop, Ahmed, bank loan'.tr()),
        if (d == null && _installment && !toMe) ...[
          _picks('What did you buy?'.tr(), {for (final (emoji, name) in _things) name.tr(): Text(emoji, textScaler: TextScaler.noScaling)}, _thing,
              (v) => _thing = v),
          _picks('Who do you pay?'.tr(), {for (final n in _lenders) n: Mark(accountEmoji[AccountType.bank]!, name: n, size: 24)}, _lender,
              (v) => _lender = v),
        ],
        if (d == null)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Paid in installments'.tr()),
              subtitle: toMe ? null : Text('Each payment counts as spending'.tr()),
              value: _installment,
              onChanged: (v) => setState(() => _installment = v)),
        if (_installment) ...[
          PillTabs<PlanKind>(items: {for (final k in PlanKind.values) k: k.label}, value: _kind, onChanged: _setKind),
          Picker<Frequency>(
              label: 'How often you pay'.tr(),
              value: _every,
              items: {for (final f in Frequency.values) f: f.label},
              onChanged: (f) => setState(() => _every = f)),
          if (_kind != PlanKind.different)
            CountField(_count, 'Number of installments'.tr(), max: 600, onChanged: _workOut),
          if (_kind == PlanKind.same)
            MoneyField(_monthly, _currency,
                label: 'Every {unit}'.tr({'unit': _every.unit}), onChanged: (_) => _workOut(byMonth: true)),
          if (_kind == PlanKind.smaller) ...[
            MoneyField(_first, _currency, label: 'First payment'.tr(), onChanged: (_) => setState(() {})),
            MoneyField(_last, _currency, label: 'Last payment'.tr(), onChanged: (_) => setState(() {})),
          ],
          if (_kind == PlanKind.different) ...[
            for (var i = 0; i < _payments.length; i++) _paymentRow(i),
            OutlinedButton.icon(onPressed: _addPayment, icon: const Icon(Icons.add), label: Text('Add payment'.tr())),
          ],
        ],
        Row(children: [
          Expanded(
              child: sameEach
                  ? MoneyField(_amount, _currency,
                      label: _installment ? 'Total amount'.tr() : 'Amount'.tr(), onChanged: (_) => _workOut(byMonth: false))
                  : Semantics(
                      liveRegion: true,
                      child: Text('Total: {amount}'.tr({'amount': formatMoney(total ?? 0, _currency)}),
                          style: Theme.of(context).textTheme.titleMedium))),
          const SizedBox(width: 8),
          SizedBox(
              width: currencyWidth(context),
              child: CurrencyPicker(_currency, d == null ? (c) => setState(() => _currency = c) : null)),
        ]),
        if (sameEach || _kind == PlanKind.smaller)
          DateField(_due, (d) => setState(() => _due = dayOf(d)),
            label: _installment ? 'First due date'.tr() : 'Due date (optional)'.tr(), onClear: () => setState(() => _due = null)),
        if (_installment && !toMe) ...[
          AccountField(
              label: 'Installments are charged to'.tr(),
              accounts: cards,
              newType: AccountType.card,
              selected: _card,
              none: 'No card, I pay them myself'.tr(),
              onChanged: (v) => setState(() => _card = v)),
          if (_card != null)
            Text('Each installment goes on the card on its date, by itself. Those before today count as already paid.'.tr(),
                style: Theme.of(context).textTheme.bodySmall),
          for (final t in recorded)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Delete the purchase you recorded'.tr()),
                subtitle: Text('{name}, {amount}, {date}. The installments replace it. If both stay, it counts twice.'.tr({
                  'name': t.title.isEmpty ? t.type.label : t.title, 'amount': formatMoney(t.amount, t.currency),
                  'date': shortDate(t.date), //
                })),
                value: _replace,
                onChanged: (v) => setState(() => _replace = v)),
          if (card != null && !replacing)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text("What is left is already in the card's balance".tr()),
                subtitle: Text('Mint takes it out of the balance, and brings each installment back on its date, so it does not count twice.'.tr()),
                value: inBalance,
                onChanged: (v) => setState(() => _inBalance = v)),
        ],
        // An installment purchase brings goods, not cash, so it has no opening movement.
        if (d == null && (toMe || !_installment)) ...[
          AccountField(
              label: toMe ? 'Paid out from'.tr() : 'Received into'.tr(),
              accounts: accounts,
              selected: _account,
              none: 'Do not change any balance'.tr(),
              onChanged: (v) => setState(() => _account = v)),
          if (_account != null) DateField(_date, (d) => setState(() => _date = d)),
        ],
        MoreOptions(open: d != null && (d!.note.isNotEmpty || d!.fees > 0), children: [
          if (_installment && !toMe) ...[
            MoneyField(_price, _currency, label: 'Cash price (optional)'.tr(), onChanged: (_) => setState(() {})),
          ],
          TextInput(_note, 'Note'.tr(), lines: 3),
        ]),
      ],
    );
  }
}

/// "Costs EGP 2,400 more than cash (12%)", or null when it does not.
String? extraCostText(int extra, int price, String currency) => extra <= 0
    ? null
    : price <= 0
        ? 'Costs {amount} more than cash'.tr({'amount': formatMoney(extra, currency)})
        : 'Costs {amount} more than cash ({percent}%)'
            .tr({'amount': formatMoney(extra, currency), 'percent': (extra * 100 / price).round()});

class DebtDetailSheet extends ConsumerStatefulWidget {
  const DebtDetailSheet(this.id, {super.key});
  final int id;
  @override
  ConsumerState<DebtDetailSheet> createState() => _DebtDetailSheetState();
}

class _DebtDetailSheetState extends ConsumerState<DebtDetailSheet> {
  late final _amount = TextEditingController(text: () {
    final d = ref.read(debtsProvider).firstWhere((d) => d.debt.id == widget.id);
    return d.isSettled ? '' : moneyToInput(d.nextAmount, d.debt.currency);
  }());
  late int? _account = ref.read(debtsProvider).firstWhere((d) => d.debt.id == widget.id).debt.cardId ?? _firstAccount();
  DateTime _date = DateTime.now();
  bool _payOff = false, _showAll = false;

  void _suggest() {
    final d = ref.read(debtsProvider).where((d) => d.debt.id == widget.id).firstOrNull;
    if (d == null) return;
    setState(() => _amount.text =
        d.isSettled ? '' : moneyToInput(_payOff ? d.remaining : d.nextAmount, d.debt.currency));
  }

  /// Every payment of the plan, or those around the next one.
  List<Widget> _table(DebtStatus d) {
    final today = ref.watch(todayProvider), text = Theme.of(context).textTheme;
    final short = d.plan.length > 6 && !_showAll;
    final from = short ? (d.paidInstallments - 1).clamp(0, d.plan.length - 4) : 0;
    return [
      Text('All the payments'.tr(), style: text.titleSmall),
      for (final (i, p) in d.plan.indexed.skip(from).take(short ? 4 : d.plan.length))
        MergeSemantics(
          child: Row(spacing: 12, children: [
            Icon(i < d.paidInstallments ? Icons.check_circle : Icons.circle_outlined,
                size: 20, color: i < d.paidInstallments ? context.gain : null),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${i + 1}. ${shortDate(p.due!)}'),
                Text(
                    [
                      if (i < d.paidInstallments)
                        'Paid already'.tr()
                      else if (p.due!.isBefore(today))
                        'Late'.tr()
                      else
                        (i == d.paidInstallments ? 'Next one' : 'Not due yet').tr(),
                      if (i == d.paidInstallments && d.nextAmount < p.amount)
                        '{amount} left'.tr({'amount': formatMoney(d.nextAmount, d.debt.currency)}),
                    ].join(' · '),
                    style: text.bodySmall),
              ]),
            ),
            RowMoney(formatMoney(p.amount, d.debt.currency)),
          ]),
        ),
      if (d.plan.length > 6)
        TextButton(
            onPressed: () => setState(() => _showAll = !_showAll),
            child: Text(_showAll ? 'Show fewer'.tr() : 'Show all {n}'.tr({'n': d.plan.length}))),
    ];
  }

  int? _firstAccount() => (ref.read(accountsProvider).value ?? const []).where((a) => !a.archived).firstOrNull?.id;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = ref.watch(debtsProvider).where((d) => d.debt.id == widget.id).firstOrNull;
    if (d == null) return const SizedBox.shrink();
    // A payment linked, unlinked or deleted below changes what comes next.
    ref.listen(debtsProvider, (_, _) => _suggest());
    final debt = d.debt;
    final extra = extraCostText(d.extraCost, debt.principal - debt.fees, debt.currency);
    final accounts = _accounts(ref);
    Future<bool> delete() async {
      if (!await confirm(context, 'Delete "{name}"?'.tr({'name': debt.title}),
          trCount(d.payments.length, 'Its {n} payments are deleted too, and account balances change back.',
              'Its {n} payments are deleted too, and account balances change back.'))) {
        return false;
      }
      await ref.read(planningProvider).deleteDebt(debt.id);
      return true;
    }

    return FormSheet(
      outcome: d.isSettled
          ? null
          : Outcome(changes: [
              if (parseMoney(_amount.text, debt.currency) case final amount? when amount > 0) ...[
                balanceChange(ref, accounts.where((a) => a.id == _account).firstOrNull,
                    debt.direction == DebtDirection.owedToMe ? amount : -amount, debt.currency),
                if (!_payOff && amount <= d.remaining)
                  (
                    name: 'Left to pay'.tr(),
                    before: formatMoney(d.remaining, debt.currency),
                    after: formatMoney(d.remaining - amount, debt.currency),
                  ),
              ],
            ]),
      title: debt.title,
      saveLabel: d.isSettled ? 'Close'.tr() : 'Record payment'.tr(),
      onDelete: delete,
      onSave: () async {
        if (d.isSettled) return;
        final amount = readMoney(_amount, debt.currency);
        if (amount > d.remaining) {
          throw RuleException('Only {amount} is left.'.tr({'amount': formatMoney(d.remaining, debt.currency)}));
        }
        final category = (ref.read(categoriesProvider).value ?? const <Category>[])
            .where((c) => c.icon == 'installment' && !c.isIncome)
            .firstOrNull;
        final planning = ref.read(planningProvider);
        await (_payOff ? planning.payOffDebt : planning.payDebt)(debt, amount,
            account: accounts.where((a) => a.id == _account).firstOrNull,
            categoryId: category?.id,
            date: _date,
            rates: ref.read(ratesProvider));
      },
      children: [
        Text('{direction}: {left} left of {total}'.tr({
          'direction': debt.direction.label,
          'left': formatMoney(d.remaining, debt.currency),
          'total': formatMoney(debt.principal, debt.currency),
        })),
        if (extra != null) Text(extra),
        if (debt.note.isNotEmpty) Text(debt.note),
        if (!d.isSettled) ...[
          if (debt.isInstallment)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Pay it off early'.tr()),
                subtitle: Text('Enter the amount you agreed on. What is let off is not spending'.tr()),
                value: _payOff,
                onChanged: (v) {
                  _payOff = v;
                  _suggest();
                }),
          MoneyField(_amount, debt.currency, label: 'Payment'.tr(), onChanged: (_) => setState(() {})),
          AccountField(
              label: debt.direction == DebtDirection.owedToMe ? 'Received into'.tr() : 'Paid from'.tr(),
              accounts: accounts,
              selected: _account,
              none: 'Do not change any balance'.tr(),
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (v) => setState(() => _date = v)),
          OutlinedButton.icon(
              onPressed: () => showSheet(context, LinkTxnSheet(debt: debt)),
              icon: const Icon(Icons.link),
              label: Text('Use a transaction you already added'.tr())),
        ],
        OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              showSheet(context, DebtSheet(edit: debt));
            },
            child: Text('Edit'.tr())),
        if (d.plan.length > 1 && debt.firstDue != null) ..._table(d),
        if (d.payments.isNotEmpty) Text('Payments'.tr(), style: Theme.of(context).textTheme.titleSmall),
        for (final p in d.payments)
          Row(children: [
            Expanded(
                child: Text(DebtStatus.isDiscount(debt, p)
                    ? '{date} · Let off'.tr({'date': shortDate(p.date)})
                    : shortDate(p.date))),
            RowMoney(formatMoney(p.amount, p.currency)),
            UnlinkButton(p),
            IconButton(
                tooltip: 'Delete payment'.tr(),
                icon: const Icon(Icons.close, size: 20),
                onPressed: () async {
                  if (await confirm(context, 'Delete this payment?'.tr(), 'The balance will be recalculated.'.tr())) {
                    await ref.read(ledgerProvider).deleteTxn(p);
                  }
                }),
          ]),
      ],
    );
  }
}

/// Picks income or spending already in the list to count as a payment of [debt]
/// or a share or pot of [circle].
class LinkTxnSheet extends ConsumerStatefulWidget {
  const LinkTxnSheet({super.key, this.debt, this.circle});
  final Debt? debt;
  final Circle? circle;
  @override
  ConsumerState<LinkTxnSheet> createState() => _LinkTxnSheetState();
}

class _LinkTxnSheetState extends ConsumerState<LinkTxnSheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final LinkTxnSheet(:debt, :circle) = widget;
    final currency = debt?.currency ?? circle!.currency;
    final accounts = {for (final a in _accounts(ref)) a.id: a.name.tr()};
    final query = _query.text.trim().toLowerCase();
    final fits = (ref.watch(historyProvider).value ?? const <Txn>[]).where((t) =>
        t.debtId == null && t.circleId == null && t.currency == currency &&
        (debt == null
            ? t.type.isExpense || t.type.isIncome
            : debt.direction == DebtDirection.owedToMe ? t.type.isIncome : t.type.isExpense) &&
        t.title.toLowerCase().contains(query));
    return FormSheet(
      title: 'Choose a transaction'.tr(),
      saveLabel: 'Close'.tr(),
      onSave: () async {},
      children: [
        TextInput(_query, 'Search by title'.tr(), onChanged: (_) => setState(() {})),
        if (fits.isEmpty) EmptyHint('Nothing in {currency} fits here.'.tr({'currency': currency})),
        // shortcut: the newest 30 of the last 12 months, page it if people link older ones.
        for (final t in fits.take(30))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t.title.isEmpty ? t.type.label : shownTitle(t.title), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text([shortDate(t.date), ?accounts[t.accountId]].join(' · ')),
            trailing: RowMoney(formatMoney(t.type.isIncome ? t.amount : -t.amount, t.currency, sign: true)),
            onTap: () => guarded(context, () async {
              await ref.read(planningProvider).linkTxn(t, debt: debt, circle: circle);
              if (context.mounted) Navigator.pop(context);
            }),
          ),
      ],
    );
  }
}

/// Makes a payment a plain transaction again. Nothing to show for one that
/// never used an account.
class UnlinkButton extends ConsumerWidget {
  const UnlinkButton(this.txn, {super.key});
  final Txn txn;

  @override
  Widget build(BuildContext context, WidgetRef ref) => txn.accountId == null
      ? const SizedBox.shrink()
      : IconButton(
          tooltip: 'Unlink payment'.tr(),
          icon: const Icon(Icons.link_off, size: 20),
          onPressed: () async {
            if (await confirm(context, 'Unlink this payment?'.tr(),
                    'It stays in your transactions as normal spending or income.'.tr(), action: 'Unlink'.tr()) &&
                context.mounted) {
              await guarded(context, () => ref.read(planningProvider).unlinkTxn(txn));
            }
          });
}

class GoalSheet extends ConsumerStatefulWidget {
  const GoalSheet({super.key, this.edit});
  final Goal? edit;
  @override
  ConsumerState<GoalSheet> createState() => _GoalSheetState();
}

class _GoalSheetState extends ConsumerState<GoalSheet> {
  late final g = widget.edit;
  late String _currency = g?.currency ?? ref.read(settingsProvider).baseCurrency;
  late final _name = TextEditingController(text: g?.name);
  late final _target = TextEditingController(text: g == null ? '' : moneyToInput(g!.target, g!.currency));
  late DateTime? _deadline = g?.deadline;

  /// Null until the sources load, or saving could drop them.
  Set<int>? _assets, _circles;
  late Season? _season = g?.season;

  void _pick(Season? season) => setState(() {
        if (_name.text.trim().isEmpty || (_season?.isNameOf(_name.text) ?? false)) _name.text = season?.label ?? '';
        if (season != null) _deadline = nextSeason(season, dayOf(DateTime.now()));
        _season = season;
      });

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(goalSourcesProvider).value case final sources? when _assets == null) {
      final (assets, circles) = g == null ? (<int>{}, <int>{}) : goalSourceIds(g!, sources);
      _assets = assets;
      _circles = circles;
    }
    final assets = ref.watch(assetsProvider).value ?? const <Asset>[], circles = ref.watch(circlesProvider);
    Widget chip(String name, (String, Color) look, Set<int>? chosen, int id) => ChoiceChip(
        showCheckmark: false,
        avatar: ExcludeSemantics(child: Text(look.$1, textScaler: TextScaler.noScaling)),
        label: Text(name),
        selected: chosen?.contains(id) ?? false,
        onSelected: chosen == null ? null : (on) => setState(() => on ? chosen.add(id) : chosen.remove(id)));
    final today = ref.watch(todayProvider), target = parseMoney(_target.text, _currency) ?? 0;
    final rates = ref.watch(ratesProvider);
    // From what is chosen now, not what was saved.
    final saved = [
      for (final c in ref.watch(contributionsProvider).value ?? const <GoalContribution>[]) if (c.goalId == g?.id) c.amount,
      for (final x in assets) if (_assets?.contains(x.id) ?? false) rates.convert(assetValue(x), x.currency, _currency) ?? 0,
      for (final c in circles)
        if (c.balance > 0 && (_circles?.contains(c.circle.id) ?? false)) rates.convert(c.balance, c.circle.currency, _currency) ?? 0,
    ].fold(0, (s, v) => s + v);
    final left = target - saved;
    final months = switch (_deadline) {
      final end? when end.isAfter(today) => max(1, (end.year - today.year) * 12 + end.month - today.month),
      _ => 0,
    };
    return FormSheet(
      outcome: Outcome(lines: [
        if (left > 0 && months > 0)
          'Set aside {amount} a month to have it by {date}.'
              .tr({'amount': formatMoney((left / months).ceil(), _currency), 'date': shortDate(_deadline!)}),
      ]),
      title: g == null ? 'New goal'.tr() : 'Edit goal'.tr(),
      onSave: () async {
        await ref.read(planningProvider).saveGoal(GoalsCompanion(
          id: g == null ? const Value.absent() : Value(g!.id),
          workspaceId: Value(ref.workspaceId),
          name: Value(readText(_name, 'name')),
          target: Value(readMoney(_target, _currency, name: 'target')),
          currency: Value(_currency),
          deadline: Value(_deadline),
          season: Value(_season),
        ), assets: _assets!, circles: _circles!);
      },
      children: [
        Wrap(spacing: 8, children: [
          for (final v in Season.values)
            ChoiceChip(
                showCheckmark: false,
                avatar: ExcludeSemantics(child: Text(v.emoji, textScaler: TextScaler.noScaling)),
                label: Text(v.label),
                selected: v == _season,
                onSelected: (on) => _pick(on ? v : null)),
        ]),
        TextInput(_name, 'Name'.tr(), hint: 'New car'.tr()),
        Row(children: [
          Expanded(child: MoneyField(_target, _currency, label: 'Target'.tr(), onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          SizedBox(
              width: currencyWidth(context),
              child: CurrencyPicker(_currency, g == null ? (c) => setState(() => _currency = c) : null)),
        ]),
        DateField(_deadline, (d) => setState(() => _deadline = d),
            label: 'Target date (optional)'.tr(), onClear: () => setState(() => _deadline = null)),
        if (_season != null && _season != Season.school)
          Text('Worked out from the Islamic calendar. The moon sighting can move it by a day or two.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        if (assets.isNotEmpty || circles.isNotEmpty) ...[
          Text('What counts toward it (optional)'.tr(), style: Theme.of(context).textTheme.titleSmall),
          Wrap(spacing: 8, children: [
            for (final a in assets) chip(a.name, assetEmoji[a.kind]!, _assets, a.id),
            for (final c in circles) chip(c.circle.name, circleLook, _circles, c.circle.id),
          ]),
          if (circles.isNotEmpty)
            Text("A gam'eya counts by what you have paid, until you take the pot.".tr(), style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
  }
}

class GoalDetailSheet extends ConsumerStatefulWidget {
  const GoalDetailSheet(this.id, {super.key});
  final int id;
  @override
  ConsumerState<GoalDetailSheet> createState() => _GoalDetailSheetState();
}

class _GoalDetailSheetState extends ConsumerState<GoalDetailSheet> {
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = (ref.watch(goalsProvider).value ?? const []).where((g) => g.id == widget.id).firstOrNull;
    if (g == null) return const SizedBox.shrink();
    final db = ref.read(dbProvider);
    final total = goalTotals(ref)[g.id]!;
    final history = (ref.watch(contributionsProvider).value ?? const []).where((c) => c.goalId == g.id);
    return FormSheet(
      outcome: Outcome(changes: [
        if (parseMoney(_amount.text, g.currency) case final amount? when amount != 0)
          (name: 'Set aside'.tr(), before: formatMoney(total, g.currency), after: formatMoney(total + amount, g.currency)),
      ]),
      title: g.name,
      saveLabel: 'Add to goal'.tr(),
      onSave: () async {
        final amount = readMoney(_amount, g.currency, allowZero: true);
        if (amount == 0) throw RuleException('Enter an amount. Use minus to take money out.'.tr());
        // Assets and gam'eyas are not taken out here, and may stop counting.
        final byHand = history.fold<int>(0, (s, c) => s + c.amount);
        if (amount < 0 && byHand + amount < 0) {
          throw RuleException('You can take out {amount} at most.'.tr({'amount': formatMoney(max(0, byHand), g.currency)}));
        }
        await db.into(db.goalContributions).insert(
            GoalContributionsCompanion.insert(goalId: g.id, amount: amount, date: DateTime.now()));
      },
      onDelete: () async {
        if (!await confirm(context, 'Delete this goal?'.tr(), 'Your account balances do not change.'.tr())) return false;
        await (db.delete(db.goals)..where((x) => x.id.equals(g.id))).go();
        return true;
      },
      children: [
        Text('{saved} of {target}'
            .tr({'saved': formatMoney(total, g.currency), 'target': formatMoney(g.target, g.currency)})),
        MoneyField(_amount, g.currency, onChanged: (_) => setState(() {})),
        Text('This marks money as set aside. It stays in its account.'.tr(), style: Theme.of(context).textTheme.bodySmall),
        for (final c in history)
          Row(children: [
            Expanded(child: Text(shortDate(c.date))),
            Text(formatMoney(c.amount, g.currency, sign: true)),
            IconButton(
                tooltip: 'Remove'.tr(),
                icon: const Icon(Icons.close, size: 20),
                onPressed: () async {
                  if (await confirm(context, 'Remove this amount?'.tr(), 'Your account balances do not change.'.tr(), action: 'Remove'.tr())) {
                    await (db.delete(db.goalContributions)..where((x) => x.id.equals(c.id))).go();
                  }
                }),
          ]),
        if (g.season != null && g.deadline != null && g.deadline!.isBefore(ref.watch(todayProvider)))
          FilledButton.tonal(
              onPressed: () async {
                if (await confirm(context, 'Start again for next year?'.tr(),
                    "What you added goes back to zero. Assets and gam'eyas still count until you remove them from the goal.".tr(), action: 'Start again'.tr())) {
                  await ref.read(planningProvider).restartSeason(g, DateTime.now());
                }
              },
              child: Text('Start again for next year'.tr())),
        OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              showSheet(context, GoalSheet(edit: g));
            },
            child: Text('Edit goal'.tr())),
      ],
    );
  }
}

/// Add or edit something owned: gold, a certificate, a car.
