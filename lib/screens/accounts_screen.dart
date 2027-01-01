import 'dart:async';
import 'dart:math';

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
import '../services/capture.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/logo_field.dart';
import '../widgets/outcome.dart';
import '../widgets/theme.dart';
import 'add_menu.dart';
import 'dashboard_screen.dart';
import 'home_shell.dart';
import 'plan_sheets.dart';
import 'subscription_sheet.dart';
import 'asset_sheets.dart';
import 'quick_entry_sheet.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';
import 'warranty_sheet.dart';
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
    final view = ref.watch(tabViewProvider('Wealth'));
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
    final debts = ref.watch(debtsProvider);
    // Ended ones go last.
    final all = ref.watch(warrantiesProvider).value ?? const <Warranty>[];
    final warranties = [...all.where((w) => !w.expires.isBefore(today)), ...all.where((w) => w.expires.isBefore(today))];
    final skip = settings.worthSkip;
    final counted = [for (final p in WorthPart.values) if (!skip.contains(p)) p.label];

    Widget tile(Account a) {
      final balance = balances[a.id] ?? 0;
      return ListTile(
        leading: Mark(accountEmoji[a.type]!, name: a.name),
        title: Text(a.name.tr()),
        subtitle: Text(a.archived
            ? 'Archived'.tr()
            : a.excluded
            ? 'Not in totals'.tr()
            : a.creditLimit != null
                ? (a.dueDay == null ? '{amount} available' : '{amount} available, due on day {day}')
                    .tr({'amount': formatMoney(a.creditLimit! + balance - heldOn(a, debts, rates), a.currency), 'day': '${a.dueDay}'})
                : a.cardDigits.isEmpty
                    ? a.type.label
                    : a.cardDigits.split(',').map((d) => '•••• {digits}'.tr({'digits': d})).join('  ')),
        trailing: RowMoney(formatMoney(balance, a.currency)),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(a.id))),
      );
    }

    return TitledPage('Wealth'.tr(),
        action: FilledButton.tonalIcon(
            onPressed: () => showAddMenu(context, tab: view == 2 ? AddTab.own : AddTab.accounts),
            icon: const Icon(Icons.add), label: Text('Add'.tr())),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
              Text('Net worth'.tr(), style: text.bodySmall),
              BigMoney(formatMoney(worth.total, base), style: text.displaySmall),
              if (skip.isNotEmpty)
                Text('Only: {list}'.tr({'list': counted.isEmpty ? 'None'.tr() : counted.join(useArabic ? '، ' : ', ')}),
                    style: text.bodySmall),
              Text('{amount} of it is money you can use now'.tr({'amount': formatMoney(worth.parts[WorthPart.money]!, base)}),
                  style: text.bodyMedium),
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
                      Flexible(
                          child: BigMoney(formatMoney(change, base, sign: true),
                              style: text.labelLarge?.copyWith(fontSize: 13, color: change < 0 ? null : context.gain))),
                    ]),
                  ),
                  Text('in accounts since {date}'.tr({'date': shortDate(line.first.$1)}), style: text.bodySmall),
                ]),
            ]),
          ),
          MissingRates(worth.missing, onTap: () => openRates(context)),
          const StaleValues(),
          gap,
          PillTabs<int>(
              items: {0: 'Overview'.tr(), 1: 'Accounts'.tr(), 2: 'What you own'.tr()},
              value: view,
              onChanged: (v) => ref.read(tabViewProvider('Wealth').notifier).show(v)),
          if (view == 0) ...[
            const SizedBox(height: 16),
            _WorthOverview(worth.has, worth.owes, base),
            if (line.length > 1) ...[
              const SizedBox(height: 16),
              Text('MONEY IN ACCOUNTS'.tr(), semanticsLabel: 'Money in accounts'.tr(), style: text.labelMedium),
              const SizedBox(height: 8),
              BalanceLine(line, base),
              gap,
              PillTabs<int>(
                  items: {1: '1M'.tr(), 3: '3M'.tr(), 12: '1Y'.tr()}, value: _months, onChanged: (m) => setState(() => _months = m)),
            ],
          ] else if (view == 1) ...[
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
                    total: formatMoney(sumOf([for (final a in group) if (isCounted(a)) (balances[a.id] ?? 0, a.currency)]), base),
                    children: [for (final a in group) tile(a)]),
            if (accounts.where((a) => !a.archived).length > 1) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                  onPressed: () => showSheet(context, const QuickEntrySheet(type: TxType.transfer)),
                  icon: const Icon(Icons.swap_horiz),
                  label: Text('Transfer between accounts'.tr())),
            ],
            if (accounts.any((a) => a.archived))
              Section('Archived'.tr(), children: [for (final a in accounts) if (a.archived) tile(a)]),
          ] else ...[
            for (final part in const [WorthPart.savings, WorthPart.property])
              Section(part.label,
                  action: 'Add'.tr(),
                  total: worth.parts[part] == 0 ? null : formatMoney(worth.parts[part]!, base),
                  onAction: () => showSheet(context,
                      AssetSheet(kind: part == WorthPart.savings ? AssetKind.certificate : AssetKind.property)),
                  children: [
                    if (!assets.any((a) => a.kind.part == part))
                      EmptyHint((part == WorthPart.savings
                              ? 'Bank certificates, gold, silver and investments.'
                              : 'Your home, land, car, business and other things you own.')
                          .tr()),
                    // What was sold or ended goes last.
                    for (final gone in const [false, true])
                      for (final a in assets)
                        if (a.kind.part == part && (a.quantity == 0) == gone) _AssetTile(a),
                  ]),
            if (assets.any(hasTypedValue)) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                  onPressed: () => showSheet(context, const PricesSheet()),
                  icon: const Icon(Icons.price_change_outlined),
                  label: Text('Update prices'.tr())),
            ],
            Section('Warranties'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const WarrantySheet()), children: [
              if (warranties.isEmpty) EmptyHint('Keep the receipt photo here and know before the warranty ends.'.tr()),
              for (final w in warranties)
                ListTile(
                  leading: const Mark(warrantyLook),
                  title: Text(w.name),
                  subtitle: Text((w.expires.isBefore(today) ? 'Ended {date}' : 'Until {date}').tr({'date': shortDate(w.expires)})),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openWarranty(context, ref, w),
                ),
            ]),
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
          ],
        ]);
  }
}

/// What the user has beside what they owe, line by line.
class _WorthOverview extends ConsumerWidget {
  const _WorthOverview(this.has, this.owes, this.base);
  final Map<WorthLine, int> has, owes;
  final String base;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme, scheme = Theme.of(context).colorScheme;
    int sum(Map<WorthLine, int> lines) => lines.values.fold(0, (a, b) => a + b);
    final assets = sum(has), debts = sum(owes);
    final skips = ref.watch(settingsProvider).worthSkip.isNotEmpty;
    void open(WorthLine line) => switch (line) {
          WorthLine.accounts || WorthLine.overdrawn || WorthLine.cards => ref.read(tabViewProvider('Wealth').notifier).show(1),
          WorthLine.savings || WorthLine.property => ref.read(tabViewProvider('Wealth').notifier).show(2),
          WorthLine.lent || WorthLine.loans || WorthLine.circles => HomeShell.open(context, 'Plan', view: 2),
        };
    Widget side(String title, int total, Color color) => Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                Row(spacing: 6, children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                  Expanded(child: Text(title, style: text.bodySmall)),
                ]),
                BigMoney(formatMoney(total, base), style: text.titleLarge),
              ]),
            ),
          ),
        );
    Widget lines(String title, Map<WorthLine, int> of, String empty) => Section(title, children: [
          if (sum(of) == 0) EmptyHint(skips ? 'Nothing counted here.'.tr() : empty),
          for (final MapEntry(key: line, value: amount) in of.entries)
            if (amount != 0)
              ListTile(title: Text(line.label), trailing: RowMoney(formatMoney(amount, base)), onTap: () => open(line)),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
          side('Assets'.tr(), assets, context.gain),
          side('Debts'.tr(), debts, scheme.error),
        ]),
      ),
      if (assets > 0 || debts > 0) ...[
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 2, children: [
                if (assets > 0) Expanded(flex: _share(assets, debts), child: ColoredBox(color: context.gain)),
                if (debts > 0) Expanded(flex: _share(debts, assets), child: ColoredBox(color: scheme.error)),
              ]),
            ),
          ),
        ),
      ],
      lines('What you have'.tr(), has, 'Accounts, savings and what you own show here.'.tr()),
      lines('What you owe'.tr(), owes, 'No debts. Card bills, loans and installments show here.'.tr()),
      TextButton.icon(
          onPressed: () => showSheet(context, const _WorthPartsSheet()),
          icon: const Icon(Icons.tune, size: 18),
          label: Text('Choose what counts'.tr())),
    ]);
  }

  /// [part] of both, in thousandths and never nothing.
  static int _share(int part, int rest) => max(1, (part / (part + rest) * 1000).round());
}

/// Leaves parts out of the net worth.
class _WorthPartsSheet extends ConsumerWidget {
  const _WorthPartsSheet();

  static const _about = {
    WorthPart.money: 'In your accounts, less what cards are owed',
    WorthPart.savings: 'Certificates, gold, silver and investments',
    WorthPart.property: 'Homes, cars and other things you own',
    WorthPart.debts: "Loans, installments and gam'eyas",
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skip = ref.watch(settingsProvider).worthSkip;
    final worth = ref.watch(netWorthProvider), base = ref.watch(settingsProvider).baseCurrency;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
          Text('Choose what counts'.tr(), style: text.headlineSmall),
          Text('Turn a part off to leave it out of the total.'.tr()),
          Card(
            child: Column(children: divided([
              for (final MapEntry(key: part, value: amount) in worth.parts.entries)
                SwitchListTile(
                  title: Text(part.label),
                  subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(formatMoney(amount, base), style: text.titleSmall),
                    Text(_about[part]!.tr()),
                  ]),
                  value: !skip.contains(part),
                  onChanged: (on) => ref.read(dbProvider).settingsDao.put(
                      'worthSkip', (on ? skip.difference({part}) : {...skip, part}).map((p) => p.name).join(',')),
                ),
            ])),
          ),
        ]),
      ),
    );
  }
}

class _AssetTile extends ConsumerWidget {
  const _AssetTile(this.a);
  final Asset a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final interest = certificatePayout(a);
    final certificate = a.kind == AssetKind.certificate;
    return ListTile(
      leading: Mark(assetEmoji[a.kind]!, name: const {AssetKind.gold, AssetKind.silver}.contains(a.kind) ? '' : a.name),
      title: Text(a.name),
      subtitle: Text([
        if (a.quantity == 0)
          (certificate ? 'Ended' : 'Sold').tr()
        else ...[
          if (a.kind.isSingle)
            if (!certificate) a.kind.label
          else
            '{n} {unit}'.tr({'n': a.quantity % 1 == 0 ? a.quantity.toInt() : a.quantity, 'unit': a.kind.unit}),
          if (interest > 0)
            '{amount} every {period}'.tr({'amount': formatMoney(interest, a.currency), 'period': a.payout!.unit}),
          if (isMatured(a, today))
            'Ended. Tap to say where the money went'.tr()
          else if (a.maturity != null)
            'until {date}'.tr({'date': shortDate(a.maturity!)}),
          if (!certificate) ?gainText(a),
          if (hasMarketPrice(a))
            if (ref.watch(settingsProvider).pricedAt(a.id) case final at? when daysBetween(at, today) > 30)
              trCount(daysBetween(at, today), 'Price is {n} day old', 'Price is {n} days old'),
        ],
      ].join(' · ')),
      trailing: RowMoney(formatMoney(assetValue(a), a.currency)),
      onTap: () => openAsset(context, ref, a),
    );
  }
}

/// Turns an account that is really a flat, a car or a fund into something owned.
class _ToAssetSheet extends ConsumerStatefulWidget {
  const _ToAssetSheet(this.account, this.onMoved);
  final Account account;
  final VoidCallback onMoved;
  @override
  ConsumerState<_ToAssetSheet> createState() => _ToAssetSheetState();
}

class _ToAssetSheetState extends ConsumerState<_ToAssetSheet> {
  AssetKind _kind = AssetKind.property;

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'What is {name}?'.tr({'name': widget.account.name.tr()}),
        saveLabel: 'Move',
        onSave: () async {
          await ref.read(planningProvider).accountToAsset(widget.account, _kind, now: DateTime.now());
          widget.onMoved();
        },
        children: [
          Text('It moves from your accounts to what you own, worth its balance now. It then no longer counts as money you can spend. Its transactions stay in the list. This cannot be undone.'
              .tr()),
          Wrap(spacing: 8, children: [
            for (final k in AssetKind.values)
              if (k != AssetKind.gold && k != AssetKind.silver)
                ChoiceChip(
                    showCheckmark: false, label: Text(k.label), selected: k == _kind, onSelected: (_) => setState(() => _kind = k)),
          ]),
        ],
      );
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
                    a, balance, ref.watch(historyProvider).value ?? const [], ref.watch(todayProvider),
                    held: heldOn(a, ref.watch(debtsProvider), ref.watch(ratesProvider))))),
        ],
        // A tall card summary leaves the list almost no height until it is scrolled away.
        body: LayoutBuilder(
          builder: (_, box) => ClipRect(
            child: OverflowBox(
                alignment: Alignment.topCenter,
                maxHeight: max(box.maxHeight, 320),
                child: TransactionsScreen(filter: TxFilter(accountId: id))),
          ),
        ),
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
            if (c.available > (c.card.creditLimit ?? 0))
              Text('This is more than the limit. If it is wrong, tap Edit and write what is left to spend.'.tr(),
                  style: Theme.of(context).textTheme.bodySmall),
            if (c.held > 0) row('Installments still to come'.tr(), money(c.held), 'Held out of your limit'.tr()),
            if (c.closed != null)
              TextButton(
                  onPressed: () => showSheet<void>(context, _BillSheet(c)),
                  child: Text((c.statementTold ? 'Bill amount from the bank. Change' : 'The bank says another bill amount?').tr())),
            if (c.owed > 0 || c.statementLeft > 0)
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
    if (widget.status.owed != widget.status.statementLeft && widget.status.owed > 0) widget.status.owed: 'Everything'.tr(),
  };
  late int _choice = _choices.keys.first;
  late final _amount = TextEditingController(text: moneyToInput(_choice, _card.currency));
  late final _from = [
    for (final a in ref.read(accountsProvider).value ?? const <Account>[])
      if (!a.archived && a.creditLimit == null) a,
  ];
  late int? _account = switch (ref.read(settingsProvider).payFrom(_card.id)) {
    final last when _from.any((a) => a.id == last) => last,
    _ => _from.firstOrNull?.id,
  };
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Pay {name}'.tr({'name': _card.name.tr()}),
        outcome: Outcome(changes: [
          if (parseMoney(_amount.text, _card.currency) case final amount? when amount > 0) ...[
            balanceChange(ref, _from.where((a) => a.id == _account).firstOrNull, -amount, _card.currency),
            balanceChange(ref, _card, amount, _card.currency),
          ],
        ]),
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
          await ref.read(dbProvider).settingsDao.put('payFrom.${_card.id}', '${from.id}');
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
          MoneyField(_amount, _card.currency, onChanged: (_) => setState(() {})),
          AccountField(
              label: 'Paid from'.tr(),
              accounts: _from,
              // Only accounts that can pay this card are here.
              mayAdd: false,
              selected: _account,
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          Text('Saved as a transfer, because the purchases already count as spending.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        ],
      );
}

/// What the bank says the last bill is, for when Mint is missing something.
class _BillSheet extends ConsumerStatefulWidget {
  const _BillSheet(this.status);
  final CardStatus status;
  @override
  ConsumerState<_BillSheet> createState() => _BillSheetState();
}

class _BillSheetState extends ConsumerState<_BillSheet> {
  late final _card = widget.status.card;
  late final _amount = TextEditingController(text: moneyToInput(widget.status.statement, _card.currency));

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _set(int? bill) => ref.read(ledgerProvider).saveAccount(AccountsCompanion(
      id: Value(_card.id), billAmount: Value(bill), billClosed: Value(bill == null ? null : widget.status.closed)));

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Bill of {date}'.tr({'date': shortDate(widget.status.closed!)}),
        onSave: () => _set(readMoney(_amount, _card.currency, allowZero: true)),
        children: [
          MoneyField(_amount, _card.currency, label: 'Bill amount from the bank'.tr(), autofocus: true),
          Text('The whole bill, before anything you paid of it. It holds until the next bill. What the card owes does not change.'
              .tr(), style: Theme.of(context).textTheme.bodySmall),
          if (widget.status.statementTold)
            OutlinedButton(
                onPressed: () async {
                  await _set(null);
                  if (context.mounted) Navigator.pop(context);
                },
                child: Text('Let Mint work it out'.tr())),
        ],
      );
}

class AccountSheet extends ConsumerStatefulWidget {
  const AccountSheet({super.key, this.edit, this.digits = '', this.type = AccountType.bank, this.name = '', this.credit = false, this.onAdded});

  /// Told of the new account, for the form it was made from.
  final ValueChanged<int>? onAdded;

  /// Filled in for a new account.
  final String digits, name;
  final AccountType type;
  final bool credit;
  final Account? edit;
  @override
  ConsumerState<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<AccountSheet> {
  late final a = widget.edit;
  late final int _current = a == null ? 0 : ref.read(balancesProvider).value?[a!.id] ?? a!.openingBalance;
  late AccountType _type = a?.type ?? widget.type;
  late String _currency = a?.currency ?? ref.read(settingsProvider).baseCurrency;
  late bool _credit = a == null ? widget.credit : a!.creditLimit != null;
  late final _name = TextEditingController(text: a?.name ?? widget.name);

  /// A credit card shows what is owed, or what is left to spend, instead of a balance below zero.
  bool get _owing => _credit && _type == AccountType.card;
  late bool _byAvailable = _owing && _current > 0;
  late bool _excluded = a?.excluded ?? false, _first = a?.isDefault ?? false;
  late final int _held = a == null ? 0 : heldOn(a!, ref.read(debtsProvider), ref.read(ratesProvider));
  late final _balance =
      TextEditingController(text: a == null ? '' : moneyToInput(!_owing ? _current : _byAvailable ? _current + a!.creditLimit! - _held : -_current, a!.currency));
  final _bill = TextEditingController();

  /// Changes what the balance field means and keeps its amount true.
  void _rephrase(VoidCallback change) => setState(() {
        final target = _target(), owing = _owing;
        change();
        // Money on a credit card is what the bank still lends, not what it owes.
        if (_owing && !owing && target != null && target > 0) {
          _byAvailable = true;
          _kept = null;
        } else {
          _write(target);
        }
      });

  /// The balance that the field was filled in from, until it is typed over. A
  /// new limit then moves what is left to spend, not what is owed.
  late int? _kept = _byAvailable ? _current : null;
  void _write(int? target) {
        if (target == null || _balance.text.trim().isEmpty) return;
        _kept = target;
        final v = !_owing ? target : !_byAvailable ? -target : target + (parseMoney(_limit.text, _currency) ?? 0) - _held;
        _balance.text = moneyToInput(v, _currency);
  }

  /// The balance the field stands for, or null when it is not a number.
  int? _target() {
    if (_kept != null) return _kept;
    final text = _balance.text.trim();
    final v = text.isEmpty ? (_owing && _byAvailable ? null : 0) : parseMoney(text, _currency);
    if (v == null || !_owing) return v;
    return _byAvailable ? v + _held - (parseMoney(_limit.text, _currency) ?? 0) : -v;
  }
  late final _limit =
      TextEditingController(text: a?.creditLimit == null ? '' : moneyToInput(a!.creditLimit!, a!.currency));
  late final _dueDay = TextEditingController(text: a?.dueDay?.toString());
  late final _statementDay = TextEditingController(text: a?.statementDay?.toString());
  late final _minPercent = TextEditingController(text: a?.minPercent?.toString());
  late final _rate = TextEditingController(text: a?.rate == null ? '' : unitCount(a!.rate!));
  late final _digits = TextEditingController(text: a?.cardDigits ?? widget.digits);

  @override
  void dispose() {
    for (final c in [_name, _balance, _bill, _limit, _dueDay, _statementDay, _minPercent, _rate, _digits]) {
      c.dispose();
    }
    super.dispose();
  }

  Outcome _outcome() {
    final target = _target(), limit = parseMoney(_limit.text, _currency) ?? 0;
    if (target == null) return const Outcome();
    final base = ref.watch(settingsProvider).baseCurrency, money = ref.watch(netWorthProvider).money;
    final adds = ref.watch(ratesProvider).convert(target, _currency, base);
    String show(int v) => formatMoney(_owing ? -v : v, _currency);
    return Outcome(changes: [
      // A credit card is counted apart from the money.
      if (a == null && !_excluded && adds != null && adds != 0 && !_owing && !(_type == AccountType.card && target < 0))
        (name: 'All accounts'.tr(), before: formatMoney(money, base), after: formatMoney(money + adds, base)),
      if (a != null && target != _current)
        (name: _owing ? 'What you owe'.tr() : 'Balance'.tr(), before: show(_current), after: show(target)),
    ], lines: [
      if (_owing && limit > 0)
        '{left} left to spend of {limit}.'
            .tr({'left': formatMoney(limit + target - _held, _currency), 'limit': formatMoney(limit, _currency)}),
    ]);
  }

  Future<void> _save() async {
    final ledger = ref.read(ledgerProvider);
    final credit = _credit && _type == AccountType.card;
    final target = _target() ?? (throw RuleException('Enter a valid balance.'.tr()));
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
    final rate = credit && _rate.text.trim().isNotEmpty ? double.tryParse(plainNumber(_rate.text)) ?? -1 : null;
    if (rate != null && (rate < 0 || rate > 100)) {
      throw RuleException('The interest is between 0 and 100 percent a year.'.tr());
    }
    if (statementDay != null && day == null) throw RuleException('Enter the due day too.'.tr());
    final digits = lastFours(_digits.text)?.join(',');
    if (digits == null || digits.isEmpty && _digits.text.trim().isNotEmpty) throw RuleException('Enter the last 4 digits of each card.'.tr());
    final bill = a == null && statementDay != null && _bill.text.trim().isNotEmpty
        ? readMoney(_bill, _currency, allowZero: true)
        : null;
    int? created;
    await ref.read(dbProvider).transaction(() async {
      final id = await ledger.saveAccount(AccountsCompanion(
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
        rate: Value(rate),
        cardDigits: Value(digits),
        archived: const Value(false),
        excluded: Value(_excluded),
        isDefault: Value(_first),
        billAmount: a == null ? Value(bill) : const Value.absent(),
        billClosed: bill == null ? const Value.absent() : Value(lastClosing(statementDay!, ref.read(todayProvider))),
      ));
      // Home turns to the new account, so its balance is the next thing seen.
      if (a == null) created = id;
      if (a != null && target != _current) await ledger.correctBalance(a!, current: _current, target: target);
    });
    if (created == null) return;
    _created = created;
    if (widget.onAdded case final added?) {
      // The form shows its name from the list, so that has it first.
      final listed = Completer<void>();
      final wait = ref.listenManual(accountsProvider, (_, now) {
        if (!listed.isCompleted && (now.value ?? const []).any((x) => x.id == created)) listed.complete();
      }, fireImmediately: true);
      await listed.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      wait.close();
      added(created!);
    } else if (widget.digits.isEmpty) {
      ref.read(homeAccountIdProvider.notifier).select(created);
    }
  }

  int? _created;

  /// What usually comes with an account like this one.
  Widget? _next() {
    final id = _created, name = _name.text.trim();
    if (id == null || widget.onAdded != null || widget.digits.isNotEmpty || _type == AccountType.cash) return null;
    final bill = (const ('🧾', Color(0xFF06B6D4)), 'A bill paid from it', 'Rent, electricity, internet',
        QuickEntrySheet(type: TxType.expense, repeat: Frequency.monthly, account: id));
    return NextSheet(name, [
      if (_owing) ...[
        (const ('📅', Color(0xFF6366F1)), 'Installments on this card', 'What you pay back in parts', DebtSheet(installment: true, card: id)),
        (const ('📺', Color(0xFF8B5CF6)), 'A subscription paid with it', 'Paid again and again until you stop it', SubscriptionSheet(account: id)),
      ] else ...[
        (const ('💰', Color(0xFF10B981)), 'Salary or income that comes to it', 'Money that comes again and again',
            QuickEntrySheet(type: TxType.income, repeat: Frequency.monthly, account: id)),
        if (_type == AccountType.bank) ...[
          (assetEmoji[AssetKind.certificate]!, 'A certificate at this bank', 'Pays you interest on fixed dates',
              AssetSheet(kind: AssetKind.certificate, name: '{bank} certificate'.tr({'bank': name}), into: id)),
          (accountEmoji[AccountType.card]!, 'A credit card of this bank', 'The bank lends you the money and sends a bill',
              AccountSheet(type: AccountType.card, name: '{bank} card'.tr({'bank': name}), credit: true)),
        ],
        bill,
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        outcome: _outcome(),
        title: a == null ? 'New account'.tr() : a!.archived ? 'Restore account'.tr() : 'Edit account'.tr(),
        saveLabel: a?.archived ?? false ? 'Restore'.tr() : 'Save'.tr(),
        onSave: _save,
        next: a == null ? _next : null,
        onDelete: a == null
            ? null
            : () async {
                if (!await confirm(context, 'Remove this account?'.tr(),
                    'If it has transactions or repeats it is archived instead. Its history stays, but its balance no longer counts in your totals.'.tr(), action: 'Remove'.tr())) {
                  return false;
                }
                final deleted = await ref.read(ledgerProvider).removeAccount(a!);
                if (context.mounted) Navigator.pop(context, deleted);
                return false;
              },
        children: [
          // The form that asked for a card needs a card.
          if (widget.onAdded == null || widget.type != AccountType.card) Wrap(spacing: 8, children: [
            for (final t in AccountType.values)
              ChoiceChip(
                  showCheckmark: false, label: Text(t.label), selected: t == _type, onSelected: (_) => _rephrase(() => _type = t)),
          ]),
          LogoField(_name, 'Name'.tr(), accountEmoji[_type]!,
              hint: 'CIB, Vodafone Cash, Wallet'.tr(), offer: _type != AccountType.cash),
          if (_type == AccountType.card)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Credit card'.tr()),
                subtitle: Text('The bank lends you the money and sends a bill'.tr()),
                value: _credit,
                onChanged: (v) => _rephrase(() => _credit = v)),
          if (_owing)
            PillTabs<bool>(
                items: {false: 'What I owe'.tr(), true: 'Left to spend'.tr()},
                value: _byAvailable,
                onChanged: (v) => _rephrase(() => _byAvailable = v)),
          Row(children: [
            Expanded(
                child: MoneyField(_balance, _currency, onChanged: (_) => setState(() => _kept = null),
                    label: (!_owing ? 'Balance now' : _byAvailable ? 'Left to spend now' : 'What you owe now').tr())),
            const SizedBox(width: 8),
            SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() {
                      _currency = c;
                      _kept = null;
                    }))),
          ]),
          if (a != null)
            Text('Changing the balance corrects it without adding a transaction.'.tr(),
                style: Theme.of(context).textTheme.bodySmall),
          if (_owing) ...[
              Row(spacing: 12, children: [
                Expanded(flex: 2, child: MoneyField(_limit, _currency, label: 'Credit limit'.tr(),
                    onChanged: (_) => setState(() => _write(_kept)))),
                Expanded(child: TextInput(_dueDay, 'Due day'.tr(), keyboard: TextInputType.number)),
              ]),
              Row(spacing: 12, children: [
                Expanded(
                    child: TextInput(_statementDay, 'Statement day'.tr(), hint: '25', keyboard: TextInputType.number, onChanged: (_) => setState(() {}))),
                Expanded(child: TextInput(_minPercent, 'Minimum %'.tr(), hint: '5', keyboard: TextInputType.number)),
              ]),
              TextInput(_rate, 'Yearly interest %'.tr(), hint: '36', keyboard: const TextInputType.numberWithOptions(decimal: true)),
              Text('The statement day is when the bank closes the bill. Spending after it goes on the next bill.'.tr(),
                  style: Theme.of(context).textTheme.bodySmall),
              if (a == null && _statementDay.text.trim().isNotEmpty) ...[
                MoneyField(_bill, _currency, label: 'Left to pay on the last bill (optional)'.tr()),
                Text('Write 0 if you paid it. If you leave it empty, all you owe counts as the last bill. If part of it is installments, add them after this from Plan.'
                    .tr(),
                    style: Theme.of(context).textTheme.bodySmall),
              ],
          ],
          if (_type != AccountType.cash) ...[
            TextInput(_digits, 'Last 4 digits of the card and the account'.tr(), hint: '1234, 5678', keyboard: TextInputType.text),
            Text('They tell Mint which account a bank message is about. Banks write the card number in some messages and the account number in others, so add both.'.tr(), style: Theme.of(context).textTheme.bodySmall),
          ],
          MoreOptions(open: a != null && _excluded, children: [
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Count it in my totals'.tr()),
                subtitle: Text('Off: its balance stays out of your money and net worth. What you spend from it still counts, and so does zakat'.tr()),
                value: !_excluded,
                onChanged: (v) => setState(() => _excluded = !v)),
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Main account'.tr()),
                subtitle: Text('Chosen first when you add a transaction'.tr()),
                value: _first,
                onChanged: (v) => setState(() => _first = v)),
            if (a != null)
              OutlinedButton(
                  onPressed: () async {
                    var moved = false;
                    await showSheet<void>(context, _ToAssetSheet(a!, () => moved = true));
                    if (moved && context.mounted) Navigator.pop(context, true);
                  },
                  child: Text('This is something I own, not an account'.tr())),
          ]),
        ],
      );
}
