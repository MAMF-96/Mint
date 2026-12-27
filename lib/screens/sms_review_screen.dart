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
class SmsReviewScreen extends ConsumerStatefulWidget {
  const SmsReviewScreen({super.key});
  @override
  ConsumerState<SmsReviewScreen> createState() => _SmsReviewScreenState();
}

class _SmsReviewScreenState extends ConsumerState<SmsReviewScreen> {
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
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
                  onPressed: _adding ? null : () => guarded(context, () => _addAll(matched)),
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
                        Text(hideDigits(s.body), maxLines: 3, overflow: TextOverflow.ellipsis),
                        Row(spacing: 8, children: [
                          Expanded(
                              child: OutlinedButton(
                                  onPressed: () async {
                                    final dao = ref.read(dbProvider).settingsDao;
                                    if (await confirm(context, 'Ignore this message?', 'It will not be offered again.',
                                        action: 'Ignore')) {
                                      await dao.setSmsStatus(s.key, SmsStatus.ignored);
                                    }
                                  },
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

  Future<void> _addAll(List<(SmsItem, BankSms, Account)> items) async {
    final repo = ref.read(settingsRepoProvider);
    final rates = ref.read(ratesProvider);
    final categories = ref.read(categoriesProvider).value ?? const <Category>[];
    final skipped = <String>{};
    setState(() => _adding = true);
    try {
      for (final (s, p, account) in items) {
        try {
          await repo.importSms(s, p, account, categories, rates);
        } on RuleException catch (e) {
          skipped.add(e.message);
        }
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
    if (skipped.isNotEmpty) throw RuleException('Some messages were left: ${skipped.join(' ')}');
  }
}
