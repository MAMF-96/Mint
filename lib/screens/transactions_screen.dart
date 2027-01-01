import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/txn_tile.dart';
import 'quick_entry_sheet.dart';

class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Transactions'.tr())),
        body: const TransactionsScreen(),
        floatingActionButton: FloatingActionButton(
            tooltip: 'Add transaction'.tr(),
            onPressed: () => showSheet(context, const QuickEntrySheet()),
            child: const Icon(Icons.add)),
      );
}

/// The transactions behind a number in a report.
void openTxns(BuildContext context, String title, TxFilter filter) => Navigator.push(
    context,
    MaterialPageRoute<void>(
        builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: TransactionsScreen(filter: filter))));

/// Search, filters and the list. Pass a [filter] to narrow it to one account
/// or category.
class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key, this.filter = const TxFilter()});
  final TxFilter filter;
  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  late TxFilter _filter = widget.filter;
  Timer? _debounce;

  /// Ids of the chosen rows. Null when not choosing.
  Set<int>? _chosen;

  void _toggle(int id) => setState(() => _chosen!.remove(id) || _chosen!.add(id));

  Future<void> _delete(List<Txn> txns) => guarded(context, () async {
        final linked = txns.where((t) => t.debtId != null || t.circleId != null).length;
        if (!await confirm(
            context,
            trCount(txns.length, 'Delete 1 transaction?', 'Delete {n} transactions?'),
            [
              'Account balances will be recalculated. This cannot be undone.'.tr(),
              if (linked > 0)
                trCount(linked, "1 of them belongs to a debt or gam'eya, which will be recalculated too.",
                    "{n} of them belong to a debt or gam'eya, which will be recalculated too."),
            ].join('\n'),
            action: 'Delete'.tr())) {
          return;
        }
        await ref.read(ledgerProvider).deleteTxns([for (final t in txns) t.id]);
        if (!mounted) return;
        setState(() => _chosen = null);
        toast(context, trCount(txns.length, '1 transaction deleted', '{n} transactions deleted'));
      });

  Future<void> _changeCategory(List<Txn> txns) => guarded(context, () async {
        final income = txns.first.type.isIncome;
        if (txns.any((t) => income ? !t.type.isIncome : !t.type.isExpense)) {
          throw RuleException('Choose only spending, or only income, to change the category.'.tr());
        }
        await showSheet<void>(context, _BulkCategorySheet(txns, isIncome: income, onDone: () {
          if (!mounted) return;
          setState(() => _chosen = null);
          toast(context, trCount(txns.length, '1 transaction changed', '{n} transactions changed'));
        }));
      });

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      setState(() => _filter = _filter.withQuery(text));
    });
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(transactionsProvider(_filter));
    final txns = async.value;
    final base = ref.watch(settingsProvider).baseCurrency;
    final today = ref.watch(todayProvider);
    // A header row before each new day.
    final rows = <Object>[];
    for (final t in txns ?? const <Txn>[]) {
      final day = dayOf(t.date);
      if (rows.isEmpty || dayOf((rows.last as Txn).date) != day) rows.add(day);
      rows.add(t);
    }
    final counted = countedTxns(txns ?? const [], ref.watch(refundsProvider).value ?? const [], ref.watch(partsProvider).value ?? const []);
    // Only the part in the category asked for.
    final total = Summary(
        _filter.categoryId == null && !_filter.uncategorised ? counted : counted.where((t) => t.categoryId == _filter.categoryId),
        ref.watch(ratesProvider));
    // What a search or filter hides is not touched.
    final chosen = [for (final t in txns ?? const <Txn>[]) if (_chosen?.contains(t.id) ?? false) t];

    return PopScope(
      canPop: _chosen == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _chosen = null);
      },
      child: Column(children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              onChanged: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                  hintText: 'Search title, note or category'.tr(), prefixIcon: const Icon(Icons.search), isDense: true),
            ),
          ),
          IconButton(
            tooltip: _filter.isActive ? 'Filters (on)'.tr() : 'Filters'.tr(),
            icon: Badge(isLabelVisible: _filter.isActive, child: const Icon(Icons.tune)),
            onPressed: () async {
              final f = await showSheet<TxFilter>(context, _FilterSheet(_filter, base: widget.filter));
              if (f != null) setState(() => _filter = f);
            },
          ),
          if (_chosen == null)
            IconButton(
                tooltip: 'Choose several'.tr(),
                onPressed: txns == null || txns.isEmpty ? null : () => setState(() => _chosen = {}),
                icon: const Icon(Icons.checklist)),
        ]),
      ),
      if (_chosen != null)
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 8, 0),
          child: Row(children: [
            Expanded(
                child: Semantics(
                    liveRegion: true,
                    child: Text(trCount(chosen.length, '1 chosen', '{n} chosen'),
                        style: Theme.of(context).textTheme.titleSmall))),
            IconButton(
                tooltip: 'Choose all'.tr(),
                onPressed: () => setState(() => _chosen =
                    chosen.length == txns?.length ? {} : {for (final t in txns ?? const <Txn>[]) t.id}),
                icon: const Icon(Icons.select_all)),
            IconButton(
                tooltip: 'Change category'.tr(),
                onPressed: chosen.isEmpty ? null : () => _changeCategory(chosen),
                icon: const Icon(Icons.label_outline)),
            IconButton(
                tooltip: 'Delete'.tr(),
                onPressed: chosen.isEmpty ? null : () => _delete(chosen),
                icon: const Icon(Icons.delete_outline)),
            IconButton(
                tooltip: 'Stop choosing'.tr(),
                onPressed: () => setState(() => _chosen = null),
                icon: const Icon(Icons.close)),
          ]),
        )
      else if (txns != null && txns.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Wrap(spacing: 16, alignment: WrapAlignment.spaceBetween, children: [
            Text(trCount(txns.length, '{n} items', '{n} items'), style: Theme.of(context).textTheme.bodySmall),
            Text('In {income}   Out {spending}'
                    .tr({'income': formatMoney(total.income, base), 'spending': formatMoney(total.expense, base)}),
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      Expanded(
        child: async.hasError
            ? EmptyHint('Could not load: {error}'.tr({'error': '${async.error}'}))
            : txns == null
                ? const Center(child: CircularProgressIndicator())
                : txns.isEmpty
                    ? EmptyHint(_filter.isActive || _filter.query.isNotEmpty
                        ? 'Nothing matches. Try fewer filters.'.tr()
                        : 'No transactions yet. Tap + to add one.'.tr())
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                        itemCount: rows.length,
                        itemBuilder: (_, i) => switch (rows[i]) {
                          final Txn t => CardSlice(
                              first: rows[i - 1] is DateTime,
                              last: i + 1 == rows.length || rows[i + 1] is DateTime,
                              child: TxnTile(t,
                                  selected: _chosen?.contains(t.id),
                                  onTap: _chosen == null ? null : () => _toggle(t.id),
                                  onLongPress: _chosen == null ? () => setState(() => _chosen = {t.id}) : null)),
                          final d => Padding(
                              padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
                              child: Text(
                                  pastDay(d as DateTime, today),
                                  style: Theme.of(context).textTheme.labelLarge)),
                        },
                      ),
      ),
    ]));
  }
}

class _BulkCategorySheet extends ConsumerStatefulWidget {
  const _BulkCategorySheet(this.txns, {required this.isIncome, required this.onDone});
  final VoidCallback onDone;
  final List<Txn> txns;
  final bool isIncome;
  @override
  ConsumerState<_BulkCategorySheet> createState() => _BulkCategorySheetState();
}

class _BulkCategorySheetState extends ConsumerState<_BulkCategorySheet> {
  int? _category;

  @override
  Widget build(BuildContext context) {
    final categories = [
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) if (c.isIncome == widget.isIncome) c,
    ];
    return FormSheet(
      title: 'Change category'.tr(),
      saveLabel: trCount(widget.txns.length, 'Change 1 transaction', 'Change {n} transactions'),
      onSave: () async {
        await ref.read(ledgerProvider).setCategory(
            widget.txns,
            categories.where((c) => c.id == _category).firstOrNull ??
                (throw RuleException('Choose a category.'.tr())));
        widget.onDone();
      },
      children: [
        CategoryField(categories: categories, selected: _category, onChanged: (id) => setState(() => _category = id)),
      ],
    );
  }
}

/// One slice of a card, so a long list still builds row by row.
class CardSlice extends StatelessWidget {
  const CardSlice({super.key, required this.first, required this.last, required this.child});
  final bool first, last;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).cardTheme.color,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.vertical(
            top: Radius.circular(first ? 20 : 0), bottom: Radius.circular(last ? 20 : 0)),
        child: Column(children: [if (!first) const Divider(indent: 16, endIndent: 16), child]),
      );
}

class _FilterSheet extends ConsumerStatefulWidget {
  const _FilterSheet(this.initial, {required this.base});

  /// [base] is what "Clear all" returns to: an account page stays on its account.
  final TxFilter initial, base;
  @override
  ConsumerState<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends ConsumerState<_FilterSheet> {
  late final _types = {...widget.initial.types};
  late int? _account = widget.initial.accountId, _category = widget.initial.categoryId, _tag = widget.initial.tagId;
  late DateTime? _from = widget.initial.from;
  late DateTime? _lastDay = widget.initial.to?.subtract(const Duration(hours: 12));
  late bool _receipt = widget.initial.withReceipt;

  // Thousandths, as the filter wants them, are how dinars with three decimals are kept.
  static const _thousandths = 'KWD';
  static String _text(int? v) => v == null ? '' : moneyToInput(v, _thousandths);
  late final _min = TextEditingController(text: _text(widget.initial.minAmount)),
      _max = TextEditingController(text: _text(widget.initial.maxAmount));
  String? _error;

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  void _show() {
    int? read(TextEditingController c) => c.text.trim().isEmpty ? null : readMoney(c, _thousandths, allowZero: true);
    try {
      final min = read(_min), max = read(_max);
      if ((min ?? 0) < 0 || (max ?? 0) < 0 || (max != null && min != null && min > max)) {
        throw RuleException('The first amount must be the smaller one.'.tr());
      }
      if (_from != null && _lastDay != null && dayOf(_lastDay!).isBefore(_from!)) {
        throw RuleException('The first date must come before the last one.'.tr());
      }
      Navigator.pop(
          context,
          TxFilter(
              query: widget.initial.query,
              types: _types,
              accountId: _account,
              categoryId: _category,
              tagId: _tag,
              uncategorised: widget.base.uncategorised && _category == null,
              title: widget.base.title,
              withReceipt: _receipt,
              minAmount: min,
              maxAmount: max,
              from: _from,
              to: _lastDay == null ? null : DateTime(_lastDay!.year, _lastDay!.month, _lastDay!.day + 1)));
    } on RuleException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final tags = ref.watch(tagsProvider).value ?? const <Tag>[];
    final period = ref.watch(currentPeriodProvider);
    void range(Period p) => setState(() {
          _from = p.start;
          _lastDay = p.end.subtract(const Duration(hours: 12));
        });
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, spacing: 12, children: [
          Text('Filters'.tr(), style: Theme.of(context).textTheme.headlineSmall),
          Wrap(spacing: 8, children: [
            for (final t in TxType.values)
              FilterChip(
                  label: Text(t.label),
                  selected: _types.contains(t),
                  onSelected: (on) => setState(() => on ? _types.add(t) : _types.remove(t))),
          ]),
          AccountField(
              label: 'Account'.tr(),
              accounts: accounts,
              archived: true,
              selected: _account,
              none: 'All accounts'.tr(),
              onChanged: (v) => setState(() => _account = v)),
          Picker<int?>(
              label: 'Category'.tr(),
              value: _category,
              items: {null: 'All categories'.tr(), for (final Category c in categories) c.id: c.name.tr()},
              marks: categoryMarks(categories),
              onChanged: (v) => setState(() => _category = v)),
          if (tags.isNotEmpty)
            Picker<int?>(
                label: 'Tag'.tr(),
                value: _tag,
                items: {null: 'All tags'.tr(), for (final t in tags) t.id: t.name},
                onChanged: (v) => setState(() => _tag = v)),
          Wrap(spacing: 8, children: [
            ActionChip(label: Text('This month'.tr()), onPressed: () => range(period)),
            ActionChip(label: Text('Last month'.tr()), onPressed: () => range(period.shift(-1))),
          ]),
          Row(spacing: 12, children: [
            Expanded(
                child: DateField(_from, (d) => setState(() => _from = dayOf(d)),
                    label: 'From'.tr(), onClear: () => setState(() => _from = null))),
            Expanded(
                child: DateField(_lastDay, (d) => setState(() => _lastDay = d),
                    label: 'To'.tr(), onClear: () => setState(() => _lastDay = null))),
          ]),
          Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            for (final (c, label) in [(_min, 'Amount from'), (_max, 'Amount to')])
              Expanded(
                  child: TextField(
                      controller: c,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: label.tr()))),
          ]),
          Text('Compared with the amount as the list shows it, whatever the currency.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
          Wrap(children: [
            FilterChip(
                avatar: const Icon(Icons.attach_file),
                label: Text('With receipt'.tr()),
                selected: _receipt,
                onSelected: (on) => setState(() => _receipt = on)),
          ]),
          if (_error != null)
            Semantics(
                liveRegion: true, child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          Row(spacing: 12, children: [
            Expanded(
                child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, widget.base.withQuery(widget.initial.query)),
                    child: Text('Clear all'.tr()))),
            Expanded(
              child: FilledButton(
                onPressed: _show,
                child: Text('Show results'.tr()),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
