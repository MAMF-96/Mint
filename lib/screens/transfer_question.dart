import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../services/capture.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'quick_entry_sheet.dart';
import 'refund_sheets.dart';

/// Asks on Home which account bank messages are about, when Mint had to guess it.
class AccountQuestionCard extends ConsumerStatefulWidget {
  const AccountQuestionCard({super.key});
  @override
  ConsumerState<AccountQuestionCard> createState() => _AccountQuestionCardState();
}

class _AccountQuestionCardState extends ConsumerState<AccountQuestionCard> {
  bool _busy = false;

  Future<void> _answer(AccountQuestion q, Account account) => guarded(context, () async {
        setState(() => _busy = true);
        final bool learned;
        try {
          learned = await ref.read(captureProvider).answerAccount([for (final t in q.txns) t.id], q.key, account, ref.read(ratesProvider));
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        if (mounted) toast(context, (learned ? 'Done. The next ones go to {account}.' : 'Recorded in {account}.').tr({'account': account.name.tr()}));
      });

  Future<void> _choose(AccountQuestion q) async {
    final account = await showSheet<Account>(
        context, _WhichAccount(title: 'Which account is it?', digits: q.key.startsWith('#') ? q.key.substring(1) : ''));
    if (account != null && mounted) await _answer(q, account);
  }

  @override
  Widget build(BuildContext context) {
    final q = ref.watch(accountQuestionsProvider).firstOrNull;
    if (q == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme, t = q.txns.first;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
            Text(
                q.key.startsWith('#')
                    ? 'Which account is number {digits}?'.tr({'digits': '\u2066••${q.key.substring(1)}\u2069'})
                    : 'Which account is this from?'.tr(),
                style: text.titleMedium),
            Text([formatMoney(t.amount, t.currency), if (t.title.isNotEmpty) t.title, shortDate(t.date)].join(' · ')),
            Text(
                trCount(q.txns.length, 'Recorded in {account} for now. Choose once and Mint remembers.',
                    '{n} payments are recorded in {account} for now. Choose once and Mint remembers.',
                    {'account': ref.watch(accountsProvider).value?.where((a) => a.id == t.accountId).firstOrNull?.name.tr() ?? ''}),
                style: text.bodySmall),
            Row(spacing: 8, children: [
              Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _choose(q), child: Text('Another one'.tr(), textAlign: TextAlign.center))),
              Expanded(
                  child: FilledButton(
                      onPressed: _busy ? null : () => _answer(q, q.likely),
                      child: Text('It is {account}'.tr({'account': q.likely.name.tr()}), textAlign: TextAlign.center))),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Asks on Home whether money in a bank message moved between the user's own
/// accounts. One at a time, the newest first.
class TransferQuestion extends ConsumerStatefulWidget {
  const TransferQuestion({super.key});
  @override
  ConsumerState<TransferQuestion> createState() => _TransferQuestionState();
}

class _TransferQuestionState extends ConsumerState<TransferQuestion> {
  bool _busy = false;
  int _at = 0;

  Future<void> _answer(Txn t, Account? to) => guarded(context, () async {
        setState(() => _busy = true);
        try {
          await ref.read(captureProvider).answerTransfer(t, to, ref.read(ratesProvider));
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        if (!mounted) return;
        toast(context, (to != null ? 'Recorded as a transfer.' : t.type == TxType.income ? 'It stays income.' : 'It stays an expense.').tr());
      });

  Future<void> _choose(Txn t, Account? likely) async {
    final to = await showSheet<Account>(context, _WhichAccount(about: t, likely: likely));
    if (to != null && mounted) await _answer(t, to);
  }

  Future<void> _no(Txn t) async {
    if (t.type == TxType.expense) return _answer(t, null);
    final open = await showSheet<Widget Function()>(context, _WhatWasIt(t));
    if (open == null || !mounted) return;
    await _answer(t, null);
    final next = open();
    if (mounted && next is! SizedBox) await showSheet<void>(context, next);
  }

  @override
  Widget build(BuildContext context) {
    final questions = ref.watch(transferQuestionsProvider);
    if (questions.isEmpty) return const SizedBox.shrink();
    final (:txn, :likely) = questions[_at % questions.length];
    final came = txn.type == TxType.income;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final from = accounts.where((a) => a.id == txn.accountId).firstOrNull;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
            Text('Was this between your accounts?'.tr(), style: text.titleMedium),
            Text((came ? '{amount} reached {account} on {date}' : '{amount} left {account} on {date}').tr({
              'amount': formatMoney(txn.amount, txn.currency),
              'account': from?.name.tr() ?? '',
              'date': shortDate(txn.date),
            })),
            if (txn.title.isNotEmpty) Text((came ? 'From {account}' : 'To {account}').tr({'account': txn.title}), style: text.bodySmall),
            if (likely != null)
              Text((came ? 'The same amount left {account}.' : 'The same amount reached {account}.').tr({'account': likely.name.tr()}), style: text.bodySmall),
            Row(spacing: 8, children: [
              Expanded(
                  child: OutlinedButton(onPressed: _busy ? null : () => _no(txn), child: Text('No'.tr()))),
              Expanded(
                  child: FilledButton(
                      onPressed: _busy ? null : () => _choose(txn, likely), child: Text((came ? 'Yes, choose where from' : 'Yes, choose where to').tr(), textAlign: TextAlign.center))),
            ]),
            if (questions.length > 1)
              TextButton(
                  onPressed: _busy ? null : () => setState(() => _at = (_at + 1) % questions.length),
                  child: Text(trCount(questions.length - 1, 'Skip, 1 more', 'Skip, {n} more'))),
          ]),
        ),
      ),
    );
  }
}

/// What money that came in was, if not a transfer. Answers with what to open next.
class _WhatWasIt extends StatelessWidget {
  const _WhatWasIt(this.income);
  final Txn income;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('What was it, then?'.tr(), style: Theme.of(context).textTheme.headlineSmall)),
            for (final (mark, title, note, next) in <((String, Color), String, String, Widget Function())>[
              (('↩️', const Color(0xFF8B5CF6)), 'Money paid back to me', 'A refund, or a friend paying their share. Choose what it was for, so it is not income.',
                  () => RefundLinkSheet(income)),
              (('🏷️', const Color(0xFF10B981)), 'Choose a category', 'Salary, work, a gift or anything else', () => QuickEntrySheet(edit: income)),
              (('💵', const Color(0xFF3B82F6)), 'Leave it as income', 'You can change it later', () => const SizedBox()),
            ])
              ListTile(
                  leading: Mark(mark),
                  title: Text(title.tr()),
                  subtitle: Text(note.tr()),
                  onTap: () => Navigator.pop(context, next)),
            const SizedBox(height: 12),
          ]),
        ),
      );
}

class _WhichAccount extends ConsumerWidget {
  const _WhichAccount({this.about, this.likely, this.title, this.digits = ''});

  /// The transfer whose other end is asked for, or null for the account of a bank message.
  final Txn? about;
  final String? title;

  /// The card number of a new account.
  final String digits;
  final Account? likely;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final came = about?.type == TxType.income;
    final open = [
      for (final a in ref.watch(accountsProvider).value ?? const <Account>[])
        if (!a.archived && a.id != about?.accountId && (about != null || a.type != AccountType.cash)) a,
    ];
    final own = (ref.watch(accountsProvider).value ?? const <Account>[]).where((a) => a.id == about?.accountId).firstOrNull;
    if (own != null && ref.watch(settingsProvider).oneBank.contains(about!.id)) open.retainWhere((a) => a.id == likely?.id || mayShareBank(own, a));
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text((title ?? (came ? 'Which account did it come from?' : 'Which account did it go to?')).tr(), style: Theme.of(context).textTheme.headlineSmall)),
          Card(
            child: Column(children: divided([
              for (final a in [...open.where((a) => a.id == likely?.id), ...open.where((a) => a.id != likely?.id)])
                ListTile(
                    leading: Mark(accountEmoji[a.type]!, name: a.name),
                    title: Text(a.name.tr()),
                    subtitle: Text(a.id == likely?.id ? (came ? 'The same amount left here' : 'The same amount arrived here').tr() : a.type.label),
                    onTap: () => Navigator.pop(context, a)),
              ListTile(
                  leading: const Icon(Icons.add),
                  title: Text('A new account'.tr()),
                  // The question is still there when it is made.
                  onTap: () {
                    Navigator.pop(context);
                    showSheet<void>(context, AccountSheet(digits: digits));
                  }),
            ])),
          ),
        ]),
      ),
    );
  }
}
