import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/draft.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import '../repositories/draft_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'quick_entry_sheet.dart';

/// Adds from the home screen while there is a PIN. Anyone holding the phone can
/// open it, so it shows no amount, name or habit from the user's data.
class DraftSheet extends ConsumerStatefulWidget {
  const DraftSheet({super.key, required this.onOpenApp});
  final VoidCallback onOpenApp;
  @override
  ConsumerState<DraftSheet> createState() => _DraftSheetState();
}

class _DraftSheetState extends ConsumerState<DraftSheet> {
  final _amount = TextEditingController(), _title = TextEditingController(), _note = TextEditingController();
  late final List<Account> _cash = [
    for (final a in ref.read(accountsProvider).value ?? const <Account>[])
      if (a.type == AccountType.cash && !a.archived) a,
  ];
  late Account? _account = _cash.firstOrNull;
  late String _currency = _account?.currency ?? ref.read(settingsProvider).baseCurrency;
  TxType _type = TxType.expense;
  DateTime _date = DateTime.now();
  int? _category;
  Frequency? _repeat;
  bool _subscription = false;

  @override
  void dispose() {
    for (final c in [_amount, _title, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Add to Mint'.tr(),
        onSave: () => ref.read(draftsRepoProvider).add(Draft(
            type: _type, amount: readMoney(_amount, _currency), currency: _currency, date: _date, account: _account?.id, category: _category,
            title: _title.text.trim(), note: _note.text.trim(), repeat: _repeat,
            subscription: _subscription && _repeat != null && _type == TxType.expense)),
        children: [
          PillTabs<TxType>(
              items: {for (final t in const [TxType.expense, TxType.income]) t: t.label},
              value: _type,
              onChanged: (t) => setState(() {
                    if (t != _type) _category = null;
                    _type = t;
                  })),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: MoneyField(_amount, _currency, large: true, autofocus: true, showCurrency: false)),
            const SizedBox(width: 8),
            SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
          ]),
          CategoryField(
              categories: [
                for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
                  if (c.isIncome == _type.isIncome) c,
              ],
              selected: _category,
              onChanged: (id) => setState(() => _category = id)),
          if (_cash.length > 1)
            Picker<Account?>(
                label: 'Account'.tr(),
                value: _account,
                items: {for (final a in _cash) a: a.name.tr()},
                onChanged: (a) => setState(() {
                      if (_currency == _account?.currency) _currency = a?.currency ?? _currency;
                      _account = a;
                    })),
          TextInput(_title, 'Title or merchant'.tr()),
          DateField(_date, (d) => setState(() => _date = d)),
          MoreOptions(children: [
            Picker<Frequency?>(
                label: 'Repeat'.tr(),
                value: _repeat,
                items: {null: 'Does not repeat'.tr(), for (final f in Frequency.values) f: f.label},
                onChanged: (f) => setState(() => _repeat = f)),
            if (_repeat != null && _type == TxType.expense)
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('This is a subscription'.tr()),
                  value: _subscription,
                  onChanged: (v) => setState(() => _subscription = v)),
            TextInput(_note, 'Note'.tr(), lines: 3),
            TextButton(onPressed: widget.onOpenApp, child: Text('Add something else in Mint'.tr())),
          ]),
          Text(
              _account == null
                  ? 'It counts once you confirm it in Mint, where you choose its account.'.tr()
                  : 'Goes to {account}. It counts once you confirm it in Mint.'.tr({'account': _account!.name.tr()}),
              style: Theme.of(context).textTheme.bodySmall),
        ],
      );
}

/// What was added with [DraftSheet], to be confirmed, changed or removed.
class DraftsSheet extends ConsumerStatefulWidget {
  const DraftsSheet({super.key});
  @override
  ConsumerState<DraftsSheet> createState() => _DraftsSheetState();
}

class _DraftsSheetState extends ConsumerState<DraftsSheet> {
  Future<void> _edit(Draft d) async {
    await showSheet<void>(context, QuickEntrySheet(draft: d));
    _closeIfDone();
  }

  Future<void> _remove(Draft d) async {
    if (!await confirm(context, 'Remove this?'.tr(), 'It was not recorded yet, so your balance stays the same.'.tr(), action: 'Remove')) return;
    await ref.read(draftsRepoProvider).remove(d);
    _closeIfDone();
  }

  Future<void> _closeIfDone() async {
    final left = (await ref.read(dbProvider).settingsDao.readSettings()).keys.any((k) => k.startsWith(Draft.prefix));
    if (!left && mounted && (ModalRoute.of(context)?.isCurrent ?? false)) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final drafts = ref.watch(settingsProvider).drafts;
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    return FormSheet(
      title: 'Confirm what you added'.tr(),
      saveLabel: drafts.length > 1 ? 'Confirm all' : 'Confirm',
      onSave: () => ref.read(draftsRepoProvider).confirm(drafts, ref.workspaceId, ref.read(ratesProvider)),
      children: [
        Text('Added from your home screen. Tap one to change it.'.tr()),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: divided([
            for (final d in drafts)
              ListTile(
                leading: Mark.category(categories.where((c) => c.id == d.category).firstOrNull?.icon ?? 'other'),
                title: Text(DraftRepository.nameOf(d, categories)),
                subtitle: Text([
                  '${d.type.isIncome ? '+' : '−'}${formatMoney(d.amount, d.currency)}',
                  accounts.where((a) => a.id == d.account && !a.archived).firstOrNull?.name.tr() ?? 'No account'.tr(),
                  shortDate(d.date),
                  ?d.repeat?.label,
                ].join(' · ')),
                trailing: IconButton(tooltip: 'Remove'.tr(), onPressed: () => _remove(d), icon: const Icon(Icons.close)),
                onTap: () => _edit(d),
              ),
          ])),
        ),
      ],
    );
  }
}

/// On Home while something waits in [DraftsSheet].
class DraftsCard extends ConsumerWidget {
  const DraftsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(settingsProvider).drafts.length;
    if (n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: const Icon(Icons.pending_actions_outlined),
          title: Text(trCount(n, '{n} addition waits for you', '{n} additions wait for you')),
          subtitle: Text('Added from your home screen. Confirm to count it.'.tr()),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showSheet<void>(context, const DraftsSheet()),
        ),
      ),
    );
  }
}
