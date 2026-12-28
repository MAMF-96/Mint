import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/providers.dart';

typedef Change = ({String name, String before, String after});

/// What the balance of [account] is now, and after [amount] is added to it.
/// Null when there is nothing to show.
Change? balanceChange(WidgetRef ref, Account? account, int? amount, String currency) {
  if (account == null || amount == null || amount == 0) return null;
  final moved = ref.watch(ratesProvider).convert(amount, currency, account.currency);
  final before = ref.watch(balancesProvider).value?[account.id];
  if (moved == null || before == null) return null;
  // A credit card is about what is owed, not a balance below zero.
  final credit = account.creditLimit != null;
  String show(int v) => formatMoney(credit ? -v : v, account.currency);
  return (
    name: credit ? 'Owed on {name}'.tr({'name': account.name.tr()}) : account.name.tr(),
    before: show(before),
    after: show(before + moved),
  );
}

/// What saving a form will do, before it is saved: balances from and to, then [lines].
class Outcome extends StatelessWidget {
  const Outcome({super.key, this.changes = const [], this.lines = const []});
  final List<Change?> changes;
  final List<String> lines;

  bool get isEmpty => lines.isEmpty && changes.every((c) => c == null);

  @override
  Widget build(BuildContext context) {
    if (isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onSecondaryContainer);
    final bold = text.copyWith(fontWeight: FontWeight.w700);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
          Text('After you save'.tr(), style: text.copyWith(fontSize: 12)),
          for (final c in changes.nonNulls)
            Semantics(
              label: '{name}: from {before} to {after}'.tr({'name': c.name, 'before': c.before, 'after': c.after}),
              excludeSemantics: true,
              child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(c.name, style: text),
                Text(c.before, style: text.copyWith(decoration: TextDecoration.lineThrough)),
                Icon(Icons.arrow_forward, size: 16, color: scheme.onSecondaryContainer),
                Text(c.after, style: bold),
              ]),
            ),
          for (final l in lines) Text(l, style: text),
        ]),
      ),
    );
  }
}
