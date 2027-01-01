import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../repositories/settings_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';

void openCaptureRules(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const CaptureRulesScreen()));

/// What Mint does with bank messages that contain some words, account by account.
class CaptureRulesScreen extends ConsumerWidget {
  const CaptureRulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules = ref.watch(captureRulesProvider).value ?? const [];
    final all = ref.watch(accountsProvider).value ?? const <Account>[];
    final accounts = {for (final a in all) a.id: a.name.tr()};
    final categories = {for (final c in ref.watch(categoriesProvider).value ?? const <Category>[]) c.id: c.name.tr()};
    final blocked = ref.watch(settingsProvider.select((s) => s.blockedApps));

    String describe(CaptureRule r) => [
          if (r.kind case final k?) k.label.tr(),
          ?categories[r.categoryId],
          if (accounts[r.accountId] case final a?)
            r.kind == CaptureKind.transfer ? 'From {account}'.tr({'account': a}) : a,
          if (accounts[r.toAccountId] case final a?) 'To {account}'.tr({'account': a}),
        ].join(' · ');

    Widget row(CaptureRule r) => ListTile(
          title: Text(r.phrase),
          subtitle: Text(describe(r)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showSheet(context, CaptureRuleSheet(edit: r)),
        );

    return Scaffold(
      appBar: AppBar(title: Text('Keywords'.tr())),
      body: ListView(padding: pagePadding, children: [
        Text('Each account has its own words. Add a word its bank writes that Mint does not know, and choose what it means. You can also use the name of a shop or of the sender.'.tr()),
        for (final a in all)
          if (!a.archived && a.type != AccountType.cash || rules.any((r) => r.onlyAccountId == a.id))
            Section(a.name.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, CaptureRuleSheet(account: a.id)), children: [
              if (!rules.any((r) => r.onlyAccountId == a.id)) EmptyHint('No words yet.'.tr()),
              for (final r in rules) if (r.onlyAccountId == a.id) row(r),
            ]),
        if (!all.any((a) => !a.archived && a.type != AccountType.cash))
          Section('Your words'.tr(), children: [EmptyHint('Add a bank account, card or wallet first. Its words go under it.'.tr())]),
        if (rules.any((r) => r.onlyAccountId == null))
          Section('For every account'.tr(), children: [
            EmptyHint('These came from your answers, or from before words had an account. Tap one to give it an account.'.tr()),
            for (final r in rules) if (r.onlyAccountId == null) row(r),
          ]),
        if (blocked.isNotEmpty)
          Section('Apps never read'.tr(), children: [
            for (final e in blocked.entries)
              ListTile(
                title: Text(e.value),
                trailing: TextButton(
                  onPressed: () => guarded(context, () => ref.read(captureProvider).unblockApp(e.key)),
                  child: Text('Read again'.tr(), semanticsLabel: '${'Read again'.tr()}, ${e.value}'),
                ),
              ),
          ]),
      ]),
    );
  }
}

class CaptureRuleSheet extends ConsumerStatefulWidget {
  const CaptureRuleSheet({super.key, this.edit, this.account});
  final CaptureRule? edit;

  /// Whose word a new one is.
  final int? account;
  @override
  ConsumerState<CaptureRuleSheet> createState() => _CaptureRuleSheetState();
}

class _CaptureRuleSheetState extends ConsumerState<CaptureRuleSheet> {
  late final r = widget.edit;
  late final _phrase = TextEditingController(text: r?.phrase);
  late CaptureKind? _kind = r?.kind;
  late int? _category = r?.categoryId, _account = r?.accountId, _to = r?.toAccountId;
  late int? _only = r == null ? widget.account : r!.onlyAccountId;

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  bool get _ignores => _kind == CaptureKind.ignore;
  bool get _hasCategory => !_ignores && _kind != CaptureKind.transfer;
  /// The word's own account stands for this one, unless money moves between two.
  bool get _hasAccount => !_ignores && (_only == null || _kind == CaptureKind.transfer);
  bool get _hasTo => _kind == null || _kind == CaptureKind.transfer;

  Future<void> _save() async {
    final account = _hasAccount ? _account : null, to = _hasTo ? _to : null, category = _hasCategory ? _category : null;
    if (_kind == null && account == null && to == null && category == null) {
      throw RuleException('Choose what the word means.'.tr());
    }
    if (account != null && account == to) throw RuleException('Choose two different accounts.'.tr());
    await ref.read(captureProvider).saveRule(CaptureRulesCompanion(
          id: r == null ? const Value.absent() : Value(r!.id),
          workspaceId: Value(ref.workspaceId),
          phrase: Value(_phrase.text),
          kind: Value(_kind),
          categoryId: Value(category),
          accountId: Value(account),
          toAccountId: Value(to),
          onlyAccountId: Value(_only),
        ));
    await _look();
  }

  /// Reads the inbox again with the words as they are now.
  Future<void> _look() async {
    final s = AppSettings(await ref.read(dbProvider).settingsDao.readSettings());
    if (!s.smsImport || !mounted) return;
    try {
      await ref.read(settingsRepoProvider).scanSms(s, DateTime.now());
    } on PlatformException {
      // No permission any more: Settings says so. The word is saved.
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final categories = {
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
        if (_kind == null || c.isIncome == (_kind == CaptureKind.income)) c.id: c.name.tr(),
    };
    return FormSheet(
      title: (r == null ? 'New keyword' : 'Edit keyword').tr(),
      onSave: _save,
      onDelete: r == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete this keyword?'.tr(), 'Transactions it helped to add stay.'.tr())) return false;
              await ref.read(captureProvider).deleteRule(r!);
              await _look();
              return true;
            },
      children: [
        TextInput(_phrase, 'Words in the message or its sender'.tr(), hint: 'Netflix'),
        AccountField(
            label: 'Only in messages about'.tr(),
            accounts: accounts,
            mayAdd: false,
            selected: _only,
            // Only one that has no account yet can stay without.
            none: r != null && r!.onlyAccountId == null ? 'Every account'.tr() : null,
            onChanged: (v) => setState(() => _only = v)),
        if (_kind == null)
          Text('If Mint does not find messages with this word, choose Expense, Income or Transfer.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        Picker<CaptureKind?>(
          label: 'Kind'.tr(),
          value: _kind,
          items: {null: 'Decided by the message'.tr(), for (final k in CaptureKind.values) k: k.label.tr()},
          onChanged: (k) => setState(() {
            if ((k == CaptureKind.income) != (_kind == CaptureKind.income)) _category = null;
            _kind = k;
          }),
        ),
        if (_ignores) Text('Messages waiting now are ignored too.'.tr(), style: Theme.of(context).textTheme.bodySmall),
        if (_hasCategory)
          Picker<int?>(
              label: 'Category'.tr(),
              value: _category,
              items: {null: 'No change'.tr(), ...categories},
              marks: categoryMarks(ref.watch(categoriesProvider).value ?? const []),
              onChanged: (v) => setState(() => _category = v)),
        if (_hasAccount)
          AccountField(
              label: (_kind == CaptureKind.transfer ? 'From account' : 'Account').tr(),
              accounts: accounts,
              selected: _account,
              none: 'No change'.tr(),
              onChanged: (v) => setState(() => _account = v)),
        if (_hasTo)
          AccountField(
              label: (_kind == null ? 'To account, for transfers' : 'To account').tr(),
              accounts: accounts,
              selected: _to,
              none: 'No change'.tr(),
              onChanged: (v) => setState(() => _to = v)),
      ],
    );
  }
}
