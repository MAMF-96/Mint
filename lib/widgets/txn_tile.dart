import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../screens/quick_entry_sheet.dart';
import 'common.dart';
import 'theme.dart';

class TxnTile extends ConsumerWidget {
  const TxnTile(this.t, {super.key, this.showDate = false});
  final Txn t;
  final bool showDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = {for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) a.id: a.name};
    final category =
        (ref.watch(categoriesProvider).value ?? const []).where((c) => c.id == t.categoryId).firstOrNull;
    final text = Theme.of(context).textTheme;
    final account = accounts[t.accountId] ?? 'No account';
    final mark = switch (t.type) {
      TxType.transfer => const Mark(('🔄', Color(0xFF0A7EA4))),
      TxType.advance || TxType.repayment => Mark.category('staff'),
      TxType.debtIn || TxType.debtOut => const Mark(('🤝', Color(0xFFF59E0B))),
      _ => Mark.category(category?.icon),
    };
    final signed = t.type == TxType.transfer ? t.amount : (t.type.isOut ? -t.amount : t.amount);
    final colors = context.series;
    return InkWell(
      onTap: () => openTxn(context, ref, t),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          mark,
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text(t.title.isNotEmpty ? t.title : category?.name ?? t.type.label,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyLarge),
              Text(category?.name ?? t.type.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
              Row(children: [
                Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        color: t.accountId == null ? context.otherSeries : colors[t.accountId! % colors.length],
                        shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(
                        t.type == TxType.transfer ? '$account to ${accounts[t.toAccountId] ?? '?'}' : account,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall)),
              ]),
            ]),
          ),
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 2, children: [
            RowMoney(formatMoney(signed, t.currency, sign: t.type != TxType.transfer),
                color: t.type.isOut ? null : context.gain),
            if (showDate) Text(pastDay(t.date, ref.watch(todayProvider)), style: text.bodySmall),
          ]),
        ]),
      ),
    );
  }
}

/// Plain transactions open for editing. Ones created by a debt or the staff
/// ledger can only be deleted here, so both sides stay in step.
Future<void> openTxn(BuildContext context, WidgetRef ref, Txn t) async {
  final linked = t.debtId != null || t.employeeId != null || t.settlementId != null || t.staffEntryId != null;
  if (!linked) return showSheet(context, QuickEntrySheet(edit: t));
  final effect = t.settlementId != null
      ? 'The settlement it belongs to will be undone.'
      : t.staffEntryId != null
          ? 'The ledger entry it belongs to, with its settlements, will be deleted too.'
          : t.debtId != null
              ? 'The debt will be recalculated.'
              : 'This is a net salary payment. Settlements made with it stay; undo those from the employee.';
  if (await confirm(context, 'Delete "${t.title}"?', '${formatMoney(t.amount, t.currency)} · ${t.type.label}. $effect')) {
    await ref.read(ledgerProvider).deleteTxn(t);
  }
}
