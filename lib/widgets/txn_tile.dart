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
    final scheme = Theme.of(context).colorScheme;
    final account = accounts[t.accountId] ?? 'No account';
    final icon = switch (t.type) {
      TxType.transfer => Icons.swap_horiz,
      TxType.advance || TxType.repayment => Icons.groups_outlined,
      TxType.debtIn || TxType.debtOut => Icons.handshake_outlined,
      _ => categoryIcon(category?.icon),
    };
    final signed = t.type == TxType.transfer ? t.amount : (t.type.isOut ? -t.amount : t.amount);
    return ListTile(
      leading: CircleAvatar(
          backgroundColor: scheme.surfaceContainerHighest, foregroundColor: scheme.onSurfaceVariant, child: Icon(icon, size: 20)),
      title: Text(t.title.isNotEmpty ? t.title : category?.name ?? t.type.label,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
          [
            if (showDate) shortDate(t.date),
            t.type == TxType.transfer
                ? '$account to ${accounts[t.toAccountId] ?? '?'}'
                : [category?.name ?? t.type.label, account].join(' · '),
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
      trailing: RowMoney(formatMoney(signed, t.currency, sign: t.type != TxType.transfer),
          color: t.type.isOut ? null : scheme.primary),
      onTap: () => openTxn(context, ref, t),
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
