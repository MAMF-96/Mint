import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';

/// Asks on Home whether money that a bank message says was sent went to another
/// account of the user. One at a time, the newest first.
class TransferQuestion extends ConsumerStatefulWidget {
  const TransferQuestion({super.key});
  @override
  ConsumerState<TransferQuestion> createState() => _TransferQuestionState();
}

class _TransferQuestionState extends ConsumerState<TransferQuestion> {
  bool _busy = false;

  Future<void> _answer(Txn t, Account? to) => guarded(context, () async {
        setState(() => _busy = true);
        try {
          await ref.read(captureProvider).answerTransfer(t, to, ref.read(ratesProvider));
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        if (mounted) toast(context, (to == null ? 'It stays an expense.' : 'Recorded as a transfer.').tr());
      });

  Future<void> _choose(Txn t, Account? likely) async {
    final to = await showSheet<Account>(context, _WhereTo(from: t.accountId!, likely: likely));
    if (to != null && mounted) await _answer(t, to);
  }

  @override
  Widget build(BuildContext context) {
    final questions = ref.watch(transferQuestionsProvider);
    if (questions.isEmpty) return const SizedBox.shrink();
    final (:txn, :likely) = questions.first;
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
            Text('{amount} left {account} on {date}'.tr({
              'amount': formatMoney(txn.amount, txn.currency),
              'account': from?.name.tr() ?? '',
              'date': shortDate(txn.date),
            })),
            if (txn.title.isNotEmpty) Text('To {account}'.tr({'account': txn.title}), style: text.bodySmall),
            if (likely != null)
              Text('The same amount reached {account}.'.tr({'account': likely.name.tr()}), style: text.bodySmall),
            Row(spacing: 8, children: [
              Expanded(
                  child: OutlinedButton(onPressed: _busy ? null : () => _answer(txn, null), child: Text('No'.tr()))),
              Expanded(
                  child: FilledButton(
                      onPressed: _busy ? null : () => _choose(txn, likely), child: Text('Yes, choose where to'.tr(), textAlign: TextAlign.center))),
            ]),
            if (questions.length > 1)
              Text(trCount(questions.length - 1, '1 more after this', '{n} more after this'), style: text.bodySmall),
          ]),
        ),
      ),
    );
  }
}

class _WhereTo extends ConsumerWidget {
  const _WhereTo({required this.from, this.likely});
  final int from;
  final Account? likely;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = [
      for (final a in ref.watch(accountsProvider).value ?? const <Account>[])
        if (!a.archived && a.id != from) a,
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text('Which account did it go to?'.tr(), style: Theme.of(context).textTheme.headlineSmall)),
          Card(
            child: Column(children: divided([
              for (final a in [...open.where((a) => a.id == likely?.id), ...open.where((a) => a.id != likely?.id)])
                ListTile(
                    leading: Mark(accountEmoji[a.type]!, name: a.name),
                    title: Text(a.name.tr()),
                    subtitle: Text(a.id == likely?.id ? 'The same amount arrived here'.tr() : a.type.label),
                    onTap: () => Navigator.pop(context, a)),
              ListTile(
                  leading: const Icon(Icons.add),
                  title: Text('A new account'.tr()),
                  // The question is still there when it is made.
                  onTap: () {
                    Navigator.pop(context);
                    showSheet<void>(context, const AccountSheet());
                  }),
            ])),
          ),
        ]),
      ),
    );
  }
}
