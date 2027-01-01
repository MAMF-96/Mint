import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/prices.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import 'online_prices.dart';
import 'settings_screen.dart';

class ZakatPage extends ConsumerWidget {
  const ZakatPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final base = settings.baseCurrency;
    final z = ref.watch(zakatProvider);
    final text = Theme.of(context).textTheme;
    Future<void> put(String key, String value) => ref.read(dbProvider).settingsDao.put(key, value);

    return Scaffold(
      appBar: AppBar(title: Text('Zakat'.tr())),
      body: ListView(padding: pagePadding, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
            Text(z.nisab == null ? 'Enter the gold price to see if zakat is due'.tr() : 'Zakat, 2.5%'.tr(), style: text.bodyMedium),
            if (z.nisab != null) ...[
              BigMoney(formatMoney(z.due, base), style: text.displaySmall),
              Text(
                  (z.reached ? 'Your {total} is above nisab, {nisab}' : 'Your {total} is below nisab, {nisab}')
                      .tr({'total': formatMoney(z.total, base), 'nisab': formatMoney(z.nisab!, base)}),
                  style: text.bodySmall),
            ],
          ]),
        ),
        MissingRates(z.missing, onTap: () => openRates(context)),
        Section('Setup'.tr(), children: [
          ListTile(
            title: Text('Gold, 24k, one gram'.tr()),
            subtitle: Text('Nisab is 85 grams. Update the price before you pay'.tr()),
            trailing: settings.goldPrice == null
                ? const Icon(Icons.chevron_right)
                : RowMoney(formatMoney(settings.goldPrice!, base)),
            onTap: () => showSheet(context, _GoldPriceSheet(settings.goldPrice, base)),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: DateField(settings.zakatDue, (d) => put('zakatDue', dayOf(d).toIso8601String()),
                label: 'Due date, one lunar year after nisab'.tr(), onClear: () => put('zakatDue', '')),
          ),
        ]),
        Section('Counted'.tr(), children: [
          for (final p in ZakatPart.values)
            if (z.parts[p] case final amount?)
              SwitchListTile(
                title: Text(p.label),
                subtitle: Text(formatMoney(p == ZakatPart.owedByMe ? -amount : amount, base)),
                value: !settings.zakatSkip.contains(p),
                onChanged: (on) {
                  final skip = {...settings.zakatSkip};
                  on ? skip.remove(p) : skip.add(p);
                  put('zakatSkip', skip.map((p) => p.name).join(','));
                },
              ),
          if (z.parts.isEmpty) EmptyHint('Your accounts, gold and savings will show here.'.tr()),
        ]),
        const SizedBox(height: 12),
        Text('Scholars differ on jewellery you wear, certificates and debts. Count what applies to you.'.tr(),
            style: text.bodySmall),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => showSheet(context, _PayZakatSheet(z.due, settings.zakatDue)),
            child: Text('Record a payment'.tr())),
      ]),
    );
  }
}

class _GoldPriceSheet extends ConsumerStatefulWidget {
  const _GoldPriceSheet(this.price, this.currency);
  final int? price;
  final String currency;
  @override
  ConsumerState<_GoldPriceSheet> createState() => _GoldPriceSheetState();
}

class _GoldPriceSheetState extends ConsumerState<_GoldPriceSheet> {
  late final _price =
      TextEditingController(text: widget.price == null ? '' : moneyToInput(widget.price!, widget.currency));

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prices = ref.watch(settingsProvider).prices, online = prices?.gold24(widget.currency);
    return FormSheet(
      title: 'Gold price'.tr(),
      onSave: () async {
        final price = readMoney(_price, widget.currency, name: 'price');
        await ref.read(planningProvider).updatePrices(const {},
            gold24: price, typed: {'gold': isTyped(price, widget.price, online)}, now: DateTime.now());
      },
      children: [
        MoneyField(_price, widget.currency, label: 'One gram, 24k'.tr(), autofocus: true, onChanged: (_) => setState(() {})),
        if (online != null)
          WorldPriceNote(prices!,
              onUse: parseMoney(_price.text, widget.currency) == online
                  ? null
                  : () => setState(() => _price.text = moneyToInput(online, widget.currency))),
      ],
    );
  }
}

class _PayZakatSheet extends ConsumerStatefulWidget {
  const _PayZakatSheet(this.amount, this.due);
  final int amount;
  final DateTime? due;
  @override
  ConsumerState<_PayZakatSheet> createState() => _PayZakatSheetState();
}

class _PayZakatSheetState extends ConsumerState<_PayZakatSheet> {
  late final _currency = ref.read(settingsProvider).baseCurrency;
  late final _amount = TextEditingController(text: widget.amount == 0 ? '' : moneyToInput(widget.amount, _currency));
  // Read each time: one can be added from this form.
  List<Account> get _accounts => [
    for (final a in ref.read(accountsProvider).value ?? const <Account>[]) if (!a.archived) a,
  ];
  late int? _account = _accounts.firstOrNull?.id;
  DateTime _date = DateTime.now();
  bool _yearDone = true;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Pay zakat'.tr(),
        onSave: () async {
          final account = _accounts.where((a) => a.id == _account).firstOrNull ??
              (throw RuleException('Choose an account.'.tr()));
          await ref.read(planningProvider).payZakat(
              ref.workspaceId, readMoney(_amount, _currency), _currency, account,
              date: _date, yearDone: _yearDone, due: widget.due, rates: ref.read(ratesProvider));
        },
        children: [
          MoneyField(_amount, _currency),
          AccountField(
              label: 'Paid from'.tr(),
              accounts: ref.watch(accountsProvider).value ?? const [],
              selected: _account,
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('This completes the year'.tr()),
              subtitle: Text('Moves the due date to next lunar year'.tr()),
              value: _yearDone,
              onChanged: (v) => setState(() => _yearDone = v)),
        ],
      );
}
