import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/text_parser.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';

/// Adds or edits a transaction. [sms] pre-fills from a bank message.
class QuickEntrySheet extends ConsumerStatefulWidget {
  const QuickEntrySheet({super.key, this.edit, this.sms, this.type});
  final Txn? edit;
  final SmsItem? sms;
  final TxType? type;

  @override
  ConsumerState<QuickEntrySheet> createState() => _QuickEntrySheetState();
}

class _QuickEntrySheetState extends ConsumerState<QuickEntrySheet> {
  final _amount = TextEditingController(), _title = TextEditingController(), _note = TextEditingController();
  late TxType _type;
  late String _currency;
  late DateTime _date;
  int? _accountId, _toAccountId, _categoryId, _employeeId;
  bool _categoryTouched = false, _paidNow = false;
  Frequency? _repeat;
  bool _subscription = false;

  List<Account> get _accounts => ref.read(accountsProvider).value ?? const [];
  List<Category> get _categories => ref.read(categoriesProvider).value ?? const [];
  Account? _account(int? id) => _accounts.where((a) => a.id == id).firstOrNull;
  Employee? get _employee =>
      (ref.read(employeesProvider).value ?? const []).where((e) => e.id == _employeeId).firstOrNull;
  bool get _isStaff => _type == TxType.advance || _type == TxType.reimbursement;

  @override
  void initState() {
    super.initState();
    final e = widget.edit;
    final first = _accounts.where((a) => !a.archived).firstOrNull;
    _type = e?.type ?? widget.type ?? TxType.expense;
    _date = e?.date ?? DateTime.now();
    _accountId = e?.accountId ?? first?.id;
    _currency = e?.currency ?? first?.currency ?? ref.read(settingsProvider).baseCurrency;
    if (e != null) {
      _amount.text = moneyToInput(e.amount, e.currency);
      _title.text = e.title;
      _note.text = e.note;
      _toAccountId = e.toAccountId;
      _categoryId = e.categoryId;
      _categoryTouched = true;
    }
    if (widget.sms case final sms?) {
      final p = parseBankSms(sms.body)!;
      _date = sms.date;
      _type = p.isIncome ? TxType.income : TxType.expense;
      _accountId = matchAccount(_accounts, p.cardDigits)?.id ?? _accountId;
      _currency = p.currency;
      _amount.text = moneyToInput(p.amount, p.currency);
      _title.text = p.merchant;
      _suggest();
    }
  }

  @override
  void dispose() {
    for (final c in [_amount, _title, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _suggest() async {
    if (_categoryTouched || _type == TxType.transfer || _isStaff) return;
    final title = _title.text;
    final id = await ref
        .read(ledgerProvider)
        .suggestCategory(ref.workspaceId, title, _categories, isIncome: _type.isIncome);
    if (mounted && !_categoryTouched && title == _title.text) setState(() => _categoryId = id);
  }

  void _quick(String text) {
    final q = parseQuickNote(text, _account(_accountId)?.currency ?? _currency);
    if (q == null) return;
    setState(() {
      _amount.text = moneyToInput(q.amount, q.currency);
      _title.text = q.title;
      _currency = q.currency;
      if (_type == TxType.expense || _type == TxType.income) _setType(q.isIncome ? TxType.income : TxType.expense);
    });
    _suggest();
  }

  void _setType(TxType t) {
    if (t.isIncome != _type.isIncome) {
      _categoryId = null;
      _categoryTouched = false;
    }
    _type = t;
    if (_isStaff) _currency = _employee?.currency ?? _currency;
  }

  Future<void> _save() async {
    final amount = readMoney(_amount, _currency);
    final account = _account(_accountId);
    final rates = ref.read(ratesProvider);
    if (_isStaff) {
      final e = _employee ?? (throw RuleException('Choose the employee.'));
      final isAdvance = _type == TxType.advance;
      final pay = isAdvance || _paidNow;
      if (pay && account == null) throw RuleException('Choose an account.');
      final hr = ref.read(hrProvider);
      if (isAdvance) {
        await hr.addEntry(e, StaffEntryKind.advance, amount, account: account, date: _date, note: _note.text, rates: rates);
      } else {
        await hr.addReimbursement(e, amount, paidFrom: _paidNow ? account : null, date: _date, note: _note.text, rates: rates);
      }
      return;
    }
    if (account == null) throw RuleException('Choose an account.');
    if (_repeat case final f?) {
      // The rule posts its own first transaction if the date has come.
      final title = _title.text.trim().isNotEmpty
          ? _title.text.trim()
          : _categories.where((c) => c.id == _categoryId).firstOrNull?.name ?? _type.label;
      if (_type == TxType.transfer && (_toAccountId == null || _toAccountId == _accountId)) {
        throw RuleException('Choose two different accounts.');
      }
      LedgerRepository.inCurrencyOf(account, amount, _currency, rates);
      final planning = ref.read(planningProvider);
      await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ref.workspaceId,
        title: title,
        type: _type,
        amount: amount,
        currency: _currency,
        accountId: account.id,
        toAccountId: Value(_type == TxType.transfer ? _toAccountId : null),
        categoryId: Value(_type == TxType.transfer ? null : _categoryId),
        note: Value(_note.text.trim()),
        frequency: f,
        startDate: _date,
        isSubscription: Value(_subscription && _type == TxType.expense),
      ));
      await planning.postDue(DateTime.now(), rates);
      return;
    }
    // An unchanged cross-currency transfer keeps the amount it arrived with.
    final e = widget.edit;
    final sameTransfer = e != null &&
        e.amount == amount && e.currency == _currency && e.toAccountId == _toAccountId && e.accountId == _accountId;
    await ref.read(ledgerProvider).saveTxn(
          id: e?.id,
          workspaceId: ref.workspaceId,
          type: _type,
          amount: amount,
          currency: _currency,
          account: account,
          accountAmount: sameTransfer ? e.accountAmount : null,
          toAccount: _account(_toAccountId),
          toAmount: sameTransfer ? e.toAmount : null,
          categoryId: _categoryId,
          date: _date,
          title: _title.text,
          note: _note.text,
          rates: rates,
        );
    if (widget.sms case final sms?) {
      await ref.read(dbProvider).settingsDao.setSmsStatus(sms.key, SmsStatus.imported);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.edit == null && widget.sms == null;
    final employees = (ref.watch(employeesProvider).value ?? const []).where((e) => !e.archived);
    final types = [
      TxType.expense,
      TxType.income,
      TxType.transfer,
      if (ref.watch(isHrProvider) && isNew) ...[TxType.advance, TxType.reimbursement],
    ];
    final account = _account(_accountId);
    final parsed = parseMoney(_amount.text, _currency);
    final converted = account == null || parsed == null || account.currency == _currency
        ? null
        : ref.watch(ratesProvider).convert(parsed, _currency, account.currency);
    final accounts = accountItems(ref.watch(accountsProvider).value ?? const [], selected: _accountId);

    return FormSheet(
      title: widget.edit != null ? 'Edit transaction' : widget.sms != null ? 'Add from SMS' : 'Add transaction',
      onSave: _save,
      onDelete: widget.edit == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete this transaction?', 'The account balance will be recalculated.')) return false;
              await ref.read(ledgerProvider).deleteTxn(widget.edit!);
              return true;
            },
      children: [
        Wrap(spacing: 8, children: [
          for (final t in types)
            ChoiceChip(
                showCheckmark: false,
                label: Text(t.label),
                selected: t == _type,
                onSelected: (_) => setState(() => _setType(t))),
        ]),
        if (isNew && !_isStaff && _type != TxType.transfer)
          TextField(
            onChanged: _quick,
            decoration: const InputDecoration(
                hintText: 'Type it: coffee 85', prefixIcon: Icon(Icons.edit_note)),
          ),
        if (widget.sms != null) Text(widget.sms!.body, style: Theme.of(context).textTheme.bodySmall),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: MoneyField(_amount, _currency, onChanged: (_) => setState(() {}), large: true)),
          if (!_isStaff) ...[
            const SizedBox(width: 8),
            SizedBox(width: 104, child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
          ],
        ]),
        if (converted != null)
          Text('${formatMoney(converted, account!.currency)} in ${account.name}',
              style: Theme.of(context).textTheme.bodySmall),
        if (_isStaff)
          employees.isEmpty
              ? const EmptyHint('Add an employee in the Staff tab first.')
              : Picker<int?>(
                  label: 'Employee',
                  value: _employeeId,
                  items: {for (final e in employees) e.id: e.name},
                  onChanged: (v) => setState(() {
                        _employeeId = v;
                        _currency = _employee!.currency;
                      })),
        if (_type == TxType.reimbursement)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Already paid back'),
              subtitle: const Text('Off: it stays owed to the employee'),
              value: _paidNow,
              onChanged: (v) => setState(() => _paidNow = v)),
        if (_type != TxType.reimbursement || _paidNow)
          Picker<int?>(
            label: _type == TxType.transfer ? 'From account' : 'Account',
            value: _accountId,
            items: accounts,
            onChanged: (v) => setState(() {
              // Follow the account's currency unless another was chosen.
              if (!_isStaff && _currency == account?.currency) _currency = _account(v)!.currency;
              _accountId = v;
            }),
          ),
        if (_type == TxType.transfer)
          Picker<int?>(
              label: 'To account',
              value: _toAccountId,
              items: accounts,
              onChanged: (v) => setState(() => _toAccountId = v)),
        if (!_isStaff) ...[
          TextInput(_title, _type == TxType.transfer ? 'Title (optional)' : 'Title or merchant', onChanged: (_) => _suggest()),
          if (_type != TxType.transfer)
            CategoryChips(
              categories: [
                for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
                  if (c.isIncome == _type.isIncome) c,
              ],
              selected: _categoryId,
              onChanged: (id) => setState(() {
                _categoryId = id;
                _categoryTouched = true;
              }),
            ),
        ],
        DateField(_date, (d) => setState(() => _date = d)),
        TextInput(_note, 'Note', lines: 3),
        if (isNew && !_isStaff)
          Picker<Frequency?>(
            label: 'Repeat',
            value: _repeat,
            items: {null: 'Does not repeat', for (final f in Frequency.values) f: f.label},
            onChanged: (f) => setState(() => _repeat = f),
          ),
        if (_repeat != null && _type == TxType.expense)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('This is a subscription'),
              value: _subscription,
              onChanged: (v) => setState(() => _subscription = v)),
      ],
    );
  }
}

/// The account whose card digits include [digits].
Account? matchAccount(List<Account> accounts, String? digits) => digits == null
    ? null
    : accounts
        .where((a) => !a.archived && a.cardDigits.split(',').any((d) => d.trim() == digits))
        .firstOrNull;
