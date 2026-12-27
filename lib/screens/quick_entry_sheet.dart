import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/capture.dart';
import '../services/text_parser.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';

/// Adds or edits a transaction. [capture] pre-fills from a bank message.
class QuickEntrySheet extends ConsumerStatefulWidget {
  const QuickEntrySheet({super.key, this.edit, this.capture, this.onCaptured, this.type, this.repeat});
  final Txn? edit;
  final Capture? capture;

  /// Told which accounts a bank message was added to.
  final void Function(Account account, Account? to)? onCaptured;
  SmsItem? get sms => capture?.sms;
  final TxType? type;
  final Frequency? repeat;

  @override
  ConsumerState<QuickEntrySheet> createState() => _QuickEntrySheetState();
}

class _QuickEntrySheetState extends ConsumerState<QuickEntrySheet> {
  final _amount = TextEditingController(), _title = TextEditingController(), _note = TextEditingController();
  late TxType _type;
  late String _currency;
  late DateTime _date;
  int? _accountId, _toAccountId, _categoryId;
  bool _categoryTouched = false;
  late Frequency? _repeat = widget.repeat;
  bool _subscription = false;
  bool _remember = false;

  List<Account> get _accounts => ref.read(accountsProvider).value ?? const [];
  List<Category> get _categories => ref.read(categoriesProvider).value ?? const [];
  Account? _account(int? id) => _accounts.where((a) => a.id == id).firstOrNull;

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
    if (widget.capture case final capture?) {
      final p = capture.parsed;
      _date = capture.sms.date;
      _type = capture.type;
      // Half of a transfer is left empty rather than guessed.
      _accountId = capture.account?.id ?? (capture.isTransfer ? null : _accountId);
      _toAccountId = capture.to?.id;
      if (_categories.any((c) => c.id == capture.categoryId && c.isIncome == _type.isIncome)) {
        _categoryId = capture.categoryId;
        _categoryTouched = true;
      }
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
    if (_categoryTouched || _type == TxType.transfer) return;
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

  /// Money that came in belongs to the receiving side of a transfer.
  void _moveSides(TxType t) {
    if (t == TxType.transfer && _type == TxType.income) {
      _toAccountId = _accountId;
      _accountId = null;
    }
    if (t == TxType.income && _type == TxType.transfer) _accountId = _toAccountId ?? _accountId;
    if (t == TxType.expense && _type == TxType.transfer) _accountId ??= _toAccountId;
  }

  void _setType(TxType t) {
    if (t.isIncome != _type.isIncome) {
      _categoryId = null;
      _categoryTouched = false;
    }
    _type = t;
  }

  /// What the user changed in the proposal made for a bank message, as a rule
  /// for later ones. Null when nothing worth keeping changed.
  CaptureRulesCompanion? _learned() {
    final c = widget.capture;
    if (c == null || c.phrase.length < 2) return null;
    final kind = _type != c.type;
    final isTransfer = _type == TxType.transfer;
    // The message's own digits find that account; a rule would only get in the way.
    final account = _accountId != (c.account?.id ?? (c.isTransfer ? null : _accounts.where((a) => !a.archived).firstOrNull?.id)) &&
        _accountId != c.matched?.id;
    final to = isTransfer && _toAccountId != c.to?.id && _toAccountId != c.matched?.id;
    final category = !isTransfer && _categoryTouched && _categoryId != null && (kind || _categoryId != c.categoryId);
    if (!kind && !account && !to && !category) return null;
    return CaptureRulesCompanion.insert(
      workspaceId: ref.workspaceId,
      phrase: c.phrase,
      kind: kind
          ? Value(switch (_type) {
              TxType.transfer => CaptureKind.transfer,
              TxType.income => CaptureKind.income,
              _ => CaptureKind.expense,
            })
          : const Value.absent(),
      categoryId: category ? Value(_categoryId) : const Value.absent(),
      accountId: account ? Value(_accountId) : const Value.absent(),
      toAccountId: to ? Value(_toAccountId) : const Value.absent(),
    );
  }

  Future<void> _save() async {
    final amount = readMoney(_amount, _currency);
    final account = _account(_accountId);
    final rates = ref.read(ratesProvider);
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
    final db = ref.read(dbProvider), ledger = ref.read(ledgerProvider), ws = ref.workspaceId;
    await db.transaction(() async {
      if (widget.sms case final sms? when !await db.settingsDao.setSmsStatus(sms.key, SmsStatus.imported)) {
        throw RuleException('This message was already added or ignored.');
      }
      if (widget.capture?.other case final other? when _type == TxType.transfer) {
        await db.settingsDao.setSmsStatus(other.sms.key, SmsStatus.imported);
      }
      if (_remember) {
        if (_learned() case final rule?) await ref.read(captureProvider).saveRule(rule);
      }
      await ledger.saveTxn(
          id: e?.id,
          workspaceId: ws,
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
    });
    widget.onCaptured?.call(account, _type == TxType.transfer ? _account(_toAccountId) : null);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.edit == null && widget.sms == null;
    final account = _account(_accountId);
    final parsed = parseMoney(_amount.text, _currency);
    final converted = account == null || parsed == null || account.currency == _currency
        ? null
        : ref.watch(ratesProvider).convert(parsed, _currency, account.currency);
    final accounts = accountItems(ref.watch(accountsProvider).value ?? const [], selected: _accountId);

    return FormSheet(
      title: widget.edit != null ? 'Edit transaction' : widget.sms != null ? 'Add from SMS' : widget.repeat != null ? 'Add something that repeats' : 'Add transaction',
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
          for (final t in const [TxType.expense, TxType.income, TxType.transfer])
            ChoiceChip(
                showCheckmark: false,
                label: Text(t.label),
                selected: t == _type,
                onSelected: (_) => setState(() {
                      if (widget.capture != null) _moveSides(t);
                      _setType(t);
                    })),
        ]),
        if (isNew && _type != TxType.transfer)
          TextField(
            onChanged: _quick,
            decoration: const InputDecoration(
                labelText: 'Type it: coffee 85', prefixIcon: Icon(Icons.edit_note)),
          ),
        if (widget.sms != null) Text(widget.sms!.body, style: Theme.of(context).textTheme.bodySmall),
        if (widget.capture?.other case final other? when _type == TxType.transfer)
          Text(other.sms.body, style: Theme.of(context).textTheme.bodySmall),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: MoneyField(_amount, _currency, onChanged: (_) => setState(() {}), large: true, autofocus: isNew)),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
        ]),
        if (converted != null)
          Text('${formatMoney(converted, account!.currency)} in ${account.name}',
              style: Theme.of(context).textTheme.bodySmall),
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
        Picker<int?>(
          label: _type == TxType.transfer ? 'From account' : 'Account',
          value: _accountId,
          items: accounts,
          onChanged: (v) => setState(() {
            // Follow the account's currency unless another was chosen.
            if (_currency == account?.currency) _currency = _account(v)!.currency;
            _accountId = v;
          }),
        ),
        if (_type == TxType.transfer)
          Picker<int?>(
              label: 'To account',
              value: _toAccountId,
              items: accounts,
              onChanged: (v) => setState(() => _toAccountId = v)),
        TextInput(_title, _type == TxType.transfer ? 'Title (optional)' : 'Title or merchant', onChanged: (_) => _suggest()),
        DateField(_date, (d) => setState(() => _date = d)),
        TextInput(_note, 'Note', lines: 3),
        if (isNew)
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
        if (_learned() != null)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Remember for messages with “{phrase}”'.tr({'phrase': widget.capture!.phrase})),
              subtitle: Text('Keeps the kind, account and category you changed'.tr()),
              value: _remember,
              onChanged: (v) => setState(() => _remember = v)),
      ],
    );
  }
}
