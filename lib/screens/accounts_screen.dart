import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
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
      ('In accounts'.tr(), worth.cash, colors[0]),
      for (final (i, (label, kinds)) in const [
        ('Gold & silver', {AssetKind.gold, AssetKind.silver}),
        ('Owned items', {AssetKind.item}),
        ('Certificates', {AssetKind.certificate}),
        ('Investments', {AssetKind.investment}),
      ].indexed)
        (label.tr(), sumOf([for (final a in assets) if (kinds.contains(a.kind)) (assetValue(a), a.currency)]), colors[i + 1]),
    ].where((p) => p.$2 > 0).toList();

    Widget tile(Account a) {
      final balance = balances[a.id] ?? 0;
      return ListTile(
        leading: Mark(accountEmoji[a.type]!, name: a.name),
        title: Text(a.name.tr()),
        subtitle: Text(a.archived
            ? 'Archived'.tr()
            : a.creditLimit != null
                ? (a.dueDay == null ? '{amount} available' : '{amount} available, due on day {day}')
                    .tr({'amount': formatMoney(a.creditLimit! + balance, a.currency), 'day': '${a.dueDay}'})
                : a.cardDigits.isEmpty
                    ? a.type.label
                    : a.cardDigits.split(',').map((d) => '•••• {digits}'.tr({'digits': d})).join('  ')),
        trailing: RowMoney(formatMoney(balance, a.currency)),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(a.id))),
      );
    }

    return TitledPage('Wealth'.tr(),
        action: IconButton(
            tooltip: 'Add account'.tr(),
            color: Theme.of(context).colorScheme.primary,
            onPressed: () => showSheet(context, const AccountSheet()),
            icon: const Icon(Icons.add, size: 28)),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
              Text('Net worth'.tr(), style: text.bodySmall),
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
                          textDirection: TextDirection.ltr, // As the chart below: mirrored, up would look like down.
                          size: 16, color: change < 0 ? null : context.gain),
                      Text(formatMoney(change, base, sign: true),
                          style: text.labelLarge?.copyWith(fontSize: 13, color: change < 0 ? null : context.gain)),
                    ]),
                  ),
                  Text('in accounts since {date}'.tr({'date': shortDate(line.first.$1)}), style: text.bodySmall),
                ]),
              if (worth.debts != 0)
                Text(
                    (worth.debts < 0 ? 'You owe {amount}, counted above' : 'Owed to you {amount}, counted above')
                        .tr({'amount': formatMoney(worth.debts.abs(), base)}),
                    style: text.bodySmall),
            ]),
          ),
          MissingRates(worth.missing, onTap: () => openRates(context)),
          if (line.length > 1) ...[
            const SizedBox(height: 16),
            Text('MONEY IN ACCOUNTS'.tr(), semanticsLabel: 'Money in accounts'.tr(), style: text.labelMedium),
            const SizedBox(height: 8),
            BalanceLine(line, base),
            gap,
            PillTabs<int>(
                items: {1: '1M'.tr(), 3: '3M'.tr(), 12: '1Y'.tr()}, value: _months, onChanged: (m) => setState(() => _months = m)),
          ],
          if (parts.length > 1) ...[const SizedBox(height: 20), ShareBar(parts)],
          for (final type in AccountType.values)
            if (accounts.where((a) => a.type == type && !a.archived).toList() case final group when group.isNotEmpty)
              Section(
                  switch (type) {
                    AccountType.cash => 'Cash',
                    AccountType.card => 'Cards',
                    AccountType.wallet => 'E-wallets',
                    AccountType.bank => 'Bank accounts',
                  }
                      .tr(),
                  total: formatMoney(sumOf([for (final a in group) (balances[a.id] ?? 0, a.currency)]), base),
                  children: [for (final a in group) tile(a)]),
          if (accounts.where((a) => !a.archived).length > 1) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
                onPressed: () => showSheet(context, const QuickEntrySheet(type: TxType.transfer)),
                icon: const Icon(Icons.swap_horiz),
                label: Text('Transfer between accounts'.tr())),
          ],
          Section('Assets'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const AssetSheet()), children: [
            if (assets.isEmpty) EmptyHint('Gold, silver, bank certificates, investments and things you own.'.tr()),
            for (final a in assets)
              ListTile(
                leading: Mark(assetEmoji[a.kind]!),
                title: Text(a.name),
                subtitle: Text([
                  '{n} {unit}'
                      .tr({'n': a.quantity % 1 == 0 ? a.quantity.toInt() : a.quantity, 'unit': a.kind.unit}),
                  ?gainText(a),
                  if (hasMarketPrice(a))
                    if (settings.pricedAt(a.id) case final at? when daysBetween(at, today) > 30)
                      trCount(daysBetween(at, today), 'Price is {n} day old', 'Price is {n} days old'),
                ].join(' · ')),
                trailing: RowMoney(formatMoney(assetValue(a), a.currency)),
                onTap: () => showSheet(context, AssetSheet(edit: a)),
              ),
          ]),
          if (assets.any(hasMarketPrice)) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
                onPressed: () => showSheet(context, const PricesSheet()),
                icon: const Icon(Icons.price_change_outlined),
                label: Text('Update prices'.tr())),
          ],
          Section('Zakat'.tr(), children: [
            ListTile(
              leading: const Mark(zakatLook),
              title: Text(zakat.nisab == null
                  ? 'Work out your zakat'.tr()
                  : !zakat.reached
                      ? 'Below nisab, nothing due'.tr()
                      : settings.zakatDue?.isAfter(today) ?? false
                          ? 'Zakat so far'.tr()
                          : 'Zakat due'.tr()),
              subtitle: settings.zakatDue == null ? null : Text(relativeDay(settings.zakatDue!, today)),
              trailing: zakat.reached ? RowMoney(formatMoney(zakat.due, base)) : const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ZakatPage())),
            ),
          ]),
          if (accounts.any((a) => a.archived))
            Section('Archived'.tr(), children: [for (final a in accounts) if (a.archived) tile(a)]),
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
      appBar: AppBar(title: Text(a.name.tr()), actions: [
        IconButton(
            tooltip: 'Edit account'.tr(),
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final deleted = await showSheet<bool>(context, AccountSheet(edit: a));
              if (deleted == true && context.mounted) Navigator.pop(context);
            }),
      ]),
      body: NestedScrollView(
        headerSliverBuilder: (_, _) => [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: BigMoney(formatMoney(balance, a.currency),
                  alignment: AlignmentDirectional.centerStart.resolve(Directionality.of(context)),
                  style: Theme.of(context).textTheme.headlineMedium),
            ),
          ),
          if (a.creditLimit != null)
            SliverToBoxAdapter(
                child: _CardSummary(CardStatus(
                    a, balance, ref.watch(historyProvider).value ?? const [], ref.watch(todayProvider)))),
        ],
        body: TransactionsScreen(filter: TxFilter(accountId: id)),
      ),
    );
  }
}

/// The bill of a credit card: what to pay and when, what comes next, and how
/// much of the limit is left.
class _CardSummary extends ConsumerWidget {
  const _CardSummary(this.c);
  final CardStatus c;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    String money(int v) => formatMoney(v, c.card.currency);
    Widget row(String label, String value, [String? detail]) => Row(spacing: 12, children: [
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: text.bodyMedium),
            if (detail != null) Text(detail, style: text.bodySmall),
          ])),
          RowMoney(value),
        ]);
    String? due(DateTime? date) => date == null
        ? null
        : daysBetween(today, date) >= 7
            ? 'Due {date}'.tr({'date': shortDate(date)})
            : '{day}, {date}'.tr({'day': relativeDay(date, today), 'date': shortDate(date)});

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
            if (c.closed case final closed?) ...[
              row('Left to pay on the {date} statement'.tr({'date': shortDate(closed)}), money(c.statementLeft),
                  c.statementLeft > 0
                      ? due(c.dueDate)
                      : c.statement > 0
                          ? 'Paid in full'.tr()
                          : 'Nothing to pay'.tr()),
              if (c.minimumLeft case final least? when c.statementLeft > 0) row('Minimum left to pay'.tr(), money(least)),
              row('Spent since then'.tr(), money(c.nextStatement),
                  c.nextDueDate == null ? null : 'Due {date}'.tr({'date': shortDate(c.nextDueDate!)})),
            ] else if (c.card.dueDay != null)
              Text('Add the statement day in Edit account to see what each bill is.'.tr(), style: text.bodySmall),
            LinearProgressIndicator(
                value: c.used.clamp(0, 1),
                minHeight: 8,
                color: c.used > 1 ? scheme.error : null,
                backgroundColor: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(4)),
            Text(c.available < 0
                ? 'Over the limit by {amount}'.tr({'amount': money(-c.available)})
                : '{amount} available, {percent}% of the limit used'
                    .tr({'amount': money(c.available), 'percent': (c.used * 100).round()})),
            if (c.owed > 0)
              FilledButton(onPressed: () => showSheet(context, PayCardSheet(c)), child: Text('Pay the bill'.tr())),
          ]),
        ),
      ),
    );
  }
}

/// A transfer to a credit card, filled with what the bill says.
class PayCardSheet extends ConsumerStatefulWidget {
  const PayCardSheet(this.status, {super.key});
  final CardStatus status;
  @override
  ConsumerState<PayCardSheet> createState() => _PayCardSheetState();
}

class _PayCardSheetState extends ConsumerState<PayCardSheet> {
  late final _card = widget.status.card;
  late final Map<int, String> _choices = {
    if (widget.status.statementLeft > 0) widget.status.statementLeft: 'Statement'.tr(),
    if (widget.status.minimumLeft case final least? when least > 0 && least < widget.status.statementLeft)
      least: 'Minimum'.tr(),
    if (widget.status.owed != widget.status.statementLeft) widget.status.owed: 'Everything'.tr(),
  };
  late int _choice = _choices.keys.first;
  late final _amount = TextEditingController(text: moneyToInput(_choice, _card.currency));
  late final _from = [
    for (final a in ref.read(accountsProvider).value ?? const <Account>[])
      if (!a.archived && a.creditLimit == null) a,
  ];
  late int? _account = _from.firstOrNull?.id;
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Pay {name}'.tr({'name': _card.name.tr()}),
        saveLabel: 'Record payment'.tr(),
        onSave: () async {
          final from = _from.where((a) => a.id == _account).firstOrNull ?? (throw RuleException('Choose an account.'.tr()));
          await ref.read(ledgerProvider).saveTxn(
              workspaceId: ref.workspaceId,
              type: TxType.transfer,
              amount: readMoney(_amount, _card.currency),
              currency: _card.currency,
              account: from,
              toAccount: _card,
              date: _date,
              rates: ref.read(ratesProvider));
        },
        children: [
          if (_choices.length > 1)
            PillTabs<int>(
                items: _choices,
                value: _choice,
                onChanged: (v) => setState(() {
                      _choice = v;
                      _amount.text = moneyToInput(v, _card.currency);
                    })),
          MoneyField(_amount, _card.currency),
          Picker<int?>(
              label: 'Paid from'.tr(),
              value: _account,
              items: {...accountItems(_from)},
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          Text('Saved as a transfer, because the purchases already count as spending.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        ],
      );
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
  late final _statementDay = TextEditingController(text: a?.statementDay?.toString());
  late final _minPercent = TextEditingController(text: a?.minPercent?.toString());
  late final _digits = TextEditingController(text: a?.cardDigits);

  @override
  void dispose() {
    for (final c in [_name, _balance, _limit, _dueDay, _statementDay, _minPercent, _digits]) {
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
      throw RuleException('The due day is between 1 and 31.'.tr());
    }
    int? number(TextEditingController c, int max, String error) {
      if (!credit || c.text.trim().isEmpty) return null;
      final n = int.tryParse(asciiDigits(c.text.trim()));
      return n == null || n < 1 || n > max ? throw RuleException(error.tr()) : n;
    }

    final statementDay = number(_statementDay, 31, 'The statement day is between 1 and 31.');
    final minPercent = number(_minPercent, 100, 'The minimum is between 1 and 100 percent.');
    if (statementDay != null && day == null) throw RuleException('Enter the due day too.'.tr());
    final digits = RegExp(r'\d{4}').allMatches(asciiDigits(_digits.text)).map((m) => m[0]!).join(',');
    if (digits.isEmpty && _digits.text.trim().isNotEmpty) throw RuleException('Enter the last 4 digits of each card.'.tr());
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
        statementDay: Value(statementDay),
        minPercent: Value(minPercent),
        cardDigits: Value(digits),
        archived: const Value(false),
      ));
      if (a != null && target != _current) await ledger.correctBalance(a!, current: _current, target: target);
    });
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: a == null ? 'New account'.tr() : a!.archived ? 'Restore account'.tr() : 'Edit account'.tr(),
        saveLabel: a?.archived ?? false ? 'Restore'.tr() : 'Save'.tr(),
        onSave: _save,
        onDelete: a == null
            ? null
            : () async {
                if (!await confirm(context, 'Remove this account?'.tr(),
                    'If it has transactions or repeats it is archived instead, and its history stays.'.tr(), action: 'Remove'.tr())) {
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
          TextInput(_name, 'Name'.tr(), hint: 'CIB, Vodafone Cash, Wallet'.tr()),
          Row(children: [
            Expanded(child: MoneyField(_balance, _currency, label: 'Balance now'.tr())),
            const SizedBox(width: 8),
            SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
          ]),
          if (a != null)
            Text('Changing the balance corrects it without adding a transaction.'.tr(),
                style: Theme.of(context).textTheme.bodySmall),
          if (_type == AccountType.card) ...[
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Credit card'.tr()),
                subtitle: Text('Enter what you owe as a minus balance'.tr()),
                value: _credit,
                onChanged: (v) => setState(() => _credit = v)),
            if (_credit) ...[
              Row(spacing: 12, children: [
                Expanded(flex: 2, child: MoneyField(_limit, _currency, label: 'Credit limit'.tr())),
                Expanded(child: TextInput(_dueDay, 'Due day'.tr(), keyboard: TextInputType.number)),
              ]),
              Row(spacing: 12, children: [
                Expanded(
                    child: TextInput(_statementDay, 'Statement day'.tr(), hint: '25', keyboard: TextInputType.number)),
                Expanded(child: TextInput(_minPercent, 'Minimum %'.tr(), hint: '5', keyboard: TextInputType.number)),
              ]),
              Text('The statement day is when the bank closes the bill. Spending after it goes on the next bill.'.tr(),
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
          if (_type != AccountType.cash)
            TextInput(_digits, 'Card or account last 4 digits'.tr(), hint: '1234, 5678', keyboard: TextInputType.text),
        ],
      );
}
