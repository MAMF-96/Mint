import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'plan_sheets.dart';
import 'quick_entry_sheet.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';
import 'zakat_page.dart';

class AccountsScreen extends ConsumerStatefulWidget {
  const AccountsScreen({super.key});
  @override
  ConsumerState<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends ConsumerState<AccountsScreen> {
  int _months = 12;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final base = settings.baseCurrency;
    final zakat = ref.watch(zakatProvider);
    final rates = ref.watch(ratesProvider);
    final today = ref.watch(todayProvider);
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final balances = ref.watch(balancesProvider).value ?? const {};
    final assets = ref.watch(assetsProvider).value ?? const <Asset>[];
    final worth = ref.watch(netWorthProvider);
    final text = Theme.of(context).textTheme;

    final loaded = ref.watch(currentPeriodProvider).shift(-11).start;
    final wanted = addMonths(today, -_months);
    final line = balanceHistory(
      accounts: accounts,
      balances: balances,
      txns: ref.watch(historyProvider).value ?? const [],
      rates: rates,
      from: wanted.isBefore(loaded) ? loaded : wanted,
      today: today,
    );
    final change = line.isEmpty ? 0 : line.last.$2 - line.first.$2;
    int sumOf(Iterable<(int, String)> amounts) => sumInBase(amounts, rates).total;
    final colors = context.series;
    final parts = [
      ('In accounts', worth.cash, colors[0]),
      for (final (i, (label, kinds)) in const [
        ('Gold & silver', {AssetKind.gold, AssetKind.silver}),
        ('Owned items', {AssetKind.item}),
        ('Certificates', {AssetKind.certificate}),
        ('Investments', {AssetKind.investment}),
      ].indexed)
        (label, sumOf([for (final a in assets) if (kinds.contains(a.kind)) (assetValue(a), a.currency)]), colors[i + 1]),
    ].where((p) => p.$2 > 0).toList();

    Widget tile(Account a) {
      final balance = balances[a.id] ?? 0;
      return ListTile(
        leading: Mark(accountEmoji[a.type]!),
        title: Text(a.name),
        subtitle: Text(a.archived
            ? 'Archived'
            : a.creditLimit != null
                ? '${formatMoney(a.creditLimit! + balance, a.currency)} available'
                    '${a.dueDay == null ? '' : ', due on day ${a.dueDay}'}'
                : a.cardDigits.isEmpty
                    ? a.type.label
                    : a.cardDigits.split(',').map((d) => '•••• $d').join('  ')),
        trailing: RowMoney(formatMoney(balance, a.currency)),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(a.id))),
      );
    }

    return TitledPage('Wealth',
        action: IconButton(
            tooltip: 'Add account',
            color: Theme.of(context).colorScheme.primary,
            onPressed: () => showSheet(context, const AccountSheet()),
            icon: const Icon(Icons.add, size: 28)),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
              Text('Net worth', style: text.bodySmall),
              BigMoney(formatMoney(worth.total, base), style: text.displaySmall),
              if (line.length > 1)
                Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: ShapeDecoration(
                        color: change < 0
                            ? Theme.of(context).colorScheme.surfaceContainerHighest
                            : context.gain.withValues(alpha: 0.12),
                        shape: const StadiumBorder()),
                    child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                      Icon(change < 0 ? Icons.trending_down : Icons.trending_up,
                          size: 16, color: change < 0 ? null : context.gain),
                      Text(formatMoney(change, base, sign: true),
                          style: text.labelLarge?.copyWith(fontSize: 13, color: change < 0 ? null : context.gain)),
                    ]),
                  ),
                  Text('in accounts since ${shortDate(line.first.$1)}', style: text.bodySmall),
                ]),
              if (worth.debts != 0)
                Text('${worth.debts < 0 ? 'You owe' : 'Owed to you'} ${formatMoney(worth.debts.abs(), base)}, counted above',
                    style: text.bodySmall),
            ]),
          ),
          MissingRates(worth.missing, onTap: () => openRates(context)),
          if (line.length > 1) ...[
            const SizedBox(height: 16),
            Text('MONEY IN ACCOUNTS', semanticsLabel: 'Money in accounts', style: text.labelMedium),
            const SizedBox(height: 8),
            BalanceLine(line, base),
            gap,
            PillTabs<int>(
                items: const {1: '1M', 3: '3M', 12: '1Y'}, value: _months, onChanged: (m) => setState(() => _months = m)),
          ],
          if (parts.length > 1) ...[const SizedBox(height: 20), ShareBar(parts)],
          for (final type in AccountType.values)
            if (accounts.where((a) => a.type == type && !a.archived).toList() case final group when group.isNotEmpty)
              Section('${type.label}${type == AccountType.cash ? '' : 's'}',
                  total: formatMoney(sumOf([for (final a in group) (balances[a.id] ?? 0, a.currency)]), base),
                  children: [for (final a in group) tile(a)]),
          if (accounts.where((a) => !a.archived).length > 1) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
                onPressed: () => showSheet(context, const QuickEntrySheet(type: TxType.transfer)),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Transfer between accounts')),
          ],
          Section('Assets', action: 'Add', onAction: () => showSheet(context, const AssetSheet()), children: [
            if (assets.isEmpty) const EmptyHint('Gold, silver, bank certificates, investments and things you own.'),
            for (final a in assets)
              ListTile(
                leading: Mark(assetEmoji[a.kind]!),
                title: Text(a.name),
                subtitle: Text([
                  '${a.quantity % 1 == 0 ? a.quantity.toInt() : a.quantity} ${a.kind.unit}',
                  if (assetGain(a) case final g?) '${formatMoney(g, a.currency, sign: true)} since bought',
                ].join(' · ')),
                trailing: RowMoney(formatMoney(assetValue(a), a.currency)),
                onTap: () => showSheet(context, AssetSheet(edit: a)),
              ),
          ]),
          Section('Zakat', children: [
            ListTile(
              leading: const Mark(zakatLook),
              title: Text(zakat.nisab == null
                  ? 'Work out your zakat'
                  : !zakat.reached
                      ? 'Below nisab, nothing due'
                      : settings.zakatDue?.isAfter(today) ?? false
                          ? 'Zakat so far'
                          : 'Zakat due'),
              subtitle: settings.zakatDue == null ? null : Text(relativeDay(settings.zakatDue!, today)),
              trailing: zakat.reached ? RowMoney(formatMoney(zakat.due, base)) : const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ZakatPage())),
            ),
          ]),
          if (accounts.any((a) => a.archived))
            Section('Archived', children: [for (final a in accounts) if (a.archived) tile(a)]),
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
                    'If it has transactions or repeats it is archived instead, and its history stays.', action: 'Remove')) {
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
            SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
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
