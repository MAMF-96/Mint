import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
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
      appBar: AppBar(title: const Text('Zakat')),
      body: ListView(padding: pagePadding, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
            Text(z.nisab == null ? 'Enter the gold price to see if zakat is due' : 'Zakat, 2.5%', style: text.bodyMedium),
            if (z.nisab != null) ...[
              BigMoney(formatMoney(z.due, base), style: text.displaySmall),
              Text(
                  z.reached
                      ? 'Your ${formatMoney(z.total, base)} is above nisab, ${formatMoney(z.nisab!, base)}'
                      : 'Your ${formatMoney(z.total, base)} is below nisab, ${formatMoney(z.nisab!, base)}',
                  style: text.bodySmall),
            ],
          ]),
        ),
        MissingRates(z.missing, onTap: () => openRates(context)),
        Section('Setup', children: [
          ListTile(
            title: const Text('Gold, 24k, one gram'),
            subtitle: const Text('Nisab is 85 grams. Update the price before you pay'),
            trailing: settings.goldPrice == null
                ? const Icon(Icons.chevron_right)
                : RowMoney(formatMoney(settings.goldPrice!, base)),
            onTap: () => showSheet(context, _GoldPriceSheet(settings.goldPrice, base)),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: DateField(settings.zakatDue, (d) => put('zakatDue', dayOf(d).toIso8601String()),
                label: 'Due date, one lunar year after nisab', onClear: () => put('zakatDue', '')),
          ),
        ]),
        Section('Counted', children: [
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
          if (z.parts.isEmpty) const EmptyHint('Your accounts, gold and savings will show here.'),
        ]),
        const SizedBox(height: 12),
        Text('Scholars differ on jewellery you wear, certificates and debts. Count what applies to you.',
            style: text.bodySmall),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => showSheet(context, _PayZakatSheet(z.due, settings.zakatDue)),
            child: const Text('Record a payment')),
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
  Widget build(BuildContext context) => FormSheet(
        title: 'Gold price',
        onSave: () => ref
            .read(dbProvider)
            .settingsDao
            .put('goldPrice', '${readMoney(_price, widget.currency, name: 'price')}'),
        children: [MoneyField(_price, widget.currency, label: 'One gram, 24k', autofocus: true)],
      );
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
  late final _accounts = [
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
        title: 'Pay zakat',
        onSave: () async {
          final account = _accounts.where((a) => a.id == _account).firstOrNull ??
              (throw RuleException('Choose an account.'));
          await ref.read(planningProvider).payZakat(
              ref.workspaceId, readMoney(_amount, _currency), _currency, account,
              date: _date, yearDone: _yearDone, due: widget.due, rates: ref.read(ratesProvider));
        },
        children: [
          MoneyField(_amount, _currency),
          Picker<int?>(
              label: 'Paid from',
              value: _account,
              items: {...accountItems(_accounts)},
              onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('This completes the year'),
              subtitle: const Text('Moves the due date to next lunar year'),
              value: _yearDone,
              onChanged: (v) => setState(() => _yearDone = v)),
        ],
      );
}
