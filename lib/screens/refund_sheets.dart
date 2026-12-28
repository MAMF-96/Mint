import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';

/// What came back for the expense [id] so far, but for what the refund [except] gave.
int cameBack(List<Refund> refunds, int id, {int? except}) =>
    [for (final r in refunds) if (r.expenseId == id && r.refundId != except) r.amount].fold(0, (s, a) => s + a);

/// Records money that came back for something paid: from the shop, or from
/// someone who pays their share.
class RefundSheet extends ConsumerStatefulWidget {
  const RefundSheet(this.expense, {super.key});
  final Txn expense;
  @override
  ConsumerState<RefundSheet> createState() => _RefundSheetState();
}

class _RefundSheetState extends ConsumerState<RefundSheet> {
  late final t = widget.expense;
  late final int _left = t.amount - cameBack(ref.read(refundsProvider).value ?? const [], t.id);
  late final _amount = TextEditingController(text: _left <= 0 ? '' : moneyToInput(_left, t.currency));
  late int? _account = t.accountId;
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final amount = parseMoney(_amount.text, t.currency);
    return FormSheet(
      title: 'Money came back'.tr(),
      onSave: () async {
        final account = accounts.where((a) => a.id == _account).firstOrNull ?? (throw RuleException('Choose an account.'.tr()));
        await ref.read(ledgerProvider).recordRefund(t, readMoney(_amount, t.currency),
            account: account, date: _date, rates: ref.read(ratesProvider));
      },
      children: [
        Text('From a shop, or from someone who paid you their share. It lowers this spending and is not income.'.tr()),
        MoneyField(_amount, t.currency, autofocus: true, onChanged: (_) => setState(() {})),
        if (amount != null && amount > 0 && amount <= _left)
          Semantics(
              liveRegion: true,
              child: Text('Your share: {amount}'.tr({'amount': formatMoney(_left - amount, t.currency)}))),
        Picker<int?>(
            label: 'Received into'.tr(),
            value: _account,
            items: {...accountItems(accounts, selected: _account)},
            onChanged: (v) => setState(() => _account = v)),
        DateField(_date, (d) => setState(() => _date = d)),
      ],
    );
  }
}

/// Says what money already in the list paid back.
class RefundLinkSheet extends ConsumerStatefulWidget {
  const RefundLinkSheet(this.income, {super.key});
  final Txn income;
  @override
  ConsumerState<RefundLinkSheet> createState() => _RefundLinkSheetState();
}

class _RefundLinkSheetState extends ConsumerState<RefundLinkSheet> {
  late final t = widget.income;
  late final List<Refund> _refunds = ref.read(refundsProvider).value ?? const [];
  final _query = TextEditingController();

  /// The amount for each chosen expense, by its id.
  late final _chosen = {
    for (final r in _refunds)
      if (r.refundId == t.id) r.expenseId: TextEditingController(text: moneyToInput(r.amount, t.currency)),
  };

  @override
  void dispose() {
    for (final c in [_query, ..._chosen.values]) {
      c.dispose();
    }
    super.dispose();
  }

  int get _assigned => _chosen.values.fold(0, (s, c) => s + (parseMoney(c.text, t.currency) ?? 0));

  void _toggle(Txn expense) => setState(() {
        if (_chosen.remove(expense.id) case final old?) {
          // The field that shows it is still in the tree until the next frame.
          WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
          return;
        }
        final open = expense.amount - cameBack(_refunds, expense.id, except: t.id), left = t.amount - _assigned;
        final amount = left < open ? left : open;
        _chosen[expense.id] = TextEditingController(text: amount <= 0 ? '' : moneyToInput(amount, t.currency));
      });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final categories = {for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) c.id: c};
    String nameOf(Txn x) => x.title.isNotEmpty ? shownTitle(x.title) : categories[x.categoryId]?.name.tr() ?? x.type.label;
    final query = asciiDigits(_query.text).trim().toLowerCase();
    bool fits(Txn x) => nameOf(x).toLowerCase().contains(query) || moneyToInput(x.amount, x.currency).startsWith(query.replaceAll(',', ''));
    Widget line(String label, int amount) => Row(spacing: 12, children: [
          Expanded(child: Text(label, style: text.bodyMedium)),
          RowMoney(formatMoney(amount, t.currency)),
        ]);
    final left = t.amount - _assigned;
    final all = [
      for (final x in ref.watch(historyProvider).value ?? const <Txn>[])
        if (x.type.isExpense && x.currency == t.currency &&
            (_chosen.containsKey(x.id) || x.amount > cameBack(_refunds, x.id, except: t.id)))
          x,
    ];
    // shortcut: the newest 30 of the last 12 months, page it if people link older ones.
    final shown = [
      for (final x in all) if (_chosen.containsKey(x.id)) x,
      ...all.where((x) => !_chosen.containsKey(x.id) && fits(x)).take(30),
    ];
    return FormSheet(
      title: 'What did it pay back?'.tr(),
      onSave: () => ref.read(ledgerProvider).linkRefund(
          t, {for (final e in _chosen.entries) e.key: readMoney(e.value, t.currency)}),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(20)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
            Text('You received'.tr(), style: text.bodySmall),
            BigMoney(formatMoney(t.amount, t.currency), style: text.headlineSmall),
            line('Taken off spending'.tr(), _assigned),
            Semantics(
                liveRegion: true,
                child: left < 0
                    ? Text('This is more than the {amount} that came back.'.tr({'amount': formatMoney(t.amount, t.currency)}),
                        style: TextStyle(color: scheme.error))
                    : line('Left as income'.tr(), left)),
          ]),
        ),
        TextInput(_query, 'Search by name or amount'.tr(), onChanged: (_) => setState(() {})),
        if (shown.isEmpty) EmptyHint('Nothing in {currency} fits here.'.tr({'currency': t.currency})),
        for (final x in shown)
          Card(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                    color: _chosen.containsKey(x.id) ? scheme.primary : scheme.outlineVariant,
                    width: _chosen.containsKey(x.id) ? 1.5 : 1)),
            child: Column(children: [
              CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  secondary: Mark.category(categories[x.categoryId]?.icon, name: x.title),
                  title: Text(nameOf(x), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${shortDate(x.date)} · ${formatMoney(x.amount, x.currency)}'),
                  value: _chosen.containsKey(x.id),
                  onChanged: (_) => _toggle(x)),
              if (_chosen[x.id] case final c?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
                    MoneyField(c, t.currency, label: 'Paid back'.tr(), onChanged: (_) => setState(() {})),
                    if (x.amount - cameBack(_refunds, x.id, except: t.id) - (parseMoney(c.text, t.currency) ?? 0) case final share
                        when share >= 0)
                      Text('Your share: {amount}'.tr({'amount': formatMoney(share, t.currency)}), style: text.bodySmall),
                  ]),
                ),
            ]),
          ),
      ],
    );
  }
}
