import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/backup/backup_service.dart';
import '../services/backup/csv.dart';
import '../services/backup/csv_mapping.dart';
import '../services/backup/ledger_import.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';

export '../services/backup/csv_mapping.dart' show CsvTable;

/// Says what will be imported and what is skipped and why, then imports it.
/// False when the user stops there.
Future<bool> confirmImport(BuildContext context, BackupService backup, CsvImport result, Account account) async {
  final details = [
    if (result.duplicates > 0) trCount(result.duplicates, '{n} already in Mint and skipped.', '{n} already in Mint and skipped.'),
    if (result.problems.isNotEmpty) trCount(result.problems.length, '{n} rows cannot be read:', '{n} rows cannot be read:'),
    ...result.problems.take(5),
    if (result.problems.length > 5) 'and {n} more'.tr({'n': result.problems.length - 5}),
  ].join('\n');
  if (result.rows.isEmpty) throw RuleException('${'Nothing to import.'.tr()}\n$details');
  if (!await confirm(context, trCount(result.rows.length, 'Import {n} transactions?', 'Import {n} transactions?'),
      '${'Rows without a matching account go to {account}.'.tr({'account': account.name.tr()})}\n$details',
      action: 'Import'.tr())) {
    return false;
  }
  await backup.saveCsv(result);
  if (context.mounted) toast(context, trCount(result.rows.length, 'Imported {n} transactions', 'Imported {n} transactions'));
  return true;
}

/// Shows what a whole-ledger file holds and the balances it leads to, asks what
/// each new account is, then imports it.
class LedgerImportSheet extends ConsumerStatefulWidget {
  const LedgerImportSheet(this.result, {super.key});
  final LedgerImport result;
  @override
  ConsumerState<LedgerImportSheet> createState() => _LedgerImportSheetState();
}

class _LedgerImportSheetState extends ConsumerState<LedgerImportSheet> {
  static final _kinds = <Enum>[
    ...AccountType.values, AssetKind.certificate, AssetKind.investment, AssetKind.property, AssetKind.vehicle, //
    AssetKind.business, AssetKind.item,
  ];

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final text = Theme.of(context).textTheme;
    final fresh = r.fresh.toList(), choose = fresh.where((a) => a.known == null && a.owned == null).toList();
    final nothing = r.count == 0 && fresh.every((a) => a.owned != null || a.known != null && a.opening == 0);
    final details = [
      if (r.period case final period?)
        'This file covers only "{period}", so balances will differ from the other app. Export again with "All time" to bring everything.'
            .tr({'period': period}),
      if (r.newCategories > 0) trCount(r.newCategories, '1 new category.', '{n} new categories.'),
      if (r.duplicates > 0) trCount(r.duplicates, '{n} already in Mint and skipped.', '{n} already in Mint and skipped.'),
      if (r.adjustmentsLeft > 0)
        trCount(r.adjustmentsLeft, '1 balance adjustment left out: its account is already in use in Mint.',
            '{n} balance adjustments left out: their accounts are already in use in Mint.'),
      if (r.problems.isNotEmpty) trCount(r.problems.length, '{n} rows cannot be read:', '{n} rows cannot be read:'),
      ...r.problems.take(5),
      if (r.problems.length > 5) 'and {n} more'.tr({'n': r.problems.length - 5}),
    ];
    Widget balance(LedgerAccount a) => Row(spacing: 12, children: [
          Expanded(child: Text(a.name.tr(), style: text.titleSmall)),
          RowMoney(formatMoney(a.balance, a.currency)),
        ]);
    return FormSheet(
      title: nothing
          ? 'Nothing to import.'.tr()
          : trCount(r.count, 'Import {n} transactions?', 'Import {n} transactions?'),
      saveLabel: (nothing ? 'Close' : 'Import').tr(),
      onSave: () async {
        if (nothing) return;
        await r.save();
        if (context.mounted) toast(context, trCount(r.count, 'Imported {n} transactions', 'Imported {n} transactions'));
      },
      children: [
        for (final d in details) Text(d),
        if (choose.isNotEmpty) ...[
          Text('What is each of these?'.tr(), style: text.titleMedium),
          Text('The file does not tell a bank account from a flat or a car. What you own is kept apart from the money you can spend.'
              .tr()),
          for (final a in choose) ...[
            balance(a),
            Picker<Enum>(
                label: 'Kind'.tr(),
                value: a.asset ?? a.type,
                items: {
                  for (final k in _kinds) k: switch (k) { AccountType t => t.label, AssetKind k => k.label, _ => k.name },
                },
                onChanged: (k) => setState(() => r.setKind(a, k))),
            if (a.asset == null && a.type == AccountType.card && a.balance > 0)
              Text('If this is a credit card, edit it after the import and turn on "Credit card". Until then what is left to spend counts as your money.'.tr(),
                  style: text.bodySmall),
          ],
        ],
        for (final a in fresh)
          if (a.known != null) balance(a),
        if (!nothing) ...[
          Text('Compare these balances with the other app.'.tr(), style: text.bodySmall),
          Text("Budgets, bills, goals, gam'eyas, gold and certificates are not in this file, so add those yourself.".tr(),
              style: text.bodySmall),
        ],
      ],
    );
  }
}

/// Asks what each column of a bank's or another app's CSV means.
class ImportScreen extends ConsumerStatefulWidget {
  const ImportScreen(this.text, this.settings, {super.key});
  final String text;

  /// The stored settings, for the answers given last time for the same headings.
  final Map<String, String> settings;
  @override
  ConsumerState<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends ConsumerState<ImportScreen> {
  late String _separator = detectSeparator(widget.text);
  late CsvTable _table;
  late Map<CsvField, int> _columns;
  late bool _dayFirst, _swap, _twoColumns;

  /// Null when every date fits both orders.
  bool? _detected;
  int? _account;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _table = CsvTable.parse(widget.text, separator: _separator);
    final known = CsvMapping.fromJson(widget.settings[_table.settingKey], _table.width);
    final m = known ?? _table.guess();
    _columns = {...m.columns};
    _detected = _table.dayFirst(_columns[CsvField.date]);
    _dayFirst = _detected ?? m.dayFirst;
    _swap = m.swap;
    _twoColumns = !_columns.containsKey(CsvField.amount) &&
        (_columns.containsKey(CsvField.debit) || _columns.containsKey(CsvField.credit));
    final accounts = (ref.read(accountsProvider).value ?? const <Account>[]).where((a) => !a.archived);
    _account = (accounts.where((a) => a.id == m.accountId).firstOrNull ?? accounts.firstOrNull)?.id;
  }

  CsvMapping get _mapping => CsvMapping({
        for (final e in _columns.entries)
          if (_twoColumns ? e.key != CsvField.amount : e.key != CsvField.debit && e.key != CsvField.credit) e.key: e.value,
      }, dayFirst: _dayFirst, swap: _swap, accountId: _account);

  Future<void> _import() => guarded(context, () async {
        final mapping = _mapping;
        if (!mapping.isComplete) throw RuleException('Choose the columns with the date and the amount.'.tr());
        final account = (ref.read(accountsProvider).value ?? const <Account>[]).where((a) => a.id == _account).firstOrNull ??
            (throw RuleException('Choose an account.'.tr()));
        final backup = ref.read(backupProvider), dao = ref.read(dbProvider).settingsDao;
        final read = _table.read(mapping);
        final result =
            await backup.previewRows(CsvTable.readHeader, read.rows, ref.workspaceId, account, ref.read(ratesProvider));
        result.problems.insertAll(0, read.problems);
        if (!mounted || !await confirmImport(context, backup, result, account)) return;
        await dao.put(_table.settingKey, mapping.toJson());
        if (mounted) Navigator.pop(context);
      });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final names = _table.header;
    final mapping = _mapping;
    final read = mapping.isComplete ? _table.read(mapping) : null;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final currency = accounts.where((a) => a.id == _account).firstOrNull?.currency ??
        ref.watch(settingsProvider).baseCurrency;

    Widget column(CsvField f, {String? label}) => Picker<int?>(
          label: (label ?? f.label).tr(),
          value: _columns[f],
          items: {null: 'Not in this file'.tr(), for (final (i, n) in names.indexed) i: n},
          onChanged: (i) => setState(() {
            i == null ? _columns.remove(f) : _columns[f] = i;
            if (f == CsvField.date) {
              _detected = _table.dayFirst(i);
              _dayFirst = _detected ?? _dayFirst;
            }
          }),
        );

    return Scaffold(
      appBar: AppBar(title: Text('Import a CSV file'.tr())),
      body: ListView(padding: pagePadding, children: [
        Text('This file was not made by Mint. Choose what each column is, and check the first rows below.'.tr()),
        Section('File'.tr(), children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              Picker<String>(
                label: 'Columns are parted by'.tr(),
                value: _separator,
                items: {',': 'Comma'.tr(), ';': 'Semicolon'.tr(), '\t': 'Tab'.tr()},
                onChanged: (s) => setState(() {
                  _separator = s;
                  _load();
                }),
              ),
              AccountField(
                  label: 'Account for rows without one'.tr(),
                  accounts: accounts,
                  selected: _account,
                  onChanged: (v) => setState(() => _account = v)),
            ]),
          ),
        ]),
        Section('Columns'.tr(), children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              column(CsvField.date),
              PillTabs(
                  items: {true: 'Day first, 31/12'.tr(), false: 'Month first, 12/31'.tr()},
                  value: _dayFirst,
                  onChanged: (v) => setState(() => _dayFirst = v)),
              Text(
                  (_detected == null
                          ? 'The dates in this file fit both orders. Check it against the rows below.'
                          : _detected!
                              ? 'Found in the file: the day comes first.'
                              : 'Found in the file: the month comes first.')
                      .tr(),
                  style: text.bodySmall),
              PillTabs(
                  items: {false: 'One amount'.tr(), true: 'Money in and out'.tr()},
                  value: _twoColumns,
                  onChanged: (v) => setState(() => _twoColumns = v)),
              if (_twoColumns) ...[
                column(CsvField.debit),
                column(CsvField.credit),
              ] else
                column(CsvField.amount),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Swap money in and money out'.tr()),
                  value: _swap,
                  onChanged: (v) => setState(() => _swap = v)),
              for (final f in const [CsvField.title, CsvField.category, CsvField.account, CsvField.currency]) column(f),
            ]),
          ),
        ]),
        Section('First rows'.tr(), children: [
          if (read == null)
            EmptyHint('Choose the columns with the date and the amount.'.tr())
          else ...[
            for (final (_, r) in read.rows.take(5)) _row(context, r, currency),
            if (read.rows.isEmpty) EmptyHint('No row can be read this way.'.tr()),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                  [
                    trCount(read.rows.length, '1 row can be read', '{n} rows can be read'),
                    if (read.problems.isNotEmpty) ...[
                      trCount(read.problems.length, '1 row cannot be read:', '{n} rows cannot be read:'),
                      ...read.problems.take(5),
                    ],
                  ].join('\n'),
                  style: text.bodySmall),
            ),
          ],
        ]),
        const SizedBox(height: 16),
        FilledButton(onPressed: read == null || read.rows.isEmpty ? null : _import, child: Text('Continue'.tr())),
      ]),
    );
  }

  static String _fullDate(DateTime d) => '${d.day} ${DateFormat.MMM().format(d).tr()} ${d.year}';

  /// [r] is in the order of [CsvTable.readHeader].
  Widget _row(BuildContext context, List<String> r, String fallback) {
    final [date, type, title, amount, currency, account, category] = r;
    final income = type == TxType.income.name;
    final code = currency.isEmpty ? fallback : currency;
    final value = parseMoney(amount, code) ?? 0;
    return ListTile(
      title: Text(title.isEmpty ? 'No title'.tr() : title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text([
        // Always with the year: a wrong date order shows there.
        _fullDate(DateTime.parse(date)),
        (income ? TxType.income : TxType.expense).label,
        if (category.isNotEmpty) category,
        if (account.isNotEmpty) account,
      ].join(' · ')),
      trailing: RowMoney(formatMoney(income ? value : -value, code, sign: true)),
    );
  }
}
