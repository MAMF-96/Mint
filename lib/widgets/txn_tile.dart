import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../screens/quick_entry_sheet.dart';
import 'common.dart';
import 'theme.dart';

class TxnTile extends ConsumerWidget {
  const TxnTile(this.t, {super.key, this.showDate = false, this.selected, this.onTap, this.onLongPress});
  final Txn t;
  final bool showDate;

  /// Shows a checkbox in place of the picture. Null when not choosing.
  final bool? selected;

  /// Instead of opening the transaction.
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(accountsProvider).value ?? const <Account>[];
    final accounts = {for (final a in all) a.id: a.name.tr()};
    final category =
        (ref.watch(categoriesProvider).value ?? const []).where((c) => c.id == t.categoryId && (t.type.isExpense || t.type.isIncome)).firstOrNull;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final account = accounts[t.accountId] ?? 'No account'.tr();
    final mark = switch (t.type) {
      TxType.transfer => Mark(transferLook(all.where((a) => a.id == t.toAccountId).firstOrNull?.type)),
      TxType.debtIn || TxType.debtOut => Mark(const ('🤝', Color(0xFFF59E0B)), name: t.title),
      _ when isAdjustment(t) => const Mark(adjustmentLook),
      TxType.circleIn || TxType.circleOut => const Mark(circleLook),
      _ => Mark.category(category?.icon, name: t.title),
    };
    final signed = t.type == TxType.transfer ? t.amount : (t.type.isOut ? -t.amount : t.amount);
    final colors = context.series;
    final parts = ref.watch(partsProvider.select((s) => (s.value ?? const <TxnPart>[]).where((p) => p.txnId == t.id).length));
    final tagged = ref.watch(txnTagsProvider.select((s) => s.value?[t.id]?.join(','))) ?? '';
    final tags = tagged.isEmpty
        ? const <String>[]
        : [for (final tag in ref.watch(tagsProvider).value ?? const <Tag>[]) if (tagged.split(',').contains('${tag.id}')) '#${tag.name}'];
    final receipt = ref.watch(photoIdsProvider.select((s) => s.value?.contains(t.id) ?? false));
    // Few tiles have one, so the names are only looked up for those.
    final links = [
      for (final r in ref.watch(refundsProvider).value ?? const <Refund>[]) if (r.refundId == t.id || r.expenseId == t.id) r,
    ];
    final String? linked;
    if (links.isEmpty) {
      linked = t.uncounted ? 'Not in totals'.tr() : null;
    } else if (t.type.isExpense) {
      linked = 'Your share: {amount}'.tr({'amount': formatMoney(t.amount - links.fold(0, (s, r) => s + r.amount), t.currency)});
    } else {
      final paid = (ref.watch(historyProvider).value ?? const <Txn>[]).where((x) => x.id == links.first.expenseId).firstOrNull;
      final name = paid == null || paid.title.isNotEmpty
          ? shownTitle(paid?.title ?? '')
          : (ref.watch(categoriesProvider).value ?? const <Category>[]).where((c) => c.id == paid.categoryId).firstOrNull?.name.tr() ?? '';
      linked = links.length > 1 || name.isEmpty ? 'Refund'.tr() : 'Refund for {name}'.tr({'name': name});
    }
    return MergeSemantics(child: Semantics(
        checked: selected,
        child: InkWell(
      onTap: onTap ?? () => openTxn(context, ref, t),
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          selected == null
              ? mark
              : SizedBox.square(
                  dimension: 44, child: ExcludeSemantics(child: IgnorePointer(child: Checkbox(value: selected, onChanged: (_) {})))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Row(spacing: 4, children: [
                Flexible(
                    child: Text(t.title.isNotEmpty ? shownTitle(t.title) : category?.name.tr() ?? t.type.label,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyLarge)),
                if (receipt)
                  Icon(Icons.attach_file, size: 16, semanticLabel: 'Has a receipt'.tr(),
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
              ]),
              Text([
                if (!isAdjustment(t)) '${category?.name.tr() ?? t.type.label}${parts == 0 ? '' : ltr(' +$parts')}',
                if (links.isEmpty) ?linked,
                if (t.fee > 0) 'With a fee of {fee}'.tr({'fee': formatMoney(t.fee, t.currency)}),
                ...tags,
              ].join(' · '), maxLines: linked == null && tags.isEmpty && t.fee == 0 ? 1 : 2,
                  overflow: TextOverflow.ellipsis, style: text.bodySmall),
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
                        t.type != TxType.transfer
                            ? account
                            : isAssetMove(t)
                                ? accounts[t.accountId ?? t.toAccountId] ?? 'No account'.tr()
                                : '{from} to {to}'.tr({'from': account, 'to': accounts[t.toAccountId] ?? '?'}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall)),
              ]),
              if (links.isNotEmpty && linked != null)
                Container(
                  margin: const EdgeInsets.only(top: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: ShapeDecoration(color: scheme.primaryContainer, shape: const StadiumBorder()),
                  child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                    Icon(t.type.isExpense ? Icons.keyboard_return : Icons.link, size: 14, color: scheme.onPrimaryContainer),
                    Flexible(
                        child: Text(linked,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(color: scheme.onPrimaryContainer))),
                  ]),
                ),
            ]),
          ),
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 2, children: [
            RowMoney(formatMoney(signed, t.currency, sign: t.type != TxType.transfer),
                // Not what was spent or earned: the note below the name says that.
                color: links.isNotEmpty ? scheme.onSurfaceVariant : t.type.isOut ? null : context.gain),
            if (showDate) Text(pastDay(t.date, ref.watch(todayProvider)), style: text.bodySmall),
          ]),
        ]),
      ),
    )));
  }
}

/// Money that bought an asset or came from selling one: a transfer with one side.
bool isAssetMove(Txn t) => t.type == TxType.transfer && (t.accountId == null || t.toAccountId == null);

/// Plain transactions open for editing. Ones created by a debt or a gam'eya can only be
/// deleted here, so both sides stay in step.
Future<void> openTxn(BuildContext context, WidgetRef ref, Txn t) async {
  if (isAssetMove(t)) {
    if (await confirm(context, 'Delete "{name}"?'.tr({'name': t.title}),
        'The account balance changes back. The asset does not, so correct it in Wealth.'.tr())) {
      await ref.read(ledgerProvider).deleteTxn(t);
    }
    return;
  }
  if (t.debtId == null && t.circleId == null) return showSheet(context, QuickEntrySheet(edit: t));
  if (await confirm(context, 'Delete "{name}"?'.tr({'name': t.title}),
      (t.debtId == null
              ? "{amount} · {type}. The gam'eya will be recalculated."
              : '{amount} · {type}. The debt will be recalculated.')
          .tr({'amount': formatMoney(t.amount, t.currency), 'type': t.type.label}))) {
    await ref.read(ledgerProvider).deleteTxn(t);
  }
}
