import 'package:drift/drift.dart' show TableOrViewStatements;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/dates.dart';
import '../providers/glance_provider.dart';
import '../providers/lock_provider.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/backup/sealed.dart';
import '../services/glance_native.dart';
import '../widgets/common.dart';

/// How to write a backup: a null passphrase is a plain file. Null when cancelled.
Future<({String? passphrase})?> askBackupKind(BuildContext context) async {
  final sealed = await showSheet<bool>(
    context,
    SafeArea(
      child: Builder(
        builder: (context) => SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (icon, title, text, sealed) in [
              (Icons.lock_outline, 'With a passphrase', 'Only someone who knows it can read the file.', true),
              (Icons.lock_open, 'Without a passphrase', 'Anyone who gets the file can read it. Do not keep it in a folder that copies files online.', false),
            ])
              ListTile(
                  leading: Icon(icon),
                  title: Text(title.tr()),
                  subtitle: Text(text.tr()),
                  onTap: () => Navigator.pop(context, sealed)),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    ),
  );
  if (sealed == null || !context.mounted) return null;
  if (!sealed) return (passphrase: null);
  String? passphrase;
  await showSheet<void>(context, PassphraseSheet((p) async => passphrase = p));
  return passphrase == null ? null : (passphrase: passphrase);
}

class _PassphraseField extends StatefulWidget {
  const _PassphraseField(this.controller, this.label);
  final TextEditingController controller;
  final String label;
  @override
  State<_PassphraseField> createState() => _PassphraseFieldState();
}

class _PassphraseFieldState extends State<_PassphraseField> {
  bool _shown = false;
  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        obscureText: !_shown,
        enableSuggestions: false,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: widget.label.tr(),
          suffixIcon: IconButton(
              tooltip: (_shown ? 'Hide passphrase' : 'Show passphrase').tr(),
              onPressed: () => setState(() => _shown = !_shown),
              icon: Icon(_shown ? Icons.visibility_off_outlined : Icons.visibility_outlined)),
        ),
      );
}

/// Asks for a new passphrase twice.
class PassphraseSheet extends StatefulWidget {
  const PassphraseSheet(this.onDone, {super.key});
  final Future<void> Function(String) onDone;
  @override
  State<PassphraseSheet> createState() => _PassphraseSheetState();
}

class _PassphraseSheetState extends State<PassphraseSheet> {
  final _first = TextEditingController(), _again = TextEditingController();

  @override
  void dispose() {
    _first.dispose();
    _again.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Set a passphrase'.tr(),
        saveLabel: 'Continue'.tr(),
        onSave: () async {
          if (_first.text.trim().length < Sealed.minPassphrase) {
            throw RuleException('Use at least {n} characters.'.tr({'n': Sealed.minPassphrase}));
          }
          if (_first.text != _again.text) throw RuleException('The two passphrases do not match.'.tr());
          await widget.onDone(_first.text);
        },
        children: [
          Text('Write it down. If you forget it, nobody can open the backup, not even Mint.'.tr()),
          _PassphraseField(_first, 'Passphrase'),
          _PassphraseField(_again, 'Passphrase again'),
        ],
      );
}

/// Asks for the passphrase of [file] and hands over the text inside.
class UnsealSheet extends StatefulWidget {
  const UnsealSheet(this.file, this.onOpen, {super.key});
  final Sealed file;
  final ValueChanged<String> onOpen;
  @override
  State<UnsealSheet> createState() => _UnsealSheetState();
}

class _UnsealSheetState extends State<UnsealSheet> {
  final _passphrase = TextEditingController();

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'This backup is encrypted'.tr(),
        saveLabel: 'Open'.tr(),
        onSave: () async => widget.onOpen(await widget.file.open(_passphrase.text)),
        children: [_PassphraseField(_passphrase, 'Passphrase')],
      );
}

/// What needs doing about the backup, or null.
({String text, bool failed})? backupWarning(WidgetRef ref) {
  final s = ref.watch(settingsProvider), last = s.lastBackupAt;
  if (s.autoBackupError case final error?) {
    return (text: 'Automatic backup did not work. {why}'.tr({'why': error.tr()}), failed: true);
  }
  // shortcut: only counts entries of the last 12 months, enough to know there is something to lose.
  if ((ref.watch(historyProvider).value?.length ?? 0) < 20) return null;
  if (last == null) return (text: 'You have no backup. If you lose this phone, your data is gone.'.tr(), failed: false);
  return daysBetween(last, ref.watch(todayProvider)) > 30
      ? (text: 'Last backup: {date}. Make a new one.'.tr({'date': shortDate(last)}), failed: false)
      : null;
}

class AutoBackupScreen extends ConsumerStatefulWidget {
  const AutoBackupScreen({super.key});
  @override
  ConsumerState<AutoBackupScreen> createState() => _AutoBackupScreenState();
}

class _AutoBackupScreenState extends ConsumerState<AutoBackupScreen> {
  late Future<String?> _folder = GlanceNative.folder();

  Future<bool> _pick() async {
    final name = await ref.read(lockProvider.notifier).whileAway(GlanceNative.pickFolder);
    if (name == null) return false;
    if (mounted) setState(() => _folder = Future.value(name));
    return true;
  }

  Future<void> _backUpNow() async {
    // Forgets the last dates, which makes one due.
    await ref.read(dbProvider).settingsDao.put('autoBackupAt', '');
    await ref.read(dbProvider).settingsDao.put('autoBackupTriedAt', '');
    await ref.read(autoBackupProvider).run(DateTime.now());
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final dao = ref.read(dbProvider).settingsDao;
    return Scaffold(
      appBar: AppBar(title: Text('Automatic backup'.tr())),
      body: ListView(padding: pagePadding, children: [
        if (s.autoBackupError case final error?) Notice(icon: Icons.sync_problem, warning: true, text: error.tr()),
        gap,
        Card(
          child: Column(children: [
            SwitchListTile(
              title: Text('Back up every week'.tr()),
              subtitle: Text(s.autoBackupAt == null
                  ? 'When you open Mint and a week has passed'.tr()
                  : 'Last one: {d}'.tr({'d': shortDate(s.autoBackupAt!)})),
              value: s.autoBackup,
              onChanged: (on) => guarded(context, () async {
                if (on) {
                  // The folder may belong to an app that copies files online, so plain files are a choice, not the default.
                  if (!s.autoBackupSealed) {
                    if (!context.mounted) return;
                    final kind = await askBackupKind(context);
                    if (kind == null) return;
                    await ref.read(autoBackupProvider).setPassphrase(kind.passphrase);
                  }
                  if (await GlanceNative.folder() == null && !await _pick()) return;
                }
                await dao.put('autoBackup', '$on');
                on ? await _backUpNow() : await dao.put('autoBackupError', '');
              }),
            ),
            if (s.autoBackup) ...[
              FutureBuilder(
                future: _folder,
                builder: (context, folder) => ListTile(
                  title: Text('Folder'.tr()),
                  subtitle: Text(folder.data ?? 'None'.tr()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => guarded(context, () async {
                    if (await _pick()) await _backUpNow();
                  }),
                ),
              ),
              SwitchListTile(
                title: Text('Encrypt with a passphrase'.tr()),
                subtitle: Text((s.autoBackupSealed
                        ? 'The passphrase is kept safely on this phone. You need it to restore on another one.'
                        : 'Off. Anyone who gets the files can read them.')
                    .tr()),
                value: s.autoBackupSealed,
                onChanged: (on) => guarded(context, () async {
                  final auto = ref.read(autoBackupProvider);
                  on ? await showSheet<void>(context, PassphraseSheet(auto.setPassphrase)) : await auto.setPassphrase(null);
                }),
              ),
              if (s.autoBackupSealed)
                ListTile(
                    title: Text('Change passphrase'.tr()),
                    subtitle: Text('For new files. Older ones keep the old one.'.tr()),
                    onTap: () => showSheet<void>(context, PassphraseSheet(ref.read(autoBackupProvider).setPassphrase))),
            ],
          ]),
        ),
        gap,
        Text(
            'Mint keeps its last 4 files in this folder and deletes only older ones it wrote itself. '
                    'A copy on this phone does not help if you lose the phone, so choose a memory card or copy the files elsewhere.'
                .tr(),
            style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }
}

/// Says what goes and what stays, then deletes everything.
class StartOverSheet extends ConsumerStatefulWidget {
  const StartOverSheet({super.key, required this.onBackup, required this.onDone});
  final Future<void> Function() onBackup;
  final VoidCallback onDone;
  @override
  ConsumerState<StartOverSheet> createState() => _StartOverSheetState();
}

class _StartOverSheetState extends ConsumerState<StartOverSheet> {
  bool _sure = false;

  Future<void> _delete() async {
    if (!_sure) throw RuleException('Turn on "I understand" first.'.tr());
    await ref.read(dbProvider).startOver();
    widget.onDone();
    // The data is gone by now, so nothing here may say that it was not.
    for (final step in [
      ref.read(captureProvider).applySettings, // Stops reading messages and drops the notifications kept.
      GlanceNative.keepBackups, // Or new backups would push out those of the old data.
      () => ref.read(autoBackupProvider).setPassphrase(null),
    ]) {
      try {
        await step();
      } catch (e, s) {
        FlutterError.reportError(FlutterErrorDetails(exception: e, stack: s, library: 'mint start over'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = ref.watch(settingsProvider.select((s) => s.lastBackupAt));
    final n = ref.watch(_txnCount).value;
    return FormSheet(
      title: 'Start again?'.tr(),
      saveLabel: 'Delete everything',
      danger: true,
      onSave: _delete,
      children: [
        Text('This deletes all accounts, transactions, budgets, debts, goals, what you own, photos and categories you made.'.tr()),
        if (n != null) Text('Transactions in Mint now: {now}'.tr({'now': n})),
        Text('Your PIN, language and look stay, and so do backup files you saved. Reading bank messages and the automatic backup are turned off.'
            .tr()),
        OutlinedButton.icon(
            onPressed: widget.onBackup, icon: const Icon(Icons.save_alt), label: Text('Export full backup'.tr())),
        Text('Last backup: {date}'.tr({'date': last == null ? 'Never'.tr() : shortDate(last)}),
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('I understand'.tr()),
            subtitle: Text('Without a backup, this cannot be undone.'.tr()),
            value: _sure,
            onChanged: (v) => setState(() => _sure = v)),
      ],
    );
  }
}

final _txnCount = StreamProvider.autoDispose((ref) => ref.watch(dbProvider).transactions.count().watchSingle());
