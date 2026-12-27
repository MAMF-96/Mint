import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import 'dashboard_screen.dart';
import 'plan_sheets.dart';
import 'quick_entry_sheet.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  static const _icons = {
    AccountType.cash: Icons.payments_outlined,
    AccountType.card: Icons.credit_card,
    AccountType.wallet: Icons.phone_android,
    AccountType.bank: Icons.account_balance_outlined,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final isHr = ref.watch(isHrProvider);
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final balances = ref.watch(balancesProvider).value ?? const {};
    final assets = ref.watch(assetsProvider).value ?? const [];
    final worth = ref.watch(netWorthProvider);
    Widget tile(Account a) {
      final balance = balances[a.id] ?? 0;
      return ListTile(
        leading: Icon(_icons[a.type]),
        title: Text(a.name),
        subtitle: Text(a.archived
            ? 'Archived'
            : a.creditLimit != null
                ? '${formatMoney(a.creditLimit! + balance, a.currency)} available'
                    '${a.dueDay == null ? '' : ', due on day ${a.dueDay}'}'
                : a.type.label),
        trailing: RowMoney(formatMoney(balance, a.currency)),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(a.id))),
      );
    }

    return ListView(padding: pagePadding, children: [
      BalanceCard(
        label: isHr ? 'Total balance' : 'Net worth',
        value: formatMoney(isHr ? worth.cash : worth.total, base),
        stats: isHr
            ? const []
            : [
                ('Accounts', formatMoney(worth.cash, base)),
                ('Assets', formatMoney(worth.assets, base)),
                ('Debts', formatMoney(worth.debts, base)),
              ],
      ),
      MissingRates(worth.missing, onTap: () => openRates(context)),
      if (accounts.where((a) => !a.archived).length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: OutlinedButton.icon(
              onPressed: () => showSheet(context, const QuickEntrySheet(type: TxType.transfer)),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Transfer between accounts')),
        ),
      for (final type in AccountType.values)
        if (accounts.any((a) => a.type == type && !a.archived))
          Section('${type.label}${type == AccountType.cash ? '' : 's'}',
              children: [for (final a in accounts) if (a.type == type && !a.archived) tile(a)]),
      const SizedBox(height: 8),
      TextButton.icon(
          onPressed: () => showSheet(context, const AccountSheet()),
          icon: const Icon(Icons.add),
          label: const Text('Add account')),
      if (accounts.any((a) => a.archived))
        Section('Archived', children: [for (final a in accounts) if (a.archived) tile(a)]),
      if (!isHr)
        Section('Assets', action: 'Add', onAction: () => showSheet(context, const AssetSheet()), children: [
          if (assets.isEmpty) const EmptyHint('Gold, silver, bank certificates, investments and things you own.'),
          for (final a in assets)
            ListTile(
              title: Text(a.name),
              subtitle: Text([
                '${a.quantity % 1 == 0 ? a.quantity.toInt() : a.quantity} ${a.kind.unit}',
                if (assetGain(a) case final g?) '${formatMoney(g, a.currency, sign: true)} since bought',
              ].join(' · ')),
              trailing: RowMoney(formatMoney(assetValue(a), a.currency)),
              onTap: () => showSheet(context, AssetSheet(edit: a)),
            ),
        ]),
    ]);
  }
}

class AccountPage extends ConsumerWidget {
  const AccountPage(this.id, {super.key});
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = (ref.watch(accountsProvider).value ?? const []).where((a) => a.id == id).firstOrNull;
    if (a == null) return const Scaffold();
    final balance = ref.watch(balancesProvider).value?[id] ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text(a.name), actions: [
        IconButton(
            tooltip: 'Edit account',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final deleted = await showSheet<bool>(context, AccountSheet(edit: a));
              if (deleted == true && context.mounted) Navigator.pop(context);
            }),
      ]),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: BigMoney(formatMoney(balance, a.currency), style: Theme.of(context).textTheme.headlineMedium),
        ),
        Expanded(child: TransactionsScreen(filter: TxFilter(accountId: id))),
      ]),
    );
  }
}

class AccountSheet extends ConsumerStatefulWidget {
  const AccountSheet({super.key, this.edit});
  final Account? edit;
  @override
  ConsumerState<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<AccountSheet> {
  late final a = widget.edit;
  late final int _current = a == null ? 0 : ref.read(balancesProvider).value?[a!.id] ?? a!.openingBalance;
  late AccountType _type = a?.type ?? AccountType.bank;
  late String _currency = a?.currency ?? ref.read(settingsProvider).baseCurrency;
  late bool _credit = a?.creditLimit != null;
  late final _name = TextEditingController(text: a?.name);
  late final _balance = TextEditingController(text: a == null ? '' : moneyToInput(_current, a!.currency));
  late final _limit =
      TextEditingController(text: a?.creditLimit == null ? '' : moneyToInput(a!.creditLimit!, a!.currency));
  late final _dueDay = TextEditingController(text: a?.dueDay?.toString());
  late final _digits = TextEditingController(text: a?.cardDigits);

  @override
  void dispose() {
    for (final c in [_name, _balance, _limit, _dueDay, _digits]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final ledger = ref.read(ledgerProvider);
    final credit = _credit && _type == AccountType.card;
    final target = readMoney(_balance, _currency, allowZero: true, name: 'balance');
    final day = int.tryParse(asciiDigits(_dueDay.text));
    if (credit && _dueDay.text.isNotEmpty && (day == null || day < 1 || day > 31)) {
      throw RuleException('The due day is between 1 and 31.');
    }
    final digits = RegExp(r'\d{4}').allMatches(asciiDigits(_digits.text)).map((m) => m[0]!).join(',');
    if (digits.isEmpty && _digits.text.trim().isNotEmpty) throw RuleException('Enter the last 4 digits of each card.');
    await ref.read(dbProvider).transaction(() async {
      await ledger.saveAccount(AccountsCompanion(
        id: a == null ? const Value.absent() : Value(a!.id),
        workspaceId: Value(ref.workspaceId),
        name: Value(readText(_name, 'name')),
        type: Value(_type),
        currency: Value(_currency),
        openingBalance: a == null ? Value(target) : const Value.absent(),
        creditLimit: Value(credit ? readMoney(_limit, _currency, name: 'credit limit') : null),
        dueDay: Value(credit ? day : null),
        cardDigits: Value(digits),
        archived: const Value(false),
      ));
      if (a != null && target != _current) await ledger.correctBalance(a!, current: _current, target: target);
    });
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: a == null ? 'New account' : a!.archived ? 'Restore account' : 'Edit account',
        saveLabel: a?.archived ?? false ? 'Restore' : 'Save',
        onSave: _save,
        onDelete: a == null
            ? null
            : () async {
                if (!await confirm(context, 'Remove this account?',
                    'If it has transactions it is archived instead, and its history stays.', action: 'Remove')) {
                  return false;
                }
                final deleted = await ref.read(ledgerProvider).removeAccount(a!);
                if (context.mounted) Navigator.pop(context, deleted);
                return false;
              },
        children: [
          Wrap(spacing: 8, children: [
            for (final t in AccountType.values)
              ChoiceChip(
                  showCheckmark: false, label: Text(t.label), selected: t == _type, onSelected: (_) => setState(() => _type = t)),
          ]),
          TextInput(_name, 'Name', hint: 'CIB, Vodafone Cash, Wallet'),
          Row(children: [
            Expanded(child: MoneyField(_balance, _currency, label: 'Balance now')),
            const SizedBox(width: 8),
            SizedBox(width: 104, child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
          ]),
          if (a != null)
            Text('Changing the balance corrects it without adding a transaction.',
                style: Theme.of(context).textTheme.bodySmall),
          if (_type == AccountType.card) ...[
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Credit card'),
                subtitle: const Text('Enter what you owe as a minus balance'),
                value: _credit,
                onChanged: (v) => setState(() => _credit = v)),
            if (_credit)
              Row(spacing: 12, children: [
                Expanded(flex: 2, child: MoneyField(_limit, _currency, label: 'Credit limit')),
                Expanded(child: TextInput(_dueDay, 'Due day', keyboard: TextInputType.number)),
              ]),
          ],
          if (_type != AccountType.cash)
            TextInput(_digits, 'Card or account last 4 digits', hint: '1234, 5678', keyboard: TextInputType.text),
        ],
      );
}
