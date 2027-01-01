import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/category_pictures.dart';
import '../models/dates.dart';
import '../models/draft.dart';
import '../models/money.dart';
import '../models/reports.dart' show SentAmount;
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/capture.dart';
import '../services/receipt_reader.dart';
import '../services/text_parser.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/logo_field.dart';
import '../widgets/outcome.dart';
import '../widgets/photo_field.dart';
import '../widgets/split_fields.dart';
import '../widgets/theme.dart';
import 'add_menu.dart';
import 'plan_sheets.dart';
import 'refund_sheets.dart';
import 'settings_screen.dart';
import 'shortcuts.dart';

/// Adds or edits a transaction. [capture] pre-fills from a bank message.
class QuickEntrySheet extends ConsumerStatefulWidget {
  const QuickEntrySheet({super.key, this.edit, this.capture, this.onCaptured, this.type, this.repeat, this.title = '', this.subscription = false, this.template, this.account, this.draft, this.shortcuts = true});

  /// Off in the Add panel: it closes before an accidental tap could be undone.
  final bool shortcuts;

  /// Added from the home screen, to be recorded once this is saved.
  final Draft? draft;

  /// Chosen for a new one.
  final int? account;
  final Txn? edit;
  final Capture? capture;

  /// Told which accounts a bank message was added to.
  final void Function(Account account, Account? to)? onCaptured;
  SmsItem? get sms => capture?.sms;
  final TxType? type;
  final Frequency? repeat;

  /// Filled in for a new one.
  final String title;
  final bool subscription;

  /// A shortcut that needs something chosen before it is added.
  final Template? template;

  @override
  ConsumerState<QuickEntrySheet> createState() => _QuickEntrySheetState();
}

class _QuickEntrySheetState extends ConsumerState<QuickEntrySheet> {
  final _amount = TextEditingController(), _note = TextEditingController();
  late final _title = TextEditingController(text: widget.title);
  late TxType _type;
  late String _currency;
  late DateTime _date;
  int? _accountId, _toAccountId, _categoryId;
  bool _categoryTouched = false;
  late Frequency? _repeat = widget.repeat;
  late bool _subscription = widget.subscription;
  bool _remember = false, _shortcut = false, _adding = false;
  late bool _uncounted = widget.edit?.uncounted ?? false;

  /// Whether the transfer app's fee is added too. It follows the amount until typed over.
  bool? _sentInstapay;
  bool _feeTouched = false;
  final _fee = TextEditingController();

  /// Saved only when changed here, so saving can never drop one that is not shown yet.
  /// Until these load, saving leaves them as they are.
  late final _knowsParts = ref.read(partsProvider).hasValue, _knowsTags = ref.read(txnTagsProvider).hasValue;
  late final _parts = [
    for (final p in ref.read(partsProvider).value ?? const <TxnPart>[])
      if (p.txnId == widget.edit?.id) PartInput(categoryId: p.categoryId, amount: moneyToInput(p.amount, widget.edit!.currency)),
  ];
  late final _tags = {...?ref.read(txnTagsProvider).value?[widget.edit?.id]};
  final _people = <PersonInput>[];

  Uint8List? _photo;
  bool _photoChanged = false;

  /// The photo before it was shrunk, which is easier to read.
  Uint8List? _original;
  bool _reading = false, _dateTouched = false;

  /// What the receipt said, and what of it was filled in: only that may be replaced by a later photo.
  Receipt? _receipt;
  String _readAmount = '', _readTitle = '', _receiptCurrency = '';
  final _receiptKey = GlobalKey();

  late final _receiptPhoto = PhotoField(null, (p) {
    _setPhoto(p);
    _readPhoto();
  }, onOriginal: (o) => _original = o);

  void _setPhoto(Uint8List? p) => setState(() {
        _photo = p;
        _photoChanged = true;
        _receipt = null;
        if (p == null) _original = null;
      });

  /// Fills in what the user has not. Saving stays theirs.
  Future<void> _readPhoto() async {
    final photo = _photo;
    if (photo == null || _reading) return;
    setState(() {
      _reading = true;
      _receipt = null;
      // What an earlier photo said does not belong to this one.
      if (_readAmount.isNotEmpty && _amount.text == _readAmount) {
        _amount.clear();
        _amountChanged();
      }
      if (_readTitle.isNotEmpty && _title.text == _readTitle) _title.clear();
      _readAmount = _readTitle = '';
    });
    // The button may be far below the place where the answer shows.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_receiptKey.currentContext case final c?) Scrollable.ensureVisible(c, alignment: .1);
    });
    await guarded(context, () async {
      try {
        final currency = _currency;
        final r = await readReceipt(_original ?? photo, currency);
        if (!mounted || !identical(photo, _photo)) return;
        setState(() {
          _receipt = r;
          _receiptCurrency = currency;
          if (r.amount case final amount? when _amount.text == _readAmount && _currency == currency) {
            _amount.text = _readAmount = moneyToInput(amount, currency);
            _amountChanged();
          }
          if (r.shop.isNotEmpty && _title.text == _readTitle) _title.text = _readTitle = r.shop;
          if (r.date case final d? when widget.edit == null && widget.capture == null && !_dateTouched) {
            _date = DateTime(d.year, d.month, d.day, _date.hour, _date.minute);
          }
        });
        _suggest();
      } finally {
        if (mounted) setState(() => _reading = false);
      }
    });
  }

  Widget _receiptAnswer(BuildContext context) {
    final r = _receipt;
    final found = [
      if (r?.amount case final a?) formatMoney(a, _receiptCurrency),
      if (r?.date case final d?) shortDate(d),
      // Kept in one piece, whichever way it is written.
      if (r != null && r.shop.isNotEmpty) '\u2068${r.shop}\u2069',
    ];
    return Semantics(
      key: _receiptKey,
      liveRegion: true,
      container: true,
      child: Row(spacing: 12, children: [
        if (_reading)
          const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
        else
          const ExcludeSemantics(child: Icon(Icons.receipt_long_outlined, size: 20)),
        Expanded(
          child: Text([
            if (_reading)
              'Reading the receipt on your phone…'.tr()
            else if (found.isEmpty)
              'Nothing could be read from this photo. It is kept, so type the amount yourself.'.tr()
            else ...[
              'The receipt says: {found}'.tr({'found': found.join(' · ')}),
              (r!.amount == null ? 'The total could not be read. Type it yourself.' : 'Check the amount before you save.').tr(),
            ],
          ].join('\n')),
        ),
      ]),
    );
  }

  Future<void> _loadPhoto(int id) async {
    final jpeg = await ref.read(dbProvider).ledgerDao.photo(id);
    if (jpeg != null && mounted && !_photoChanged) setState(() => _photo = base64Decode(jpeg));
  }

  List<Account> get _accounts => ref.read(accountsProvider).value ?? const [];
  List<Category> get _categories => ref.read(categoriesProvider).value ?? const [];

  /// What was recorded without an account may stay so, or some balance would change.
  bool get _mayHaveNone => widget.edit != null && widget.edit!.accountId == null && _type != TxType.transfer;
  Account? _account(int? id) => _accounts.where((a) => a.id == id).firstOrNull;

  @override
  void initState() {
    super.initState();
    final e = widget.edit;
    final first = _account(widget.account) ?? _accounts.where((a) => !a.archived).firstOrNull;
    (_knowsParts, _knowsTags, _parts, _tags);
    _type = e?.type ?? widget.type ?? TxType.expense;
    _date = e?.date ?? DateTime.now();
    _accountId = e == null ? first?.id : e.accountId;
    _currency = e?.currency ?? first?.currency ?? ref.read(settingsProvider).baseCurrency;
    if (e != null) {
      _amount.text = moneyToInput(e.sent, e.currency);
      if (e.fee > 0) _fee.text = moneyToInput(e.fee, 'EGP');
      _feeTouched = e.fee > 0 && e.fee != instapayFee(e.sent);
      _title.text = e.title;
      _note.text = e.note;
      _toAccountId = e.toAccountId;
      _categoryId = e.type == TxType.transfer ? null : e.categoryId;
      _categoryTouched = true;
      _loadPhoto(e.id);
    }
    if (widget.draft case final d?) {
      _type = d.type;
      _date = d.date;
      _repeat = d.repeat;
      _subscription = d.subscription;
      _accountId = _accounts.where((a) => a.id == d.account && !a.archived).firstOrNull?.id;
      _categoryId = d.category;
      _categoryTouched = d.category != null;
      _currency = d.currency;
      _amount.text = moneyToInput(d.amount, d.currency);
      _title.text = d.title;
      _note.text = d.note;
      _suggest();
    }
    if (widget.template case final t?) {
      Account? open(int? id) => _accounts.where((a) => a.id == id && !a.archived).firstOrNull;
      _type = t.type;
      _accountId = open(t.accountId)?.id ?? (_type == TxType.transfer ? null : _accountId);
      _toAccountId = open(t.toAccountId)?.id;
      _categoryId = t.categoryId;
      _categoryTouched = true;
      _currency = t.currency;
      _amount.text = moneyToInput(t.amount, t.currency);
      _title.text = t.title;
    }
    if (widget.title.isNotEmpty) _suggest();
    if (widget.capture case final capture?) {
      final p = capture.parsed;
      _date = capture.sms.date;
      _type = capture.type;
      // Half of a transfer is left empty rather than guessed.
      _accountId = _proposed(capture);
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
    _workOutFee();
  }

  @override
  void dispose() {
    for (final c in [
      _amount, _title, _note, _fee, //
      for (final p in _parts) p.amount,
      for (final p in _people) ...[p.name, p.amount],
    ]) {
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
      _amountChanged();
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
      _parts.clear();
      _categoryTouched = false;
    }
    _type = t;
  }

  /// Fills in a move between the user's own accounts, from what is known of them.
  Future<void> _move(MoneyMove move) async {
    if (move == MoneyMove.loan) {
      final navigator = Navigator.of(context);
      navigator.pop();
      return showSheet<void>(navigator.context, const DebtSheet());
    }
    if (move == MoneyMove.refund) {
      return setState(() {
        _setType(TxType.income);
        _categoryId = _categories.where(_isRefund).firstOrNull?.id;
        _categoryTouched = true;
      });
    }
    final open = _accounts.where((a) => !a.archived);
    final from = _account(_accountId);
    final into = open.where((a) => move == MoneyMove.withdrawal ? a.type == AccountType.cash : a.creditLimit != null);
    final to = into.where((a) => a.currency == _currency).firstOrNull ?? into.firstOrNull;
    setState(() {
      if (widget.capture != null) _moveSides(TxType.transfer);
      _setType(TxType.transfer);
      _toAccountId = to?.id;
      if (from == null || from.type == AccountType.cash || from.id == to?.id) {
        final bank = open.where((a) => a.type == AccountType.bank).firstOrNull;
        if (bank != null && _currency == from?.currency) _currency = bank.currency;
        _accountId = bank?.id;
      }
      if (_title.text.trim().isEmpty) _title.text = move.label;
    });
  }

  /// A transfer is spending only when it goes to someone else.
  Future<void> _askTransfer() async {
    final mine = await showSheet<bool>(
      context,
      SafeArea(
        child: Builder(
          builder: (c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Where did the money go?'.tr(), style: Theme.of(c).textTheme.headlineSmall)),
            ListTile(
                leading: const Mark(betweenLook),
                title: Text('Between my accounts'.tr()),
                subtitle: Text('Not spending: the money is still yours'.tr()),
                onTap: () => Navigator.pop(c, true)),
            ListTile(
                leading: Mark(categoryEmoji['transfer']!),
                title: Text('To someone else'.tr()),
                subtitle: Text('Counts as spending'.tr()),
                onTap: () => Navigator.pop(c, false)),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
    if (mine != true || !mounted) return;
    setState(() {
      if (widget.capture != null) _moveSides(TxType.transfer);
      _setType(TxType.transfer);
    });
  }

  /// The only account it can be, else none: Mint remembers the one the user chooses.
  int? _proposed(Capture c) {
    if (c.account != null || c.isTransfer) return c.account?.id;
    final open = [for (final a in _accounts) if (!a.archived && a.type != AccountType.cash) a];
    return open.length == 1 ? open.single.id : null;
  }

  /// What the user changed in the proposal made for a bank message, as a rule
  /// for later ones. Null when nothing worth keeping changed.
  CaptureRulesCompanion? _learned() {
    final c = widget.capture;
    if (c == null || c.phrase.length < 2) return null;
    final kind = _type != c.type;
    final isTransfer = _type == TxType.transfer;
    // The message's own digits find that account; a rule would only get in the way.
    final account = _accountId != _proposed(c) &&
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

  /// Cashback had the same picture before, but pays nothing back.
  static bool _isRefund(Category c) => c.isIncome && c.icon == 'refund' && c.name != 'Cashback';

  /// The picture of the chosen category, which says what else to ask.
  String? get _picture => _categories.where((c) => c.id == _categoryId).firstOrNull?.icon;

  /// Transfer apps move money out of bank accounts and wallets, in pounds.
  bool get _mayHaveFee {
    final account = _account(_accountId);
    return _repeat == null && _type != TxType.income && _currency == 'EGP' &&
        account != null && account.type != AccountType.cash && account.creditLimit == null;
  }

  /// On by itself only for a bank message about one and what was saved with one, until the user says otherwise.
  bool get _instapay => _sentInstapay ?? _feeExpected;
  bool get _feeExpected {
    final account = _account(_accountId);
    if (!_mayHaveFee) return false;
    final to = _type == TxType.transfer ? _account(_toAccountId) : null;
    if (widget.edit case final e?) {
      return e.fee > 0 && (e.accountId == _accountId && e.toAccountId == to?.id || instapayCharges(account!, to));
    }
    if (!ref.read(settingsProvider).instapayFees) return false;
    final c = widget.capture;
    return c != null && instapayFeeOf(c.sms, c.parsed, account!, to) > 0;
  }

  void _amountChanged() {
    _workOutFee();
    shareEqually(_people, parseMoney(_amount.text, _currency) ?? 0, _currency);
  }

  void _workOutFee() {
    if (_feeTouched) return;
    final amount = parseMoney(_amount.text, _currency) ?? 0;
    _fee.text = amount <= 0 ? '' : moneyToInput(instapayFee(amount), 'EGP');
  }

  /// A shortcut keeps none of what sets these apart.
  // shortcut: its fee, note, tags and other categories are left out too, give Templates those columns if asked for.
  bool get _mayBeShortcut => widget.capture == null && _repeat == null && !(_uncounted && _type != TxType.transfer);

  /// Nothing more goes into a closed account.
  bool get _mayAddAgain => ![_account(widget.edit?.accountId), _account(widget.edit?.toAccountId)].any((a) => a?.archived ?? false);

  /// Adds what was saved, not what is changed in this form.
  Future<void> _addAgain(Txn e) async {
    if (_adding) return;
    _adding = true;
    await guarded(context, () async {
      final id = await ref.read(ledgerProvider).addAgain(e, ref.read(ratesProvider));
      if (!mounted) return;
      toastAdded(context, ref, id,
          txnName(e.title, _categories.where((c) => c.id == e.categoryId).firstOrNull?.name, e.type), e.amount, e.currency);
      if (ModalRoute.of(context)?.isCurrent ?? false) return Navigator.pop(context);
    });
    _adding = false;
  }

  Future<void> _save() => widget.draft == null
      ? _store()
      : ref.read(dbProvider).transaction(() async {
          if (!await ref.read(draftsRepoProvider).remove(widget.draft!)) throw RuleException('This was already confirmed or removed.'.tr());
          await _store();
        });

  Future<void> _store() async {
    final amount = readMoney(_amount, _currency);
    final account = _account(_accountId);
    final rates = ref.read(ratesProvider);
    if (account == null && !_mayHaveNone) throw RuleException('Choose an account.'.tr());
    if (_repeat case final f? when account != null) {
      // The rule posts its own first transaction if the date has come.
      final title = _title.text.trim().isNotEmpty
          ? _title.text.trim()
          : _categories.where((c) => c.id == _categoryId).firstOrNull?.name ?? _type.label;
      if (_type == TxType.transfer && (_toAccountId == null || _toAccountId == _accountId)) {
        throw RuleException('Choose two different accounts.'.tr());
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
    final fee = _instapay && _mayHaveFee ? readMoney(_fee, 'EGP', allowZero: true) : 0;
    final sameTransfer = e != null &&
        e.sent == amount && e.fee == fee && e.currency == _currency && e.toAccountId == _toAccountId && e.accountId == _accountId;
    final db = ref.read(dbProvider), ledger = ref.read(ledgerProvider), ws = ref.workspaceId;
    final owed = [for (final p in _canShare ? _people : const <PersonInput>[]) (readText(p.name, 'name'), readMoney(p.amount, _currency))];
    final mine = owed.fold(amount, (s, p) => s - p.$2);
    if (mine <= 0) throw RuleException('The shares must add up to less than the whole amount.'.tr());
    final parts = [
      if (_type != TxType.transfer)
        for (final p in _parts) (categoryId: p.categoryId, amount: readMoney(p.amount, _currency)),
    ];
    late final int id;
    await db.transaction(() async {
      if (widget.sms case final sms? when !await db.settingsDao.setSmsStatus(sms.key, SmsStatus.imported)) {
        throw RuleException('This message was already added or ignored.'.tr());
      }
      if (widget.capture?.other case final other? when _type == TxType.transfer) {
        await db.settingsDao.setSmsStatus(other.sms.key, SmsStatus.imported);
      }
      if (_remember) {
        if (_learned() case final rule?) await ref.read(captureProvider).saveRule(rule, learnedFrom: widget.capture?.side?.id);
      }
      id = await ledger.saveTxn(
          id: e?.id,
          workspaceId: ws,
          type: _type,
          amount: mine + fee,
          fee: fee,
          currency: _currency,
          account: account,
          accountAmount: sameTransfer ? e.accountAmount : null,
          toAccount: _account(_toAccountId),
          toAmount: sameTransfer ? e.toAmount : null,
          categoryId: _categoryId,
          date: _date,
          title: _title.text,
          note: _note.text,
          uncounted: _uncounted && _type != TxType.transfer,
          parts: e == null || _knowsParts ? parts : null,
          tags: e == null || _knowsTags ? _tags : null,
          rates: rates,
        );
      if (widget.capture != null) await ref.read(planningProvider).settleBill(id);
      for (final (name, share) in owed) {
        await ref.read(planningProvider).addDebt(
            DebtsCompanion.insert(
                workspaceId: ws, title: name, direction: DebtDirection.owedToMe, principal: share, currency: _currency,
                note: Value(_title.text.trim())),
            account: account, date: _date, rates: rates);
      }
      if (_shortcut && _mayBeShortcut) {
        final transfer = _type == TxType.transfer;
        await ledger.saveTemplate(TemplatesCompanion.insert(
            workspaceId: ws, title: _title.text.trim(), type: _type, amount: mine, currency: _currency,
            accountId: Value(account?.id),
            toAccountId: Value(transfer ? _toAccountId : null),
            categoryId: Value(transfer ? null : _categoryId)));
      }
      if (_photoChanged) await db.ledgerDao.setPhoto(id, _photo == null ? null : base64Encode(_photo!));
    });
    if (_asksPaidBack && mounted) {
      final saved = await (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle();
      if (!mounted) return;
      final navigator = Navigator.of(context);
      // Once this sheet has closed.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted) showSheet<void>(navigator.context, RefundLinkSheet(saved));
      });
    }
    if (account != null) widget.onCaptured?.call(account, _type == TxType.transfer ? _account(_toAccountId) : null);
  }

  /// What was paid before is changed as it is; what others owe for it is in Plan.
  bool get _canShare => widget.edit == null && _type == TxType.expense && _repeat == null;

  /// Bank messages are followed by a question of their own.
  bool get _asksPaidBack =>
      widget.edit == null && widget.capture == null && _repeat == null && _type.isIncome &&
      _categories.any((c) => c.id == _categoryId && _isRefund(c));

  Widget _refund(Txn e) {
    final all = ref.watch(refundsProvider).value ?? const <Refund>[];
    final linked = [for (final r in all) if ((e.type.isIncome ? r.refundId : r.expenseId) == e.id) r.amount].fold(0, (s, a) => s + a);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
      if (linked > 0)
        Text((e.type.isIncome ? '{amount} of this paid you back, so it is not income' : '{amount} came back. Your share: {share}')
            .tr({'amount': formatMoney(linked, e.currency), 'share': formatMoney(e.amount - linked, e.currency)})),
      if (e.type.isIncome || linked < e.amount)
        OutlinedButton.icon(
            onPressed: () => showSheet<void>(context, e.type.isIncome ? RefundLinkSheet(e) : RefundSheet(e)),
            icon: const Icon(Icons.keyboard_return),
            label: Text((e.type.isIncome ? 'A refund, or someone paid me back' : 'Money came back').tr())),
    ]);
  }

  /// When something that repeats comes, and what it adds up to in a year.
  List<String> _schedule(int amount, Frequency every) {
    final today = ref.watch(todayProvider), first = dayOf(_date);
    var past = 0;
    while (!occurrenceDate(first, every, past).isAfter(today)) {
      past++;
    }
    return [
      if (first == today)
        'Added today.'.tr()
      else if (past > 0)
        trCount(past, 'Added {n} time now, from the date you chose until today.', 'Added {n} times now, from the date you chose until today.'),
      'Next: {date}, then every {unit}.'.tr({'date': shortDate(occurrenceDate(first, every, past)), 'unit': every.unit}),
      '{amount} a year.'.tr({'amount': formatMoney(perMonth(amount * 12, every), _currency)}),
    ];
  }

  /// The categories used most lately, so the usual one is a tap away.
  late final List<int> _often = () {
    final uses = <int, int>{};
    for (final t in (ref.read(historyProvider).value ?? const <Txn>[]).take(200)) {
      if (t.categoryId case final id?) uses[id] = (uses[id] ?? 0) + 1;
    }
    return uses.keys.toList()..sort((a, b) => uses[b]!.compareTo(uses[a]!));
  }();

  @override
  Widget build(BuildContext context) {
    final isNew = widget.edit == null && widget.sms == null, fresh = isNew && widget.draft == null;
    final account = _account(_accountId);
    final parsed = parseMoney(_amount.text, _currency);
    final converted = account == null || parsed == null || account.currency == _currency
        ? null
        : ref.watch(ratesProvider).convert(parsed, _currency, account.currency);
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];

    // What a category asks about stands in the form, the rest under "More options".
    final picture = _picture;
    final sent = picture == 'transfer' && _type == TxType.expense || _feeExpected;
    final fee = [
      if (_mayHaveFee) ...[
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Sent with InstaPay'.tr()),
            subtitle: Text('Adds its fee to the amount'.tr()),
            value: _instapay,
            onChanged: (v) => setState(() {
                  _sentInstapay = v;
                  _workOutFee();
                })),
        if (_instapay) MoneyField(_fee, 'EGP', label: 'Fee'.tr(), onChanged: (_) => setState(() => _feeTouched = true)),
      ],
    ];
    final repeats = [
      if (isNew)
        Picker<Frequency?>(
          label: 'Repeat'.tr(),
          value: _repeat,
          items: {null: 'Does not repeat'.tr(), for (final f in Frequency.values) f: f.label},
          onChanged: (f) => setState(() => _repeat = f),
        ),
      if (_repeat != null && _type == TxType.expense)
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('This is a subscription'.tr()),
            value: _subscription,
            onChanged: (v) => setState(() => _subscription = v)),
    ];

    final to = _type == TxType.transfer ? _account(_toAccountId) : null;
    final adds = parsed == null || parsed <= 0 || widget.edit != null ? null : parsed;
    final sentFee = _instapay && _mayHaveFee ? parseMoney(_fee.text, 'EGP') ?? 0 : 0;
    final owed = !_canShare || adds == null ? 0 : _people.fold(0, (s, p) => s + (parseMoney(p.amount.text, _currency) ?? 0));
    return FormSheet(
      saveLabel: widget.draft == null ? 'Save' : 'Confirm',
      outcome: adds == null || _repeat == null
          ? Outcome(changes: [
              if (adds != null) ...[
                balanceChange(ref, account, _type == TxType.income ? adds : -adds - sentFee, _currency),
                if (to?.id != account?.id) balanceChange(ref, to, adds, _currency),
              ],
            ], lines: [
              if (owed > 0 && owed < adds!)
                'Your share: {share}. Owed to you: {owed}.'
                    .tr({'share': formatMoney(adds - owed, _currency), 'owed': formatMoney(owed, _currency)}),
            ])
          : Outcome(lines: _schedule(adds, _repeat!)),
      title: widget.edit != null ? 'Edit transaction'.tr() : widget.sms != null ? 'Add from SMS'.tr() : widget.draft != null ? 'Confirm what you added'.tr() : widget.repeat != null ? 'Add something that repeats'.tr() : 'Add transaction'.tr(),
      onSave: _save,
      onDelete: widget.edit == null
          ? null
          : () async {
              final t = widget.edit!;
              final shared = t.type.isExpense &&
                  (ref.read(historyProvider).value ?? const <Txn>[])
                      .any((o) => o.type == TxType.debtOut && o.accountId == t.accountId && o.date == t.date);
              if (!await confirm(context, 'Delete this transaction?'.tr(), [
                'The account balance will be recalculated.'.tr(),
                if (shared) 'What others owe you for it stays in Plan, under Debts.'.tr(),
              ].join(' '))) {
                return false;
              }
              await ref.read(ledgerProvider).deleteTxn(widget.edit!);
              return true;
            },
      children: [
        if (fresh && widget.shortcuts && widget.repeat == null && widget.title.isEmpty && widget.template == null &&
            (ref.watch(templatesProvider).value?.isNotEmpty ?? false))
          const ShortcutStrip(closing: true),
        PillTabs<TxType?>(
            items: {
              for (final t in const [TxType.expense, TxType.income, TxType.transfer]) t: t.label,
              if (fresh && widget.type == null && widget.repeat == null && widget.title.isEmpty && widget.template == null) null: 'More'.tr(),
            },
            value: _type,
            onChanged: (t) => t == null
                ? showAddMenu(context, closing: true)
                : setState(() {
                    if (widget.capture != null) _moveSides(t);
                    _setType(t);
                  })),
        if (_reading || _receipt != null) _receiptAnswer(context),
        if (widget.sms != null) Text(hideDigits(widget.sms!.body), style: Theme.of(context).textTheme.bodySmall),
        if (widget.capture?.other case final other? when _type == TxType.transfer)
          Text(hideDigits(other.sms.body), style: Theme.of(context).textTheme.bodySmall),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: MoneyField(_amount, _currency, onChanged: (_) => setState(_amountChanged), large: true, autofocus: fresh, showCurrency: false,
              // A repeat keeps no photo.
              suffix: isNew && _type == TxType.expense && _repeat == null
                  ? IconButton(
                      tooltip: 'Fill in from a receipt photo'.tr(),
                      onPressed: _reading ? null : () => _receiptPhoto.choose(context, ref),
                      icon: const Icon(Icons.photo_camera_outlined))
                  : null)),
          const SizedBox(width: 8),
          SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
        ]),
        if (converted != null)
          Text('{amount} in {account}'.tr({'amount': formatMoney(converted, account!.currency), 'account': account.name.tr()}),
              style: Theme.of(context).textTheme.bodySmall),
        if (_type != TxType.transfer)
          CategoryField(
            categories: [
              for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
                if (c.isIncome == _type.isIncome) c,
            ],
            selected: _categoryId,
            often: _often,
            onNew: () => newCategory(context, isIncome: _type.isIncome),
            onMove: _type == TxType.expense && widget.repeat == null ? _move : null,
            onChanged: (id) {
              setState(() {
                _categoryId = id;
                _categoryTouched = true;
              });
              if (_type == TxType.expense && _picture == 'transfer') _askTransfer();
            },
          ),
        if (_asksPaidBack)
          Text('Save, then choose what it paid back. It is taken off that spending and is not income.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        AccountField(
          label: _type == TxType.transfer ? 'From account'.tr() : 'Account'.tr(),
          selected: _accountId,
          accounts: accounts,
          none: _mayHaveNone ? 'No account'.tr() : null,
          onChanged: (v) => setState(() {
            // Follow the account's currency unless another was chosen.
            if (_currency == account?.currency) _currency = _account(v)?.currency ?? _currency;
            _accountId = v;
          }),
        ),
        if (_type == TxType.transfer)
          AccountField(
              label: 'To account'.tr(),
              selected: _toAccountId,
              accounts: accounts,
              onChanged: (v) => setState(() => _toAccountId = v)),
        if (_type == TxType.transfer)
          TextInput(_title, 'Title (optional)'.tr(), onChanged: (_) => _suggest())
        else
          LogoField(_title, 'Title or merchant'.tr(), categoryEmoji[_picture] ?? categoryEmoji['other']!,
              // Money sent is mostly to a person, whose name stays here.
              offer: _repeat != null || _picture != 'transfer',
              plain: (name) =>
                  _repeat == null && (isPlainName(name, isIncome: _type.isIncome) || picturesFor(name, isIncome: false).contains('transfer')),
              onChanged: (_) => _suggest()),
        DateField(_date, (d) => setState(() => (_date = d, _dateTouched = true))),
        if (widget.edit case final e? when e.type.isExpense || e.type.isIncome) _refund(e),
        if (widget.edit case final e? when _mayAddAgain)
          OutlinedButton.icon(onPressed: () => _addAgain(e), icon: const Icon(Icons.replay), label: Text('Add again'.tr())),
        if (sent) ...fee,
        if (widget.repeat != null || picture == 'subscription') ...repeats,
        if (_learned() != null)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Remember for messages with “{phrase}”'.tr({'phrase': widget.capture!.phrase})),
              subtitle: Text('Keeps the kind, account and category you changed'.tr()),
              value: _remember,
              onChanged: (v) => setState(() => _remember = v)),
        MoreOptions(
          open: widget.edit != null && (widget.edit!.note.isNotEmpty || widget.edit!.uncounted || _photo != null || _parts.isNotEmpty || _tags.isNotEmpty),
          children: [
            if (isNew && _type != TxType.transfer)
              TextField(
                onChanged: _quick,
                decoration: InputDecoration(
                    labelText: 'Type it: coffee 85'.tr(), prefixIcon: const Icon(Icons.edit_note)),
              ),
            // A repeat posts many transactions, and these belong to one.
            if (_repeat == null) ...[
              if (_type != TxType.transfer)
                PartsField(_parts,
                    currency: _currency,
                    total: parsed == null ? null : parsed - owed,
                    categories: [
                      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
                        if (c.isIncome == _type.isIncome) c,
                    ],
                    often: _often,
                    onChanged: () => setState(() {})),
              if (_canShare) PeopleField(_people, currency: _currency, total: parsed, onChanged: () => setState(() {})),
              TagsField(_tags, onChanged: () => setState(() {})),
            ],
            TextInput(_note, 'Note'.tr(), lines: 3),
            if (!sent) ...fee,
            if (_repeat == null)
              PhotoField(_photo, _setPhoto,
                  onOriginal: (o) => _original = o, onRead: _type == TxType.expense && !_reading ? _readPhoto : null),
            if (_repeat == null && _type != TxType.transfer)
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Leave out of totals'.tr()),
                  subtitle: Text('Not in spending, income or budgets. The balance still changes'.tr()),
                  value: _uncounted,
                  onChanged: (v) => setState(() => _uncounted = v)),
            if (_mayBeShortcut)
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Save as a shortcut'.tr()),
                  subtitle: Text('Adds it again with one tap'.tr()),
                  value: _shortcut,
                  onChanged: (v) => setState(() => _shortcut = v)),
            if (widget.repeat == null && picture != 'subscription') ...repeats,
          ],
        ),
      ],
    );
  }
}
