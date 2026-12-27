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
        if (r.active)
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                Text('Next: {date}'.tr({'date': shortDate(next)})),
                MoneyField(_once, r.currency, label: 'Amount this time'.tr()),
                Row(spacing: 8, children: [
                  Expanded(
                      child: FilledButton.tonal(
                          onPressed: _busy ? null : () => act(() =>
                              planning.payOccurrence(r, r.occurrence, ref.read(ratesProvider),
                                  date: DateTime.now(), amount: readMoney(_once, r.currency))),
                          child: Text(r.type == TxType.income ? 'Received'.tr() : 'Paid now'.tr()))),
                  Expanded(
                      child: OutlinedButton(
                          onPressed: _busy ? null : () => act(() => planning.setOccurrence(r, r.occurrence + 1)),
                          child: Text('Skip once'.tr()))),
                ]),
              ]),
            ),
          ),
        TextInput(_title, 'Title'.tr()),
        MoneyField(_amount, r.currency),
        Picker<int>(
            label: 'Account'.tr(),
            value: _account,
            items: accountItems(_accounts(ref), selected: _account),
            onChanged: (v) => setState(() => _account = v)),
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

class DebtSheet extends ConsumerStatefulWidget {
  const DebtSheet({super.key, this.edit});
  final Debt? edit;
  @override
  ConsumerState<DebtSheet> createState() => _DebtSheetState();
}

class _DebtSheetState extends ConsumerState<DebtSheet> {
  late final d = widget.edit;
  late final _title = TextEditingController(text: d?.title);
  late final _amount = TextEditingController(text: d == null ? '' : moneyToInput(d!.principal, d!.currency));
  late final _count = TextEditingController(text: '${d?.installments ?? 12}');
  late final _note = TextEditingController(text: d?.note);
  late final _price =
      TextEditingController(text: d == null || d!.fees == 0 ? '' : moneyToInput(d!.principal - d!.fees, d!.currency));
  late final _monthly = TextEditingController(
      text: d == null ? '' : moneyToInput((d!.principal / d!.installments).ceil(), d!.currency));
  late DebtDirection _direction = d?.direction ?? DebtDirection.owedByMe;
  late bool _installment = d != null && (d!.isInstallment || d!.installments > 1);
  late String _currency = d?.currency ?? ref.read(settingsProvider).baseCurrency;
  int? _account;
  DateTime _date = DateTime.now();
  late DateTime? _due = d?.firstDue;
  late int? _card = d?.cardId;

  /// Whether to delete the purchase itself, which the installments stand for.
  bool _replace = true;

  /// Purchases already on the card that look like this one.
  List<Txn> _recorded(int? total, int? price) => _card == null || d?.cardId != null
      ? const []
      : [
          for (final t in ref.watch(historyProvider).value ?? const <Txn>[])
            if (t.type.isExpense && t.accountId == _card && t.debtId == null && t.recurringId == null &&
                t.currency == _currency && (t.amount == total || t.amount == price))
              t,
        ].take(1).toList();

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
    for (final c in [_title, _amount, _count, _note, _price, _monthly]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts(ref);
    final toMe = _direction == DebtDirection.owedToMe;
    final total = parseMoney(_amount.text, _currency), price = parseMoney(_price.text, _currency);
    final cards = {
      for (final a in accounts)
        if (a.type == AccountType.card && (!a.archived || a.id == _card)) a.id: a.name.tr(),
    };
    final recorded = _installment && !toMe ? _recorded(total, price) : const <Txn>[];
    final cost = total == null || price == null || price <= 0 ? null : extraCostText(total - price, price, _currency);
    return FormSheet(
      title: d == null ? 'New debt or installment plan'.tr() : 'Edit {name}'.tr({'name': d!.title}),
      onSave: () async {
        final count = _installment ? _months : 1;
        if (count < 1 || count > 600) throw RuleException('Enter how many installments there are.'.tr());
        if (_installment && _due == null) throw RuleException('Choose the first due date.'.tr());
        final principal = readMoney(_amount, _currency);
        final cash = _installment && !toMe ? readMoney(_price, _currency, allowZero: true, name: 'price') : 0;
        final fees = cash == 0 ? 0 : principal - cash;
        final cardId = _installment && !toMe ? _card : null;
        final replaces = {if (cardId != null && _replace) for (final t in recorded) t.id};
        final planning = ref.read(planningProvider), rates = ref.read(ratesProvider);
        if (d != null) {
          await planning.saveDebt(d!, title: readText(_title, 'name'), principal: principal, installments: count,
              firstDue: _due, fees: fees, note: _note.text.trim(), cardId: cardId, replaces: replaces, rates: rates);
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
                firstDue: Value(_due),
                note: Value(_note.text.trim()),
                cardId: Value(cardId),
              ),
              replaces: replaces,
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
        TextInput(_title, toMe ? 'Who owes you'.tr() : 'Who or what for'.tr(), hint: toMe ? null : 'Laptop, Ahmed, bank loan'.tr()),
        if (d == null)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Paid in monthly installments'.tr()),
              subtitle: toMe ? null : Text('Each payment counts as spending'.tr()),
              value: _installment,
              onChanged: (v) => setState(() => _installment = v)),
        if (_installment) ...[
          TextInput(_count, 'Number of installments'.tr(), keyboard: TextInputType.number, onChanged: (_) => _workOut()),
          MoneyField(_monthly, _currency, label: 'Each month'.tr(), onChanged: (_) => _workOut(byMonth: true)),
        ],
        Row(children: [
          Expanded(
              child: MoneyField(_amount, _currency,
                  label: _installment ? 'Total amount'.tr() : 'Amount'.tr(), onChanged: (_) => _workOut(byMonth: false))),
          const SizedBox(width: 8),
          SizedBox(
              width: currencyWidth(context),
              child: CurrencyPicker(_currency, d == null ? (c) => setState(() => _currency = c) : null)),
        ]),
        if (_installment && !toMe) ...[
          MoneyField(_price, _currency, label: 'Cash price (optional)'.tr(), onChanged: (_) => setState(() {})),
          if (cost != null) Semantics(liveRegion: true, child: Text(cost)),
        ],
        DateField(_due, (d) => setState(() => _due = dayOf(d)),
            label: _installment ? 'First due date'.tr() : 'Due date (optional)'.tr(), onClear: () => setState(() => _due = null)),
        if (_installment && !toMe && cards.isNotEmpty) ...[
          Picker<int?>(
              label: 'Installments are charged to'.tr(),
              value: _card,
              items: {null: 'No card, I pay them myself'.tr(), ...cards},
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
        ],
        // An installment purchase brings goods, not cash, so it has no opening movement.
        if (d == null && (toMe || !_installment)) ...[
          Picker<int?>(
              label: toMe ? 'Paid out from'.tr() : 'Received into'.tr(),
              value: _account,
              items: {null: 'Do not change any balance'.tr(), ...accountItems(accounts, selected: _account)},
              onChanged: (v) => setState(() => _account = v)),
          if (_account != null) DateField(_date, (d) => setState(() => _date = d)),
        ],
        TextInput(_note, 'Note'.tr(), lines: 3),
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
  bool _payOff = false;

  void _suggest() {
    final d = ref.read(debtsProvider).where((d) => d.debt.id == widget.id).firstOrNull;
    if (d == null) return;
    setState(() => _amount.text =
        d.isSettled ? '' : moneyToInput(_payOff ? d.remaining : d.nextAmount, d.debt.currency));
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
      final db = ref.read(dbProvider);
      await (db.delete(db.debts)..where((x) => x.id.equals(debt.id))).go();
      return true;
    }

    return FormSheet(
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
          MoneyField(_amount, debt.currency, label: 'Payment'.tr()),
          Picker<int?>(
              label: debt.direction == DebtDirection.owedToMe ? 'Received into'.tr() : 'Paid from'.tr(),
              value: _account,
              items: {null: 'Do not change any balance'.tr(), ...accountItems(accounts, selected: _account)},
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
  late int? _asset = g?.assetId;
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
    final db = ref.read(dbProvider);
    return FormSheet(
      title: g == null ? 'New goal'.tr() : 'Edit goal'.tr(),
      onSave: () async {
        final row = GoalsCompanion(
          workspaceId: Value(ref.workspaceId),
          name: Value(readText(_name, 'name')),
          target: Value(readMoney(_target, _currency, name: 'target')),
          currency: Value(_currency),
          deadline: Value(_deadline),
          assetId: Value(_asset),
          season: Value(_season),
        );
        g == null
            ? await db.into(db.goals).insert(row)
            : await (db.update(db.goals)..where((x) => x.id.equals(g!.id))).write(row);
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
          Expanded(child: MoneyField(_target, _currency, label: 'Target'.tr())),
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
        Picker<int?>(
            label: 'Backed by asset (optional)'.tr(),
            value: _asset,
            items: {null: 'None'.tr(), for (final a in ref.watch(assetsProvider).value ?? const <Asset>[]) a.id: a.name},
            onChanged: (v) => setState(() => _asset = v)),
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
      title: g.name,
      saveLabel: 'Add to goal'.tr(),
      onSave: () async {
        final amount = readMoney(_amount, g.currency, allowZero: true);
        if (amount == 0) throw RuleException('Enter an amount. Use minus to take money out.'.tr());
        if (total + amount < 0) throw RuleException('The goal only has {amount}.'.tr({'amount': formatMoney(total, g.currency)}));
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
        MoneyField(_amount, g.currency),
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
                    'The saved amount goes back to zero. Your account balances do not change.'.tr(), action: 'Start again'.tr())) {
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
