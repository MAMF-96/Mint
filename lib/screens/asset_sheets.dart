import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/brands.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/prices.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../repositories/settings_repository.dart';
import '../services/price_service.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/logo_field.dart';
import '../widgets/outcome.dart';
import '../widgets/theme.dart';
import 'asset_page.dart';
import 'add_menu.dart';
import 'plan_sheets.dart';
import 'warranty_sheet.dart';
import 'company_sheet.dart';
import 'online_prices.dart';

export '../models/prices.dart' show goldKarats, goldPriceFor, karatIn;
export '../services/price_service.dart' show karatOf;

List<Account> _accounts(WidgetRef ref) => ref.watch(accountsProvider).value ?? const [];
Account? _account(WidgetRef ref, int? id) =>
    (ref.read(accountsProvider).value ?? const <Account>[]).where((a) => a.id == id).firstOrNull;

/// Opens what fits [a] now: getting the money of a certificate that ended, or its page.
void openAsset(BuildContext context, WidgetRef ref, Asset a) => isMatured(a, ref.read(todayProvider))
    ? showSheet<void>(context, TradeSheet(a))
    : Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AssetPage(a.id)));

/// The button that opens [TradeSheet], or null when it has nothing to record.
String? tradeLabel(Asset a) => a.kind == AssetKind.item || a.kind.isSingle && a.quantity == 0
    ? null
    : (!a.kind.isSingle
            ? 'Record more bought or sold'
            : a.kind == AssetKind.certificate
                ? 'End it and get the money back'
                : 'Record that you sold it')
        .tr();

class AssetSheet extends ConsumerStatefulWidget {
  const AssetSheet({super.key, this.edit, this.kind = AssetKind.gold, this.again, this.name = '', this.into});

  /// Filled in for a new one: what it is called, and where its interest goes.
  final String name;
  final int? into;
  final Asset? edit;
  final AssetKind kind;

  /// A certificate that ended, to start a new one like it.
  final Asset? again;
  @override
  ConsumerState<AssetSheet> createState() => _AssetSheetState();
}

class _AssetSheetState extends ConsumerState<AssetSheet> {
  late final a = widget.edit;

  /// Where the fields start from.
  late final _from = a ?? widget.again;
  late AssetKind _kind = _from?.kind ?? widget.kind;
  late String _currency = _from?.currency ?? ref.read(settingsProvider).baseCurrency;
  late final _name = TextEditingController(text: _from?.name ?? widget.name);
  late final _quantity = TextEditingController(text: a == null || _kind.isSingle ? '' : unitCount(a!.quantity));
  late final _price = TextEditingController(
      text: _from == null
          ? ''
          : moneyToInput(_kind.isSingle && _from.quantity > 0 ? assetValue(_from) : _from.unitPrice, _currency));
  late final _cost = TextEditingController(text: a == null || a!.cost == 0 ? '' : moneyToInput(a!.cost, a!.currency));
  late final _rate = TextEditingController(text: !_isCertificate || _from?.rate == null ? '' : unitCount(_from!.rate!));

  /// How a home or a car moves in a year: up, down or, at zero, not at all.
  late int _way = _from?.kind.yearly == null ? 0 : (_from!.rate ?? 0).sign.toInt();
  late final _yearly = TextEditingController(text: _from?.rate == null || _from!.kind.yearly == null ? '' : unitCount(_from.rate!.abs()));
  double? get _change => _kind.yearly == null || _way == 0 ? null : _way * (double.tryParse(plainNumber(_yearly.text)) ?? 0);
  late Frequency _payout = _from?.payout ?? Frequency.monthly;
  late DateTime? _start = a == null ? ref.read(todayProvider) : a!.start;
  late DateTime? _maturity = a?.maturity;
  late int? _into = _from?.accountId ?? widget.into;
  int? _paidFrom;
  DateTime _paidOn = DateTime.now();
  late int? _karat = a == null ? null : karatOf(a!, ref.read(settingsProvider));

  /// What the internet says one is worth, or null when it does not.
  int? get _online => ref.read(settingsProvider).prices?.gram(_kind, _currency, karat: _karat ?? karatIn(_name.text), name: _name.text);

  /// The price that was not typed, so it may change with the karat or the currency.
  late String _filled = a != null && !ref.read(settingsProvider).typed('${a!.id}') ? _price.text : '';

  void _fill() {
    if (_price.text.isNotEmpty && _price.text != _filled) return;
    if (_online case final p?) _price.text = _filled = moneyToInput(p, _currency);
  }

  @override
  void initState() {
    super.initState();
    if (a == null) _fill();
  }

  /// The bank in the name, which is also what gives a certificate its logo.
  String? _picked;
  String? get _bank {
    if (_picked case final p? when _name.text.contains(p)) return p;
    final brand = brandOf(_name.text);
    if (brand == null) return null;
    final names = [for (final group in companiesFor(AccountType.card).values) ...group].where((n) => brandOf(n) == brand);
    return names.firstOrNull?.tr();
  }

  Future<void> _pickBank() async {
    final bank = await showSheet<String>(context, const CompanySheet.pick());
    if (bank == null || bank.isEmpty || !mounted) return;
    final name = _name.text.trim(), old = _bank;
    setState(() {
      _picked = bank;
      _name.text = old != null && name.contains(old)
          ? name.replaceFirst(old, bank)
          : name.isEmpty || old != null || name == AssetKind.certificate.label
              ? '{bank} certificate'.tr({'bank': bank})
              : '$bank $name';
    });
  }

  /// What the fields held before a kind with one value, to put back.
  ({String quantity, String price, String total})? _units;

  bool get _isCertificate => _kind == AssetKind.certificate;
  double get _percent => double.tryParse(plainNumber(_rate.text)) ?? 0;

  @override
  void dispose() {
    for (final c in [_name, _quantity, _price, _cost, _rate, _yearly]) {
      c.dispose();
    }
    super.dispose();
  }

  /// A thing with one value has no price for each, so the two are not the same number.
  void _setKind(AssetKind k) => setState(() {
        final units = double.tryParse(plainNumber(_quantity.text)) ?? 0, each = parseMoney(_price.text, _currency);
        if (k.isSingle && !_kind.isSingle && units > 0 && units != 1 && each != null) {
          final total = moneyToInput((each * units).round(), _currency);
          _units = (quantity: _quantity.text, price: _price.text, total: total);
          _price.text = total;
          _quantity.text = '1';
        }
        if (!k.isSingle && _kind.isSingle) {
          if (_units case final u? when u.total == _price.text) {
            _quantity.text = u.quantity;
            _price.text = u.price;
          }
          if (_quantity.text.isEmpty) _quantity.text = '1';
        }
        _kind = k;
        _fill();
      });

  Future<void> _save() async {
    // Zero once everything was sold.
    final gone = a?.quantity == 0;
    var quantity = _kind.isSingle ? (gone ? 0.0 : 1.0) : double.tryParse(plainNumber(_quantity.text)) ?? 0;
    if (!(gone && quantity == 0) && quantity <= 0 || !quantity.isFinite) {
      throw RuleException('Enter how many {unit} you own.'.tr({'unit': _kind.unit}));
    }
    final price = readMoney(_price, _currency, name: _kind.isSingle ? 'amount' : 'price');
    if (_isCertificate) {
      if (_rate.text.trim().isNotEmpty && (_percent <= 0 || _percent > 100)) {
        throw RuleException('The interest is between 0 and 100 percent a year.'.tr());
      }
      if (_percent > 0 && _start == null) throw RuleException('Choose the day it starts.'.tr());
      if (_start != null && _maturity != null && !_maturity!.isAfter(_start!)) {
        throw RuleException('It must end after it starts.'.tr());
      }
    }
    final change = _change;
    if (change != null && (change == 0 || change.abs() >= 100)) {
      throw RuleException('The yearly change is between 0 and 100 percent.'.tr());
    }
    final goesOn = a != null && a!.rate == change && a!.unitPrice == price && a!.kind == _kind;
    final row = AssetsCompanion(
      id: a == null ? const Value.absent() : Value(a!.id),
      workspaceId: Value(ref.workspaceId),
      name: Value(_name.text.trim().isEmpty ? _kind.label : _name.text.trim()),
      kind: Value(_kind),
      quantity: Value(quantity),
      unitPrice: Value(price),
      cost: Value(_isCertificate ? (gone ? 0 : price) : readMoney(_cost, _currency, allowZero: true, name: 'cost')),
      currency: Value(_currency),
      maturity: Value(_isCertificate ? _maturity : null),
      rate: Value(_isCertificate && _percent > 0 ? _percent : change),
      payout: Value(_isCertificate && _percent > 0 ? _payout : null),
      start: Value(_isCertificate ? _start : change == null ? null : goesOn ? a!.start : dayOf(DateTime.now())),
      accountId: Value(_isCertificate ? _into : null),
    );
    final planning = ref.read(planningProvider), rates = ref.read(ratesProvider);
    await planning.saveAsset(row,
        karat: _kind == AssetKind.gold ? _karat ?? karatIn(_name.text) : null,
        automatic: price == _online,
        paidFrom: a == null ? _account(ref, _paidFrom) : null,
        paidOn: _isCertificate ? _start : _paidOn,
        rates: rates,
        now: DateTime.now());
    if (_isCertificate) await planning.postDue(DateTime.now(), rates);
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    final small = Theme.of(context).textTheme.bodySmall;
    final amount = parseMoney(_price.text, _currency) ?? 0;
    final interest = _isCertificate ? interestOf(amount, _percent, _payout) : 0;
    final units = _kind.isSingle ? 1.0 : double.tryParse(plainNumber(_quantity.text)) ?? 0;
    final worth = units.isFinite ? (amount * units).round() : 0;
    // What leaves the account is what was paid, when that is known.
    final paid = _isCertificate ? worth : switch (parseMoney(_cost.text, _currency)) { final c? when c > 0 => c, _ => worth };
    return FormSheet(
      outcome: Outcome(changes: [
        if (a == null) balanceChange(ref, _account(ref, _paidFrom), -paid, _currency),
      ], lines: [
        if (!_kind.isSingle && worth > 0) 'Worth {amount} in all.'.tr({'amount': formatMoney(worth, _currency)}),
      ]),
      title: a == null ? 'New: {name}'.tr({'name': _kind.label}) : 'Edit {name}'.tr({'name': a!.name}),
      onSave: _save,
      // Something big is often still being paid for.
      next: a != null || !const {AssetKind.property, AssetKind.vehicle, AssetKind.item}.contains(_kind) ? null : () {
        final name = _name.text.trim().isEmpty ? _kind.label : _name.text.trim();
        return NextSheet(name, [
          (const ('📅', Color(0xFF6366F1)), 'Still paying for it?', 'Add what is left as installments', DebtSheet(installment: true, title: name)),
          if (_kind != AssetKind.property)
            (warrantyLook, 'Its warranty', 'When the warranty of something you bought ends', WarrantySheet(name: name)),
        ]);
      },
      onDelete: a == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete this asset?'.tr(), 'It will no longer count in your net worth.'.tr())) return false;
              await (db.delete(db.assets)..where((x) => x.id.equals(a!.id))).go();
              return true;
            },
      children: [
        Wrap(spacing: 8, children: [
          for (final k in AssetKind.values)
            ChoiceChip(showCheckmark: false, label: Text(k.label), selected: k == _kind, onSelected: (_) => _setKind(k)),
        ]),
        if (_isCertificate)
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Mark(assetEmoji[AssetKind.certificate]!, name: _name.text),
              title: Text('Bank'.tr()),
              subtitle: Text(_bank ?? 'Choose the bank'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickBank,
            ),
          ),
        if (const {AssetKind.gold, AssetKind.silver}.contains(_kind))
          TextInput(_name, 'Name'.tr(), hint: _kind == AssetKind.gold ? '21k bracelet'.tr() : _kind.label,
              onChanged: (_) => setState(_fill))
        else
          LogoField(_name, 'Name'.tr(), assetEmoji[_kind]!, hint: _kind.label, offer: _kind != AssetKind.property, onChanged: (_) => setState(_fill)),
        if (_kind == AssetKind.gold)
          Wrap(spacing: 8, children: [
            for (final k in goldKarats)
              ChoiceChip(
                  showCheckmark: false,
                  label: Text('{n}k'.tr({'n': k})),
                  selected: k == _karat,
                  onSelected: (on) => setState(() {
                        _karat = on ? k : null;
                        _fill();
                      })),
          ]),
        if (!_kind.isSingle)
          TextInput(_quantity, 'Quantity ({unit})'.tr({'unit': _kind.unit}),
              keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        Row(children: [
          Expanded(
              child: MoneyField(_price, _currency,
                  label: (_isCertificate ? 'Amount' : _kind.isSingle ? 'Worth today' : 'Price today, each').tr(),
                  onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() {
                _currency = c;
                _fill();
              }))),
        ]),
        if (_isCertificate) ...[
          Row(spacing: 12, children: [
            Expanded(
                child: TextInput(_rate, 'Interest % a year'.tr(), hint: '20',
                    keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}))),
            Expanded(
                child: Picker<Frequency>(
                    label: 'Paid'.tr(),
                    value: _payout,
                    items: {for (final f in payoutsPerYear.keys) f: f.label},
                    onChanged: (f) => setState(() => _payout = f))),
          ]),
          if (interest > 0)
            Semantics(
                liveRegion: true,
                child: Text('You get {amount} every {period}.'
                    .tr({'amount': formatMoney(interest, _currency), 'period': _payout.unit}))),
          DateField(_start, (d) => setState(() => _start = dayOf(d)), label: 'Starts on'.tr()),
          DateField(_maturity, (d) => setState(() => _maturity = dayOf(d)),
              label: 'Maturity date'.tr(), onClear: () => setState(() => _maturity = null)),
          AccountField(
              label: 'Interest goes to'.tr(),
              accounts: _accounts(ref),
              selected: _into,
              none: 'I record it myself'.tr(),
              onChanged: (v) => setState(() => _into = v)),
          Text(
              (_into == null
                      ? 'Choose an account and Mint adds the interest to it by itself.'
                      : 'Mint adds the interest as income on its date, from today on. When the certificate ends, its money comes back to this account.')
                  .tr(),
              style: small),
        ] else
          MoneyField(_cost, _currency, label: 'Total paid for it (optional)'.tr(), onChanged: (_) => setState(() {})),
        if (_kind.yearly case final average?) ...[
          Text('How its value moves'.tr(), style: Theme.of(context).textTheme.titleSmall),
          PillTabs<int>(
              items: {0: 'Stays'.tr(), 1: 'Goes up'.tr(), -1: 'Goes down'.tr()}, value: _way, onChanged: (v) => setState(() => _way = v)),
          if (_way != 0)
            TextInput(_yearly, 'Percent a year'.tr(),
                hint: '${average.abs()}', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
          Text(
              (_kind == AssetKind.property
                      ? 'For reference: homes in Egypt went up about 9% a year on average over the last 10 years. Some years they fell.'
                      : 'For reference: cars lose about 10% a year on average in a large study from the United States. We found no such figure for Egypt, where prices can also go up.')
                  .tr(),
              style: small),
          if (_change != average)
            OutlinedButton(
                onPressed: () => setState(() {
                      _way = average.sign;
                      _yearly.text = '${average.abs()}';
                    }),
                child: Text('Use the average'.tr())),
          if (_way != 0) Text('Mint moves the value a little every day. It is an estimate, not a market price.'.tr(), style: small),
        ],
        if (a == null) ...[
          AccountField(
              label: 'Paid from'.tr(),
              accounts: _accounts(ref),
              selected: _paidFrom,
              none: 'I already had it'.tr(),
              onChanged: (v) => setState(() => _paidFrom = v)),
          if (_paidFrom != null) ...[
            if (!_isCertificate) DateField(_paidOn, (d) => setState(() => _paidOn = d)),
            Text('This moves money like a transfer. It is not spending or income.'.tr(), style: small),
          ],
        ],
        if (_online case final p?)
          WorldPriceNote(ref.watch(settingsProvider).prices!,
              onUse: amount == p ? null : () => setState(() => _price.text = _filled = moneyToInput(p, _currency)))
        else if (!_isCertificate && _way == 0)
          Text(
              (_kind == AssetKind.gold && ref.watch(settingsProvider).prices != null
                      ? 'Choose the karat, and Mint can get the price from the internet.'
                      : 'Mint does not look up this price, so update it yourself.')
                  .tr(),
              style: small),
        if (a != null)
          if (tradeLabel(a!) case final label?)
            OutlinedButton(
                onPressed: () {
                  Navigator.pop(context);
                  showSheet(context, TradeSheet(a!));
                },
                child: Text(label)),
        if (a != null && a!.kind == AssetKind.certificate && a!.quantity == 0)
          OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                showSheet(context, AssetSheet(again: a));
              },
              child: Text('Start a new one like it'.tr())),
      ],
    );
  }
}

/// More units of an asset bought, or some sold. A thing with one value is sold
/// whole, and a certificate gives its money back.
class TradeSheet extends ConsumerStatefulWidget {
  const TradeSheet(this.asset, {super.key});
  final Asset asset;
  @override
  ConsumerState<TradeSheet> createState() => _TradeSheetState();
}

class _TradeSheetState extends ConsumerState<TradeSheet> {
  late final a = widget.asset;
  late final _single = a.kind.isSingle;
  final _units = TextEditingController();
  late final _total = TextEditingController(text: _single ? moneyToInput(assetValue(a), a.currency) : '');
  late bool _buying = !_single;
  late int? _into = _single ? a.accountId : null;
  late DateTime _date = isMatured(a, DateTime.now()) ? a.maturity! : DateTime.now();

  double get _count => _single ? a.quantity : double.tryParse(plainNumber(_units.text)) ?? 0;

  @override
  void dispose() {
    _units.dispose();
    _total.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: a.name,
        outcome: Outcome(changes: [
          if (parseMoney(_total.text, a.currency) case final total? when total > 0)
            balanceChange(ref, _account(ref, _into), _buying ? -total : total, a.currency),
        ]),
        saveLabel: !_single ? 'Save' : a.kind == AssetKind.certificate ? 'Money received' : 'Sold',
        onSave: () => ref.read(planningProvider).tradeAsset(a,
            buying: _buying,
            units: _count,
            total: readMoney(_total, a.currency, name: 'total'),
            account: _account(ref, _into),
            date: _date,
            rates: ref.read(ratesProvider)),
        children: [
          if (!_single) ...[
            Text('You have {n} {unit}.'.tr({'n': unitCount(a.quantity), 'unit': a.kind.unit})),
            if (a.cost > 0 && a.quantity > 0)
              Text('They cost you {amount} each on average.'
                  .tr({'amount': formatMoney((a.cost / a.quantity).round(), a.currency)})),
            PillTabs<bool>(
                items: {true: 'Bought'.tr(), false: 'Sold'.tr()}, value: _buying, onChanged: (v) => setState(() => _buying = v)),
            TextInput(_units, 'Quantity ({unit})'.tr({'unit': a.kind.unit}),
                keyboard: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() => _total.text =
                    _count > 0 && _count.isFinite ? moneyToInput((_count * a.unitPrice).round(), a.currency) : '')),
          ] else if (a.kind == AssetKind.certificate)
            Text((isMatured(a, DateTime.now())
                    ? 'This certificate ended. Where did its money go?'
                    : 'Breaking a certificate early often costs part of the money. Enter what you really got.')
                .tr()),
          MoneyField(_total, a.currency,
              label: _buying ? 'Total paid, with fees'.tr() : 'Total received, after fees'.tr(), onChanged: (_) => setState(() {})),
          AccountField(
              label: _buying ? 'Paid from'.tr() : 'Received into'.tr(),
              accounts: _accounts(ref),
              selected: _into,
              none: 'Do not change any balance'.tr(),
              onChanged: (v) => setState(() => _into = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          Text('This moves money like a transfer. It is not spending or income.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
          if (_single && a.kind == AssetKind.certificate)
            OutlinedButton(
                onPressed: () {
                  Navigator.pop(context);
                  showSheet(context, AssetSheet(edit: a));
                },
                child: Text('Edit'.tr())),
        ],
      );
}

String unitCount(double n) => n % 1 == 0 ? '${n.toInt()}' : '$n';

/// Assets whose price moves from day to day.
bool hasMarketPrice(Asset a) =>
    a.quantity > 0 && const {AssetKind.gold, AssetKind.silver, AssetKind.investment}.contains(a.kind);

/// Things that keep a value the user types in. A certificate's never moves.
bool hasTypedValue(Asset a) => a.quantity > 0 && a.kind != AssetKind.certificate;

/// The value of [a] was not looked at for a month or, for what moves slowly, half a year.
/// When that is not known, its first point in [points] tells.
bool isStale(Asset a, AppSettings s, List<AssetPoint> points, DateTime today) {
  final at = s.pricedAt(a.id) ?? points.where((p) => p.assetId == a.id).firstOrNull?.date;
  // Its value moves by itself.
  if (a.rate != null) return false;
  return hasTypedValue(a) && at != null && daysBetween(at, today) > (hasMarketPrice(a) ? 30 : 180);
}

/// Asks to update values typed in long ago. Nothing when all are recent.
class StaleValues extends ConsumerWidget {
  const StaleValues({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider), today = ref.watch(todayProvider);
    final points = ref.watch(assetPointsProvider).value ?? const [];
    final n = (ref.watch(assetsProvider).value ?? const []).where((a) => isStale(a, settings, points, today)).length;
    return n == 0
        ? const SizedBox.shrink()
        : Notice(
            icon: Icons.price_change_outlined,
            text: trCount(n, 'The value of {n} thing you own is out of date', 'The value of {n} things you own is out of date'),
            onTap: () => showSheet(context, const PricesSheet()));
  }
}

/// Types today's prices in one place. The 24 karat price fills the other karats.
class PricesSheet extends ConsumerStatefulWidget {
  const PricesSheet({super.key});
  @override
  ConsumerState<PricesSheet> createState() => _PricesSheetState();
}

class _PricesSheetState extends ConsumerState<PricesSheet> {
  late final _assets = [
    for (final market in const [true, false])
      for (final a in ref.read(assetsProvider).value ?? const <Asset>[])
        if (hasTypedValue(a) && hasMarketPrice(a) == market) a,
  ];
  late final _base = ref.read(settingsProvider).baseCurrency;
  late final _online = ref.read(settingsProvider).prices;
  late final _gold = TextEditingController(text: switch (ref.read(settingsProvider).goldPrice) {
    final p? => moneyToInput(p, _base),
    null => '',
  });
  late final _prices = {for (final a in _assets) a.id: TextEditingController(text: moneyToInput(a.unitPrice, a.currency))};
  late final _karats = {for (final a in _assets) a.id: karatOf(a, ref.read(settingsProvider))};

  /// The gold price in the asset's currency, or null without an exchange rate.
  int? _goldIn(String currency) => switch (parseMoney(_gold.text, _base)) {
        final p? when p == _online?.gold24(_base) => _online?.gold24(currency),
        final p? when p > 0 => ref.read(ratesProvider).convert(p, _base, currency),
        _ => null,
      };

  void _fill() => setState(() {
        for (final a in _assets) {
          if ((_karats[a.id], _goldIn(a.currency)) case (final karat?, final price?)) {
            _prices[a.id]!.text = moneyToInput(goldPriceFor(karat, price), a.currency);
          }
        }
      });

  int? _onlineOf(Asset a) => _online?.gram(a.kind, a.currency, karat: _karats[a.id], name: a.name);

  void _useOnline() => setState(() {
        if (_online!.gold24(_base) case final p?) _gold.text = moneyToInput(p, _base);
        for (final a in _assets) {
          if (_onlineOf(a) case final p?) _prices[a.id]!.text = moneyToInput(p, a.currency);
        }
      });

  /// Whether a price in the fields is not the one from the internet.
  bool get _differs =>
      parseMoney(_gold.text, _base) != _online?.gold24(_base) ||
      _assets.any((a) => switch (_onlineOf(a)) { final p? => parseMoney(_prices[a.id]!.text, a.currency) != p, null => false });

  Future<void> _save() {
    final prices = {for (final a in _assets) a.id: readMoney(_prices[a.id]!, a.currency, name: 'price')};
    final gold = _gold.text.trim().isEmpty ? null : readMoney(_gold, _base, name: 'price');
    return ref.read(planningProvider).updatePrices(prices,
        karats: {for (final e in _karats.entries) e.key: ?e.value},
        gold24: gold,
        typed: {
          if (gold != null) 'gold': isTyped(gold, ref.read(settingsProvider).goldPrice, _online?.gold24(_base)),
          for (final a in _assets) '${a.id}': isTyped(prices[a.id]!, a.unitPrice, _onlineOf(a)),
        },
        now: DateTime.now());
  }

  @override
  void dispose() {
    for (final c in [_gold, ..._prices.values]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final rates = ref.watch(ratesProvider);
    return FormSheet(
      title: 'Update prices'.tr(),
      onSave: () async => _save(),
      children: [
        MoneyField(_gold, _base, label: 'Gold, one gram, 24k'.tr(), onChanged: (_) => _fill()),
        Text('It fills 21k and 18k below, and is the price zakat uses.'.tr(), style: text.bodySmall),
        if (_online case final p? when p.gold24(_base) != null) WorldPriceNote(p, onUse: _differs ? _useOnline : null),
        for (final a in _assets) ...[
          Text(a.name, style: text.titleSmall),
          if (a.kind == AssetKind.gold && rates.convert(1, _base, a.currency) == null)
            Text('Set the {currency} exchange rate to fill this price.'.tr({'currency': a.currency}), style: text.bodySmall),
          Row(spacing: 12, children: [
            if (a.kind == AssetKind.gold)
              Expanded(
                child: Picker<int?>(
                    label: 'Karat'.tr(),
                    value: _karats[a.id],
                    items: {for (final k in goldKarats) k: '$k'},
                    onChanged: (k) {
                      _karats[a.id] = k;
                      _fill();
                    }),
              ),
            Expanded(
                flex: 2,
                child: MoneyField(_prices[a.id]!, a.currency, onChanged: (_) => setState(() {}),
                    label: (a.quantity == 1 && !hasMarketPrice(a) ? 'Worth today' : 'Price today, each').tr())),
          ]),
        ],
        if (!_assets.every(hasMarketPrice))
          Text('Saving also confirms the values you did not change.'.tr(), style: text.bodySmall),
      ],
    );
  }
}

/// Unrealised gain, or null when the purchase cost is unknown.
int? assetGain(Asset a) => a.cost == 0 ? null : assetValue(a) - a.cost;

/// "+EGP 500 (+10%) since bought", or null when the purchase cost is unknown.
String? gainText(Asset a) {
  final gain = assetGain(a);
  if (gain == null) return null;
  final percent = (gain.abs() * 100 / a.cost).round();
  return '{amount} ({percent}%) since bought'.tr({
    'amount': formatMoney(gain, a.currency, sign: true),
    'percent': percent == 0 ? 0 : '${useArabic ? '\u200e' : ''}${gain < 0 ? '−' : '+'}$percent',
  });
}
