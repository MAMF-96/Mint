import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'quick_entry_sheet.dart';

/// What to call something with a [title] that may be empty, as in the list of transactions.
String txnName(String title, String? category, TxType type) =>
    title.isNotEmpty ? shownTitle(title) : category?.tr() ?? type.label;

/// Says that the transaction [id] was added, with a way to take it back.
void toastAdded(BuildContext context, WidgetRef ref, int id, String name, int amount, String currency) {
  final ledger = ref.read(ledgerProvider); // This widget can be gone by the time Undo is tapped.
  toast(context, 'Added {title}, {amount}'.tr({'title': name, 'amount': formatMoney(amount, currency)}),
      onUndo: () => ledger.deleteTxns([id]));
}

/// Shortcuts in a row that scrolls sideways. A tap adds one, holding it changes it.
class ShortcutStrip extends ConsumerStatefulWidget {
  const ShortcutStrip({super.key, this.closing = false});

  /// Closes the form it is in once one is added.
  final bool closing;

  @override
  ConsumerState<ShortcutStrip> createState() => _ShortcutStripState();
}

class _ShortcutStripState extends ConsumerState<ShortcutStrip> {
  bool _busy = false;
  DateTime _last = DateTime(0);

  Future<void> _use(Template t, String name) async {
    // Saving takes less time than the second half of a double tap.
    if (_busy || DateTime.now().difference(_last).abs() < const Duration(seconds: 1)) return;
    _busy = true;
    final navigator = Navigator.of(context);
    final form = widget.closing ? ModalRoute.of(context) : null;
    await guarded(context, () async {
      final id = await ref.read(ledgerProvider).useTemplate(t, ref.read(ratesProvider));
      if (!mounted) return;
      if (id != null) toastAdded(context, ref, id, name, t.amount, t.currency);
      if (form?.isCurrent ?? false) navigator.pop();
      if (id == null) showSheet<void>(navigator.context, QuickEntrySheet(template: t));
    });
    _busy = false;
    _last = DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(templatesProvider).value ?? const <Template>[];
    final categories = {for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) c.id: c};
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final text = Theme.of(context).textTheme;
    if (all.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(spacing: 8, children: [
        for (final t in all)
          if ((categories[t.categoryId], t.type == TxType.transfer) case (final category, final transfer))
            if (txnName(t.title, category?.name, t.type) case final name)
              MergeSemantics(
                child: Semantics(
                  button: true,
                  hint: 'Adds it now'.tr(),
                  onLongPressHint: 'Edit'.tr(),
                  child: Card(
                    child: InkWell(
                      onTap: () => _use(t, name),
                      onLongPress: () => showSheet<void>(context, ShortcutSheet(t)),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 14, 8),
                        child: Row(spacing: 10, children: [
                          transfer
                              ? Mark(transferLook(accounts.where((a) => a.id == t.toAccountId).firstOrNull?.type), size: 32)
                              : Mark.category(category?.icon, size: 32, name: t.title),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                              BigMoney(
                                  formatMoney(t.type == TxType.expense ? -t.amount : t.amount, t.currency, sign: !transfer),
                                  style: text.titleSmall?.copyWith(color: t.type.isIncome ? context.gain : null)),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
      ]),
    );
  }
}

/// The shortcuts on Home.
class ShortcutsCard extends ConsumerWidget {
  const ShortcutsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => (ref.watch(templatesProvider).value ?? const []).isEmpty
      ? Section('Shortcuts'.tr(), children: [
          EmptyHint('Turn on “Save as a shortcut” under “More options” when you add something you often buy.'.tr()),
        ])
      : Section('Shortcuts'.tr(), boxed: false, children: [
          const ShortcutStrip(),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text('Tap one to add it now. Hold it to change it.'.tr(), style: Theme.of(context).textTheme.bodySmall)),
        ]);
}

/// Renames a shortcut, changes its amount or deletes it.
class ShortcutSheet extends ConsumerStatefulWidget {
  const ShortcutSheet(this.shortcut, {super.key});
  final Template shortcut;

  @override
  ConsumerState<ShortcutSheet> createState() => _ShortcutSheetState();
}

class _ShortcutSheetState extends ConsumerState<ShortcutSheet> {
  late final _title = TextEditingController(text: widget.shortcut.title);
  late final _amount = TextEditingController(text: moneyToInput(widget.shortcut.amount, widget.shortcut.currency));

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.shortcut, ledger = ref.read(ledgerProvider);
    return FormSheet(
      title: 'Edit shortcut'.tr(),
      onSave: () => ledger.saveTemplate(t
          .toCompanion(false)
          .copyWith(title: Value(_title.text.trim()), amount: Value(readMoney(_amount, t.currency)))),
      onDelete: () async {
        if (!await confirm(context, 'Delete this shortcut?'.tr(), 'What it already added stays.'.tr())) return false;
        await ledger.deleteTemplate(t.id);
        return true;
      },
      children: [TextInput(_title, 'Title'.tr()), MoneyField(_amount, t.currency)],
    );
  }
}
