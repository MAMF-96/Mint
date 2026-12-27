import 'package:drift/drift.dart' show Value;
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
  late int _account = r.accountId;
  late bool _auto = r.autoPost, _active = r.active, _subscription = r.isSubscription;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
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
        if (!await confirm(context, 'Stop tracking this?', 'Transactions it already added stay.', action: 'Stop')) return false;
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
                Text('Next: ${shortDate(next)}'),
                Row(spacing: 8, children: [
                  Expanded(
                      child: FilledButton.tonal(
                          onPressed: _busy ? null : () => act(() =>
                              planning.payOccurrence(r, r.occurrence, ref.read(ratesProvider), date: DateTime.now())),
                          child: Text(r.type == TxType.income ? 'Received' : 'Paid now'))),
                  Expanded(
                      child: OutlinedButton(
                          onPressed: _busy ? null : () => act(() => planning.setOccurrence(r, r.occurrence + 1)),
                          child: const Text('Skip once'))),
                ]),
              ]),
            ),
          ),
        TextInput(_title, 'Title'),
        MoneyField(_amount, r.currency),
        Picker<int>(
            label: 'Account',
            value: _account,
            items: accountItems(_accounts(ref), selected: _account),
            onChanged: (v) => setState(() => _account = v)),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Add automatically'),
            subtitle: const Text('Off: it waits in Coming up until you confirm'),
            value: _auto,
            onChanged: (v) => setState(() => _auto = v)),
        if (r.type == TxType.expense)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Subscription'),
              value: _subscription,
              onChanged: (v) => setState(() => _subscription = v)),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Active'),
            value: _active,
            onChanged: (v) => setState(() => _active = v)),
      ],
    );
  }
}

class DebtSheet extends ConsumerStatefulWidget {
  const DebtSheet({super.key});
  @override
  ConsumerState<DebtSheet> createState() => _DebtSheetState();
}

class _DebtSheetState extends ConsumerState<DebtSheet> {
  final _title = TextEditingController(), _amount = TextEditingController(), _count = TextEditingController(text: '12');
  final _note = TextEditingController();
  DebtDirection _direction = DebtDirection.owedByMe;
  bool _installment = false;
  late String _currency = ref.read(settingsProvider).baseCurrency;
  int? _account;
  DateTime _date = DateTime.now();
  DateTime? _due;

  @override
  void dispose() {
    for (final c in [_title, _amount, _count, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts(ref);
    final toMe = _direction == DebtDirection.owedToMe;
    return FormSheet(
      title: 'New debt or installment plan',
      onSave: () async {
        final count = _installment ? int.tryParse(asciiDigits(_count.text)) ?? 0 : 1;
        if (count < 1 || count > 600) throw RuleException('Enter how many installments there are.');
        if (_installment && _due == null) throw RuleException('Choose the first due date.');
        await ref.read(planningProvider).addDebt(
              DebtsCompanion.insert(
                workspaceId: ref.workspaceId,
                title: readText(_title, 'name'),
                direction: _direction,
                principal: readMoney(_amount, _currency),
                currency: _currency,
                isInstallment: Value(_installment && !toMe),
                installments: Value(count),
                firstDue: Value(_due),
                note: Value(_note.text.trim()),
              ),
              account: toMe || !_installment ? accounts.where((a) => a.id == _account).firstOrNull : null,
              date: _date,
              rates: ref.read(ratesProvider),
            );
      },
      children: [
        PillTabs<DebtDirection>(
          items: {for (final d in DebtDirection.values) d: d.label},
          value: _direction,
          onChanged: (d) => setState(() => _direction = d),
        ),
        TextInput(_title, toMe ? 'Who owes you' : 'Who or what for', hint: toMe ? null : 'Laptop, Ahmed, bank loan'),
        Row(children: [
          Expanded(child: MoneyField(_amount, _currency, label: _installment ? 'Total amount' : 'Amount')),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
        ]),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Paid in monthly installments'),
            subtitle: toMe ? null : const Text('Each payment counts as spending'),
            value: _installment,
            onChanged: (v) => setState(() => _installment = v)),
        if (_installment) TextInput(_count, 'Number of installments', keyboard: TextInputType.number),
        DateField(_due, (d) => setState(() => _due = dayOf(d)),
            label: _installment ? 'First due date' : 'Due date (optional)', onClear: () => setState(() => _due = null)),
        // An installment purchase brings goods, not cash, so it has no opening movement.
        if (toMe || !_installment) ...[
          Picker<int?>(
              label: toMe ? 'Paid out from' : 'Received into',
              value: _account,
              items: {null: 'Do not change any balance', ...accountItems(accounts)},
              onChanged: (v) => setState(() => _account = v)),
          if (_account != null) DateField(_date, (d) => setState(() => _date = d)),
        ],
        TextInput(_note, 'Note', lines: 3),
      ],
    );
  }
}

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
  late int? _account = _firstAccount();
  DateTime _date = DateTime.now();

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
    final debt = d.debt;
    final accounts = _accounts(ref);
    Future<bool> delete() async {
      if (!await confirm(context, 'Delete "${debt.title}"?',
          'Its ${d.payments.length} payments are deleted too, and account balances change back.')) {
        return false;
      }
      final db = ref.read(dbProvider);
      await (db.delete(db.debts)..where((x) => x.id.equals(debt.id))).go();
      return true;
    }

    return FormSheet(
      title: debt.title,
      saveLabel: d.isSettled ? 'Close' : 'Record payment',
      onDelete: delete,
      onSave: () async {
        if (d.isSettled) return;
        final amount = readMoney(_amount, debt.currency);
        if (amount > d.remaining) {
          throw RuleException('Only ${formatMoney(d.remaining, debt.currency)} is left.');
        }
        final category = (ref.read(categoriesProvider).value ?? const <Category>[])
            .where((c) => c.icon == 'installment' && !c.isIncome)
            .firstOrNull;
        await ref.read(planningProvider).payDebt(debt, amount,
            account: accounts.where((a) => a.id == _account).firstOrNull,
            categoryId: category?.id,
            date: _date,
            rates: ref.read(ratesProvider));
      },
      children: [
        Text(
            '${debt.direction.label}: ${formatMoney(d.remaining, debt.currency)} left of ${formatMoney(debt.principal, debt.currency)}'),
        if (debt.note.isNotEmpty) Text(debt.note),
        if (!d.isSettled) ...[
          MoneyField(_amount, debt.currency, label: 'Payment'),
          Picker<int?>(
              label: debt.direction == DebtDirection.owedToMe ? 'Received into' : 'Paid from',
              value: _account,
              items: {null: 'Do not change any balance', ...accountItems(accounts)},
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (v) => setState(() => _date = v)),
        ],
        if (d.payments.isNotEmpty) Text('Payments', style: Theme.of(context).textTheme.titleSmall),
        for (final p in d.payments)
          Row(children: [
            Expanded(child: Text(shortDate(p.date))),
            Text(formatMoney(p.amount, p.currency)),
            IconButton(
                tooltip: 'Delete payment',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () async {
                  if (await confirm(context, 'Delete this payment?', 'The balance will be recalculated.')) {
                    await ref.read(ledgerProvider).deleteTxn(p);
                  }
                }),
          ]),
      ],
    );
  }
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
        final old = _season?.label ?? '';
        if (_name.text.trim().isEmpty || _name.text == old) _name.text = season?.label ?? '';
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
      title: g == null ? 'New goal' : 'Edit goal',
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
        TextInput(_name, 'Name', hint: 'New car'),
        Row(children: [
          Expanded(child: MoneyField(_target, _currency, label: 'Target')),
          const SizedBox(width: 8),
          SizedBox(
              width: currencyWidth(context),
              child: CurrencyPicker(_currency, g == null ? (c) => setState(() => _currency = c) : null)),
        ]),
        DateField(_deadline, (d) => setState(() => _deadline = d),
            label: 'Target date (optional)', onClear: () => setState(() => _deadline = null)),
        if (_season != null && _season != Season.school)
          Text('Worked out from the Islamic calendar. The moon sighting can move it by a day or two.',
              style: Theme.of(context).textTheme.bodySmall),
        Picker<int?>(
            label: 'Backed by asset (optional)',
            value: _asset,
            items: {null: 'None', for (final a in ref.watch(assetsProvider).value ?? const <Asset>[]) a.id: a.name},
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
      saveLabel: 'Add to goal',
      onSave: () async {
        final amount = readMoney(_amount, g.currency, allowZero: true);
        if (amount == 0) throw RuleException('Enter an amount. Use minus to take money out.');
        if (total + amount < 0) throw RuleException('The goal only has ${formatMoney(total, g.currency)}.');
        await db.into(db.goalContributions).insert(
            GoalContributionsCompanion.insert(goalId: g.id, amount: amount, date: DateTime.now()));
      },
      onDelete: () async {
        if (!await confirm(context, 'Delete this goal?', 'Your account balances do not change.')) return false;
        await (db.delete(db.goals)..where((x) => x.id.equals(g.id))).go();
        return true;
      },
      children: [
        Text('${formatMoney(total, g.currency)} of ${formatMoney(g.target, g.currency)}'),
        MoneyField(_amount, g.currency),
        Text('This marks money as set aside. It stays in its account.', style: Theme.of(context).textTheme.bodySmall),
        for (final c in history)
          Row(children: [
            Expanded(child: Text(shortDate(c.date))),
            Text(formatMoney(c.amount, g.currency, sign: true)),
            IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () async {
                  if (await confirm(context, 'Remove this amount?', 'Your account balances do not change.', action: 'Remove')) {
                    await (db.delete(db.goalContributions)..where((x) => x.id.equals(c.id))).go();
                  }
                }),
          ]),
        if (g.season != null && g.deadline != null && g.deadline!.isBefore(ref.watch(todayProvider)))
          FilledButton.tonal(
              onPressed: () async {
                if (await confirm(context, 'Start again for next year?',
                    'The saved amount goes back to zero. Your account balances do not change.', action: 'Start again')) {
                  await ref.read(planningProvider).restartSeason(g, DateTime.now());
                }
              },
              child: const Text('Start again for next year')),
        OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              showSheet(context, GoalSheet(edit: g));
            },
            child: const Text('Edit goal')),
      ],
    );
  }
}

/// Add or edit something owned: gold, a certificate, a car.
class AssetSheet extends ConsumerStatefulWidget {
  const AssetSheet({super.key, this.edit});
  final Asset? edit;
  @override
  ConsumerState<AssetSheet> createState() => _AssetSheetState();
}

class _AssetSheetState extends ConsumerState<AssetSheet> {
  late final a = widget.edit;
  late AssetKind _kind = a?.kind ?? AssetKind.gold;
  late String _currency = a?.currency ?? ref.read(settingsProvider).baseCurrency;
  late final _name = TextEditingController(text: a?.name);
  late final _quantity = TextEditingController(
      text: a == null ? '' : (a!.quantity % 1 == 0 ? '${a!.quantity.toInt()}' : '${a!.quantity}'));
  late final _price = TextEditingController(text: a == null ? '' : moneyToInput(a!.unitPrice, a!.currency));
  late final _cost = TextEditingController(text: a == null || a!.cost == 0 ? '' : moneyToInput(a!.cost, a!.currency));
  late DateTime? _maturity = a?.maturity;

  @override
  void dispose() {
    for (final c in [_name, _quantity, _price, _cost]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    return FormSheet(
      title: a == null ? 'New asset' : 'Edit asset',
      onSave: () async {
        final quantity = double.tryParse(plainNumber(_quantity.text)) ?? 0;
        if (quantity <= 0 || !quantity.isFinite) throw RuleException('Enter how many ${_kind.unit} you own.');
        final row = AssetsCompanion(
          workspaceId: Value(ref.workspaceId),
          name: Value(_name.text.trim().isEmpty ? _kind.label : _name.text.trim()),
          kind: Value(_kind),
          quantity: Value(quantity),
          unitPrice: Value(readMoney(_price, _currency, name: 'price')),
          cost: Value(readMoney(_cost, _currency, allowZero: true, name: 'cost')),
          currency: Value(_currency),
          maturity: Value(_kind == AssetKind.certificate ? _maturity : null),
        );
        a == null
            ? await db.into(db.assets).insert(row)
            : await (db.update(db.assets)..where((x) => x.id.equals(a!.id))).write(row);
      },
      onDelete: a == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete this asset?', 'It will no longer count in your net worth.')) return false;
              await (db.delete(db.assets)..where((x) => x.id.equals(a!.id))).go();
              return true;
            },
      children: [
        Wrap(spacing: 8, children: [
          for (final k in AssetKind.values)
            ChoiceChip(
                showCheckmark: false, label: Text(k.label), selected: k == _kind, onSelected: (_) => setState(() => _kind = k)),
        ]),
        TextInput(_name, 'Name', hint: _kind == AssetKind.gold ? '21k bracelet' : _kind.label),
        TextInput(_quantity, 'Quantity (${_kind.unit})', keyboard: const TextInputType.numberWithOptions(decimal: true)),
        Row(children: [
          Expanded(child: MoneyField(_price, _currency, label: 'Price today, each')),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
        ]),
        MoneyField(_cost, _currency, label: 'Total paid for it (optional)'),
        if (_kind == AssetKind.certificate)
          DateField(_maturity, (d) => setState(() => _maturity = dayOf(d)),
              label: 'Maturity date', onClear: () => setState(() => _maturity = null)),
        Text('Mint has no internet access, so update prices yourself.', style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// Unrealised gain, or null when the purchase cost is unknown.
int? assetGain(Asset a) => a.cost == 0 ? null : assetValue(a) - a.cost;
