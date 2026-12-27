import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/txn_tile.dart';
import 'quick_entry_sheet.dart';

class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Transactions')),
        body: const TransactionsScreen(),
        floatingActionButton: FloatingActionButton(
            tooltip: 'Add transaction',
            onPressed: () => showSheet(context, const QuickEntrySheet()),
            child: const Icon(Icons.add)),
      );
}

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

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      setState(() => _filter = TxFilter(
          query: text, types: _filter.types, accountId: _filter.accountId,
          categoryId: _filter.categoryId, from: _filter.from, to: _filter.to));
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
    final total = Summary(txns ?? const [], ref.watch(ratesProvider));

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              onChanged: _search,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                  hintText: 'Search title, note or category', prefixIcon: Icon(Icons.search), isDense: true),
            ),
          ),
          IconButton(
            tooltip: _filter.isActive ? 'Filters (on)' : 'Filters',
            icon: Badge(isLabelVisible: _filter.isActive, child: const Icon(Icons.tune)),
            onPressed: () async {
              final f = await showSheet<TxFilter>(context, _FilterSheet(_filter, base: widget.filter));
              if (f != null) setState(() => _filter = f);
            },
          ),
        ]),
      ),
      if (txns != null && txns.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Wrap(spacing: 16, alignment: WrapAlignment.spaceBetween, children: [
            Text('${txns.length} items', style: Theme.of(context).textTheme.bodySmall),
            Text('In ${formatMoney(total.income, base)}   Out ${formatMoney(total.expense, base)}',
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      Expanded(
        child: async.hasError
            ? EmptyHint('Could not load: ${async.error}')
            : txns == null
                ? const Center(child: CircularProgressIndicator())
                : txns.isEmpty
                    ? EmptyHint(_filter.isActive || _filter.query.isNotEmpty
                        ? 'Nothing matches. Try fewer filters.'
                        : 'No transactions yet. Tap + to add one.')
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                        itemCount: rows.length,
                        itemBuilder: (_, i) => switch (rows[i]) {
                          final Txn t => _DayRow(
                              first: rows[i - 1] is DateTime,
                              last: i + 1 == rows.length || rows[i + 1] is DateTime,
                              child: TxnTile(t)),
                          final d => Padding(
                              padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
                              child: Text(
                                  pastDay(d as DateTime, today),
                                  style: Theme.of(context).textTheme.labelLarge)),
                        },
                      ),
      ),
    ]);
  }
}

/// One slice of a day's card, so the list still builds row by row.
class _DayRow extends StatelessWidget {
  const _DayRow({required this.first, required this.last, required this.child});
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
  late int? _account = widget.initial.accountId, _category = widget.initial.categoryId;
  late DateTime? _from = widget.initial.from;
  late DateTime? _lastDay = widget.initial.to?.subtract(const Duration(hours: 12));

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final period = ref.watch(currentPeriodProvider);
    void range(Period p) => setState(() {
          _from = p.start;
          _lastDay = p.end.subtract(const Duration(hours: 12));
        });
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, spacing: 12, children: [
          Text('Filters', style: Theme.of(context).textTheme.headlineSmall),
          Wrap(spacing: 8, children: [
            for (final t in TxType.values)
              FilterChip(
                  label: Text(t.label),
                  selected: _types.contains(t),
                  onSelected: (on) => setState(() => on ? _types.add(t) : _types.remove(t))),
          ]),
          Picker<int?>(
              label: 'Account',
              value: _account,
              items: {null: 'All accounts', for (final a in accounts) a.id: a.name},
              onChanged: (v) => setState(() => _account = v)),
          Picker<int?>(
              label: 'Category',
              value: _category,
              items: {null: 'All categories', for (final c in categories) c.id: c.name},
              onChanged: (v) => setState(() => _category = v)),
          Wrap(spacing: 8, children: [
            ActionChip(label: const Text('This month'), onPressed: () => range(period)),
            ActionChip(label: const Text('Last month'), onPressed: () => range(period.shift(-1))),
          ]),
          Row(spacing: 12, children: [
            Expanded(
                child: DateField(_from, (d) => setState(() => _from = dayOf(d)),
                    label: 'From', onClear: () => setState(() => _from = null))),
            Expanded(
                child: DateField(_lastDay, (d) => setState(() => _lastDay = d),
                    label: 'To', onClear: () => setState(() => _lastDay = null))),
          ]),
          Row(spacing: 12, children: [
            Expanded(
                child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, TxFilter(
                        query: widget.initial.query,
                        accountId: widget.base.accountId,
                        categoryId: widget.base.categoryId,
                        from: widget.base.from,
                        to: widget.base.to)),
                    child: const Text('Clear all'))),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(
                    context,
                    TxFilter(
                        query: widget.initial.query,
                        types: _types,
                        accountId: _account,
                        categoryId: _category,
                        from: _from,
                        to: _lastDay == null ? null : DateTime(_lastDay!.year, _lastDay!.month, _lastDay!.day + 1))),
                child: const Text('Show results'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
