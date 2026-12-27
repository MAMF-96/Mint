import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/text_parser.dart';
import '../widgets/common.dart';
import 'quick_entry_sheet.dart';

/// Bank messages waiting for approval. Nothing is added without a tap.
class SmsReviewScreen extends ConsumerWidget {
  const SmsReviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(pendingSmsProvider).value ?? const [];
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final parsed = [for (final s in items) if (parseBankSms(s.body) case final p?) (s, p)];
    final matched = [
      for (final (s, p) in parsed) if (matchAccount(accounts, p.cardDigits) case final a?) (s, p, a),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Bank messages')),
      body: parsed.isEmpty
          ? const EmptyHint('All caught up. New bank messages appear here when you open Mint.')
          : ListView(padding: pagePadding, children: [
              if (matched.isNotEmpty)
                FilledButton.tonal(
                  onPressed: () => guarded(context, () => _addAll(ref, matched)),
                  child: Text('Add ${matched.length} matched to an account'),
                )
              else
                const Text('Tip: add the last 4 digits of your card to its account, and messages are matched for you.'),
              gap,
              for (final (s, p) in parsed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                        Row(children: [
                          Expanded(
                              child: Text(p.merchant.isEmpty ? s.sender : p.merchant,
                                  style: Theme.of(context).textTheme.titleMedium)),
                          Text(formatMoney(p.isIncome ? p.amount : -p.amount, p.currency, sign: true),
                              style: Theme.of(context).textTheme.titleMedium),
                        ]),
                        Text(
                            '${shortDate(s.date)} · ${matchAccount(accounts, p.cardDigits)?.name ?? (p.cardDigits == null ? 'No card number' : 'Card ${p.cardDigits}, not matched')}',
                            style: Theme.of(context).textTheme.bodySmall),
                        Text(s.body, maxLines: 3, overflow: TextOverflow.ellipsis),
                        Row(spacing: 8, children: [
                          Expanded(
                              child: OutlinedButton(
                                  onPressed: () =>
                                      ref.read(dbProvider).settingsDao.setSmsStatus(s.key, SmsStatus.ignored),
                                  child: const Text('Ignore'))),
                          Expanded(
                              child: FilledButton(
                                  onPressed: () => showSheet(context, QuickEntrySheet(sms: s)),
                                  child: const Text('Review'))),
                        ]),
                      ]),
                    ),
                  ),
                ),
            ]),
    );
  }

  Future<void> _addAll(WidgetRef ref, List<(SmsItem, BankSms, Account)> items) async {
    final db = ref.read(dbProvider);
    final ledger = ref.read(ledgerProvider);
    final rates = ref.read(ratesProvider);
    final categories = ref.read(categoriesProvider).value ?? const <Category>[];
    final skipped = <String>{};
    for (final (s, p, account) in items) {
      try {
        await db.transaction(() async {
          await ledger.saveTxn(
            workspaceId: account.workspaceId,
            type: p.isIncome ? TxType.income : TxType.expense,
            amount: p.amount,
            currency: p.currency,
            account: account,
            categoryId: await ledger.suggestCategory(account.workspaceId, p.merchant, categories, isIncome: p.isIncome),
            date: s.date,
            title: p.merchant,
            rates: rates,
          );
          await db.settingsDao.setSmsStatus(s.key, SmsStatus.imported);
        });
      } on RuleException catch (e) {
        skipped.add(e.message);
      }
    }
    if (skipped.isNotEmpty) throw RuleException('Some messages were left: ${skipped.join(' ')}');
  }
}
