import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../repositories/capture_repository.dart';
import '../repositories/ledger_repository.dart';
import '../repositories/settings_repository.dart';
import '../services/capture.dart';
import '../services/text_parser.dart' show saysNotYet;
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'capture_rules_screen.dart';
import 'quick_entry_sheet.dart';

/// Bank messages waiting for approval. Nothing here is added without a tap.
class SmsReviewScreen extends ConsumerStatefulWidget {
  const SmsReviewScreen({super.key});

  static bool isOpen = false;

  @override
  ConsumerState<SmsReviewScreen> createState() => _SmsReviewScreenState();
}

class _SmsReviewScreenState extends ConsumerState<SmsReviewScreen> {
  bool _adding = false;

  /// Messages the user said are not one transfer.
  final _apart = <String>{};

  /// The newest balance each bank told in the messages handled here.
  final _told = <int, ToldBalance>{};

  @override
  void initState() {
    super.initState();
    SmsReviewScreen.isOpen = true;
  }

  @override
  void dispose() {
    SmsReviewScreen.isOpen = false;
    super.dispose();
  }

  List<Account> get _accounts => ref.read(accountsProvider).value ?? const [];

  /// Safe to add in bulk. Any app can post a notification, so those are looked at one by one.
  static bool _isClear(Capture c) => c.isCertain && !c.isDuplicate && c.sms.app == null && c.other?.sms.app == null;

  List<Capture> _read(List<SmsItem> items) => readCaptures(
        items: items,
        accounts: _accounts,
        rules: ref.read(captureRulesProvider).value ?? const [],
        txns: ref.read(historyProvider).value ?? const [],
        apart: _apart,
        asked: ref.read(settingsProvider).askTransfers,
        senders: ref.read(settingsProvider).smsSenders,
      );

  @override
  Widget build(BuildContext context) {
    for (final p in [accountsProvider, captureRulesProvider, historyProvider]) {
      ref.watch(p);
    }
    ref.watch(settingsProvider.select((s) => '${s.askTransfers}${s.smsSenders}'));
    final captures = _read(ref.watch(pendingSmsProvider).value ?? const []);
    final certain = [for (final c in captures) if (_isClear(c)) c];
    final matched = captures.any((c) => c.matched != null || c.account != null);
    return Scaffold(
      appBar: AppBar(title: Text('Bank messages'.tr()), actions: [
        IconButton(
            tooltip: 'Keywords'.tr(), onPressed: () => openCaptureRules(context), icon: const Icon(Icons.rule)),
      ]),
      body: captures.isEmpty
          ? EmptyHint('All caught up. New bank messages appear here when you open Mint.'.tr())
          : ListView(padding: pagePadding, children: [
              if (certain.isNotEmpty)
                FilledButton.tonal(
                  onPressed: _adding ? null : () => guarded(context, () => _addAll(captures)),
                  child: Text('Add {n} that are clear'.tr({'n': certain.length})),
                )
              else if (!matched)
                Text('Tip: add the last 4 digits of your card to its account, and messages are matched for you.'.tr()),
              for (final d in {
                for (final c in captures)
                  for (final x in [c, ?c.other])
                    if (accountKey(x) case final k? when k.startsWith('#') && matchAccount(_accounts, k.substring(1)) == null)
                      k.substring(1),
              })
                Notice(
                    icon: Icons.credit_card,
                    text: 'Which account is the card or account ending in {digits}?'.tr({'digits': d}),
                    onTap: () => showSheet<void>(context, _DigitsSheet(d))),
              gap,
              for (final c in captures)
                Padding(padding: const EdgeInsets.only(bottom: 12), child: Card(child: _card(context, c))),
            ]),
    );
  }

  Widget _card(BuildContext context, Capture c) {
    final p = c.parsed, s = c.sms;
    final text = Theme.of(context).textTheme;
    final amount = c.isTransfer
        ? formatMoney(p.amount, p.currency)
        : formatMoney(c.kind == CaptureKind.income ? p.amount : -p.amount, p.currency, sign: true);
    final unknown = p.cardDigits == null ? 'No card number'.tr() : 'Card {digits}, not matched'.tr({'digits': p.cardDigits!});
    final kind = switch (c) {
      Capture(isTransfer: true, :final account?, :final to?) =>
        'Transfer from {from} to {to}'.tr({'from': account.name.tr(), 'to': to.name.tr()}),
      Capture(isTransfer: true, :final account?) => 'Transfer from {from}. Choose where to.'.tr({'from': account.name.tr()}),
      Capture(isTransfer: true, :final to?) => 'Transfer to {to}. Choose where from.'.tr({'to': to.name.tr()}),
      Capture(isTransfer: true) => 'Transfer. Choose the accounts.'.tr(),
      _ => '${c.kind.label.tr()} · ${c.account?.name.tr() ?? unknown}',
    };
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
        Row(children: [
          Expanded(child: Text(c.phrase, style: text.titleMedium)),
          Text(amount, style: text.titleMedium),
        ]),
        Text([shortDate(s.date), if (s.app != null) s.sender, kind].join(' · '), style: text.bodySmall),
        if (!c.kindSure && !c.isDuplicate) _Hint(Icons.help_outline, 'Check the kind before you add it.'.tr()),
        if (_waits(c) case final why?) _Hint(Icons.info_outline, why.tr()),
        if (c.other != null) _Hint(Icons.link, 'These two messages look like one transfer.'.tr()),
        _Body(s.body),
        if (c.other case final o?) _Body(o.sms.body),
        if (c.isDuplicate) ...[
          _Hint(Icons.content_copy, _sameAs(c)),
          _buttons(
            OutlinedButton(onPressed: () => _act(() => _same(c)), child: Text('Same one'.tr())),
            FilledButton(
                onPressed: _adding ? null : () => c.isCertain ? _act(() => _add(c)) : _review(c),
                child: Text('Add anyway'.tr())),
          ),
        ] else
          _buttons(
            OutlinedButton(onPressed: () => _act(() => _ignore(c)), child: Text('Ignore'.tr())),
            FilledButton(onPressed: () => _review(c), child: Text('Review'.tr())),
          ),
        if (c.other case final o?)
          TextButton(
              onPressed: () => setState(() => _apart.addAll([s.key, o.sms.key])),
              child: Text('Not the same transfer'.tr())),
        if (s.app case final app?)
          TextButton(onPressed: () => _act(() => _block(app, s.sender)), child: Text('Never read this app'.tr())),
      ]),
    );
  }

  /// Why a message was not recorded by itself, when the user can do something about it or wonders.
  static String? _waits(Capture c) => c.isDuplicate
      ? null
      : c.sms.app != null
          ? 'It waits because it came from an app, not by SMS.'
          : saysNotYet(c.sms.body)
              ? 'It waits because the money may not have moved.'
              : c.side == null
                  ? 'It waits because Mint does not know its account. Choose it once, and the next ones are recorded by themselves.'
                  : !c.sideSure
                      ? 'It waits because it does not clearly say that money moved.'
                      : null;

  /// Records what waited only for the account just chosen.
  static Future<void> _addClear(WidgetRef ref) =>
      ref.read(settingsRepoProvider).addClear(ref.read(settingsProvider), ref.workspaceId, ref.read(ratesProvider));

  Widget _buttons(Widget a, Widget b) => Row(spacing: 8, children: [Expanded(child: a), Expanded(child: b)]);

  String _sameAs(Capture c) {
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    if (c.sameAs case final t? when c.isOtherEnd) {
      final from = _accounts.where((a) => a.id == t.accountId).firstOrNull?.name.tr() ?? '';
      return (t.type == TxType.income
              ? 'The same amount reached {account}, {date}. One transfer between your accounts?'
              : 'The same amount left {account}, {date}. One transfer between your accounts?')
          .tr({'account': from, 'date': shortDate(t.date)});
    }
    if (c.sameAs case final t?) {
      final name = t.title.isNotEmpty
          ? t.title
          : categories.where((x) => x.id == t.categoryId).firstOrNull?.name.tr() ?? t.type.label.tr();
      return 'Looks like “{name}”, {date}. Already added?'.tr({'name': name, 'date': shortDate(t.date)});
    }
    final m = c.sameAsMessage!;
    return 'Looks like the message from {name}, {date}. The same payment?'.tr({'name': m.sender, 'date': shortDate(m.date)});
  }

  Future<void> _act(Future<void> Function() action) => guarded(context, action);

  Future<void> _review(Capture c) async {
    Account? chosen;
    await showSheet(
        context,
        QuickEntrySheet(
            capture: c,
            onCaptured: (account, to) {
              // Without card digits, the user's choice says whose balance it is.
              chosen = c.parsed.isIncome ? to ?? account : account;
              _tell(c, c.matched ?? chosen);
              if (c.other case final o?) _tell(o, o.matched);
            }));
    if (!mounted) return;
    await _act(() async {
      if (chosen case final account?) {
        final learned = await ref.read(captureProvider).learnAccount(c, account);
        if (learned != null && mounted) {
          toast(context, 'Next messages with {name} go to {account} by themselves.'.tr({'name': learned, 'account': account.name.tr()}));
          await _addClear(ref);
        }
      }
      await _offerBalances();
    });
  }

  Future<void> _ignore(Capture c) async {
    final capture = ref.read(captureProvider), dao = ref.read(dbProvider).settingsDao;
    var always = false;
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, update) => AlertDialog(
          title: Text('Ignore this message?'.tr()),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('It will not be offered again.'.tr()),
              if (c.phrase.length > 1)
                CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text('Always ignore messages with “{phrase}”'.tr({'phrase': c.phrase})),
                    value: always,
                    onChanged: (v) => update(() => always = v!)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text('Cancel'.tr())),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text('Ignore'.tr())),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    if (always) {
      await capture.saveRule(CaptureRulesCompanion.insert(
          workspaceId: ref.workspaceId, phrase: c.phrase, kind: const Value(CaptureKind.ignore)),
          learnedFrom: c.side?.id);
    }
    await dao.ignoreSms([c.sms.key, ?c.other?.sms.key]);
    await _offerBalances();
  }

  Future<void> _block(String app, String label) async {
    if (await confirm(context, 'Never read {app}?'.tr({'app': label}),
        'Its waiting payments are deleted. You can allow it again under Keywords.'.tr(),
        action: 'Never read'.tr())) {
      await ref.read(captureProvider).blockApp(app, label);
    }
  }

  /// The payment is in Mint already, so its message is done with.
  Future<void> _same(Capture c) async {
    c.isOtherEnd
        ? await ref.read(captureProvider).answerTransfer(c.sameAs!, c.side, ref.read(ratesProvider))
        : await ref.read(dbProvider).settingsDao.ignoreSms([c.sms.key, ?c.other?.sms.key]);
    for (final s in [c, ?c.other]) {
      // The other message still has to be added, so its balance counts then.
      if (c.sameAsMessage == null) _tell(s, s.matched);
    }
    await _offerBalances();
  }

  Future<bool> _import(SettingsRepository repo, Capture c, List<Category> categories, Rates rates) async {
    final added = await repo.importSms(
        c.sms, c.parsed, c.account!, categories, rates,
        type: c.type, to: c.to, categoryId: c.categoryId, other: c.other?.sms, ask: !c.isTransfer && c.mayBeOwn);
    if (added) {
      _tell(c, c.matched ?? c.account);
      if (c.other case final o?) _tell(o, o.matched);
    }
    return added;
  }

  Future<void> _add(Capture c) async {
    setState(() => _adding = true);
    try {
      await _import(ref.read(settingsRepoProvider), c, ref.read(categoriesProvider).value ?? const [], ref.read(ratesProvider));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
    await _offerBalances();
  }

  Future<void> _addAll(List<Capture> captures) async {
    final failed = <String>{};
    var added = 0;
    setState(() => _adding = true);
    try {
      // Read out here: a stream that starts in a transaction holds it up, and the screen may close before the end.
      final repo = ref.read(settingsRepoProvider);
      final categories = ref.read(categoriesProvider).value ?? const <Category>[], rates = ref.read(ratesProvider);
      // Together, so the screens behind are worked out once and not after each.
      await ref.read(dbProvider).transaction(() async {
        for (final c in captures) {
          if (!_isClear(c)) continue;
          try {
            if (await _import(repo, c, categories, rates)) added++;
          } on RuleException catch (e) {
            failed.add(e.message);
          }
        }
      });
    } finally {
      if (mounted) setState(() => _adding = false);
    }
    if (!mounted) return;
    final same = captures.where((c) => c.isDuplicate).length;
    toast(context, [
      trCount(added, 'Added 1.', 'Added {n}.'),
      if (same > 0) trCount(same, '1 was left because it looks already added.', '{n} were left because they look already added.'),
    ].join(' '));
    await _offerBalances();
    if (failed.isNotEmpty) throw RuleException('Some messages were left: {why}'.tr({'why': failed.join(' ')}));
  }

  void _tell(Capture c, Account? account) {
    if (toldBalance(c.sms, c.parsed, account) case (final a, final told)?) {
      if (_told[a.id]?.at.isAfter(told.at) != true) _told[a.id] = told;
    }
  }

  /// Offers to correct each account whose bank tells another balance, once no
  /// message about it is waiting: those would move the balance again.
  Future<void> _offerBalances() async {
    if (_told.isEmpty) return;
    final capture = ref.read(captureProvider);
    final waiting = _read(await ref.read(dbProvider).settingsDao.watchPendingSms().first);
    final busy = {
      for (final c in waiting)
        for (final x in [c, ?c.other]) ...[x.matched?.id, x.account?.id, x.to?.id],
    };
    for (final id in _told.keys.where((id) => !busy.contains(id)).toList()) {
      final told = _told.remove(id)!;
      final gap = await capture.balanceGap(id, told);
      if (gap == null || !mounted) continue;
      final currency = gap.account.currency;
      if (await confirm(
          context,
          'Correct the balance of {account}?'.tr({'account': gap.account.name.tr()}),
          'The bank says {bank}. Mint shows {mint}. Something may be missing, or the starting balance was off.'.tr({
            'bank': formatMoney(told.amount, currency),
            'mint': formatMoney(gap.current, currency),
          }),
          action: 'Correct it'.tr())) {
        await ref.read(ledgerProvider).correctBalance(gap.account, current: gap.current, target: told.amount);
      }
    }
  }
}

/// Says which account the last 4 digits in bank messages belong to.
class _DigitsSheet extends ConsumerWidget {
  const _DigitsSheet(this.digits);
  final String digits;

  @override
  Widget build(BuildContext context, WidgetRef ref) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text('Every message with {digits} will go to the account you choose.'.tr({'digits': digits})),
            ),
            for (final a in ref.watch(accountsProvider).value ?? const <Account>[])
              if (!a.archived && a.type != AccountType.cash)
                ListTile(
                    leading: Mark(accountEmoji[a.type]!, name: a.name),
                    title: Text(a.name.tr()),
                    subtitle: Text(a.type.label),
                    onTap: () => guarded(context, () async {
                          await ref.read(ledgerProvider).addDigits(a, digits);
                          await _SmsReviewScreenState._addClear(ref);
                          if (context.mounted) Navigator.pop(context);
                        })),
            ListTile(
                leading: const Icon(Icons.add),
                title: Text('A new account'.tr()),
                onTap: () {
                  Navigator.pop(context);
                  showSheet<void>(context, AccountSheet(digits: digits));
                }),
            const SizedBox(height: 12),
          ]),
        ),
      );
}

class _Hint extends StatelessWidget {
  const _Hint(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
      ]);
}

/// A message in its own direction, whatever the language of the app.
class _Body extends StatelessWidget {
  const _Body(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(hideDigits(text),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      textDirection: RegExp('[\u0621-\u064A]').hasMatch(text) ? TextDirection.rtl : TextDirection.ltr);
}
