import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show TableOrViewStatements, Value;
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/lock_provider.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/capture_native.dart';
import '../services/native.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'capture_rules_screen.dart';
import 'lock_screen.dart';

void openRates(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const RatesScreen()));

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final lock = ref.watch(lockProvider);
    final dao = ref.read(dbProvider).settingsDao;

    Future<void> pick<T>(String title, T current, Map<T, String> options, Future<void> Function(T) onPick) async {
      final v = await showDialog<T>(
        context: context,
        builder: (c) => SimpleDialog(title: Text(title), children: [
          for (final o in options.entries)
            ListTile(
                title: Text(o.value),
                trailing: o.key == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, o.key)),
        ]),
      );
      if (v != null && context.mounted) await guarded(context, () => onPick(v));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: pagePadding, children: [
        Section('General', children: [
          ListTile(
            title: const Text('Main currency'),
            subtitle: const Text('Totals and budgets use it'),
            trailing: Text(s.baseCurrency),
            onTap: () => pick('Main currency', s.baseCurrency, {for (final c in currencies) c: c},
                (c) => ref.read(settingsRepoProvider).changeBaseCurrency(ref.read(ratesProvider), c)),
          ),
          ListTile(
              title: const Text('Exchange rates'),
              subtitle: const Text('Entered by hand'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openRates(context)),
          ListTile(
            title: const Text('Month starts on'),
            subtitle: const Text('Set it to your payday'),
            trailing: Text('Day ${s.monthStartDay}'),
            onTap: () => pick('Month starts on day', s.monthStartDay, {for (var d = 1; d <= 28; d++) d: '$d'},
                (d) => dao.put('monthStartDay', '$d')),
          ),
          ListTile(
              title: const Text('Categories'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                  context, MaterialPageRoute<void>(builder: (_) => const CategoriesScreen()))),
          ListTile(
            title: const Text('Theme'),
            trailing: Text(s.themeMode[0].toUpperCase() + s.themeMode.substring(1)),
            onTap: () => pick('Theme', s.themeMode, const {'system': 'System', 'light': 'Light', 'dark': 'Dark'},
                (t) => dao.put('themeMode', t)),
          ),
        ]),
        Section('Security', children: [
          SwitchListTile(
              title: const Text('PIN lock'),
              subtitle: const Text('Locks when you leave the app and hides it from screenshots'),
              value: lock.hasPin,
              onChanged: (on) => showSheet(context, PinSheet(remove: !on))),
          if (lock.hasPin) ...[
            ListTile(title: const Text('Change PIN'), onTap: () => showSheet(context, const PinSheet())),
            SwitchListTile(
              title: const Text('Fingerprint or face'),
              value: lock.biometrics,
              onChanged: (on) => guarded(context, () async {
                final auth = ref.read(authProvider);
                final notifier = ref.read(lockProvider.notifier);
                if (on) {
                  if (!await auth.biometricsAvailable()) {
                    throw RuleException('Add a fingerprint or face in your phone settings first.');
                  }
                  if (!await notifier.whileAway(auth.authenticate)) return;
                }
                await notifier.setBiometrics(on);
              }),
            ),
          ],
        ]),
        Section('Automation', children: [
          SwitchListTile(
            title: const Text('Due date reminders'),
            subtitle: _SwitchNote('9:00 the day before and on the day',
                on: s.reminders, allowed: () => ref.read(reminderProvider).hasPermission()),
            value: s.reminders,
            onChanged: (on) => guarded(context, () async {
              final reminders = ref.read(reminderProvider);
              if (on && !await ref.read(lockProvider.notifier).whileAway(reminders.requestPermission)) {
                throw RuleException('Allow notifications for Mint in your phone settings.');
              }
              // The app root schedules or clears reminders when this changes.
              await dao.put('reminders', '$on');
            }),
          ),
          SwitchListTile(
            title: const Text('Read bank SMS'),
            subtitle: _SwitchNote('Finds payments in your inbox for you to approve. Read on this phone only.',
                on: s.smsImport, allowed: Native.hasSmsPermission),
            value: s.smsImport,
            onChanged: (on) => guarded(context, () async {
              if (on && !await ref.read(lockProvider.notifier).whileAway(Native.requestSmsPermission)) {
                throw RuleException('Allow SMS for Mint in your phone settings.');
              }
              await dao.put('smsImport', '$on');
              await ref.read(captureProvider).applySettings();
              if (on) {
                final n = await ref.read(settingsRepoProvider).scanSms(ref.read(settingsProvider), DateTime.now());
                if (context.mounted) toast(context, n == 0 ? 'No bank messages found' : '$n messages to review on Home');
              }
            }),
          ),
          if (s.smsImport)
            SwitchListTile(
              title: Text('Tell me when a bank SMS arrives'.tr()),
              subtitle: _SwitchNote('A notification to tap, without the amount or any name. The message is read when you open Mint.'.tr(),
                  on: s.liveSms,
                  allowed: () async =>
                      await CaptureNative.hasLiveSms() && await ref.read(reminderProvider).hasPermission()),
              value: s.liveSms,
              onChanged: (on) => guarded(context, () async {
                if (on) {
                  final lock = ref.read(lockProvider.notifier);
                  if (!await lock.whileAway(CaptureNative.requestLiveSms)) {
                    throw RuleException('Allow SMS for Mint in your phone settings.');
                  }
                  if (!await lock.whileAway(ref.read(reminderProvider).requestPermission)) {
                    throw RuleException('Android does not let Mint show notifications, so it cannot tell you. Allow notifications for Mint in your phone settings.'.tr());
                  }
                }
                await dao.put('liveSms', '$on');
                await ref.read(captureProvider).applySettings();
              }),
            ),
          SwitchListTile(
            title: Text('Read payment notifications'.tr()),
            subtitle: _SwitchNote('For banks and wallets that tell you in their app instead of by SMS. Kept on this phone only.'.tr(),
                on: s.notificationImport, allowed: CaptureNative.hasNotificationAccess),
            value: s.notificationImport,
            onChanged: (on) => guarded(context, () => _setNotifications(context, ref, on)),
          ),
          if (s.notificationImport)
            ListTile(
              title: Text('Notification access in Android'.tr()),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => guarded(
                  context, () => ref.read(lockProvider.notifier).whileAway(CaptureNative.openNotificationAccess)),
            ),
          ListTile(
              title: Text('Message rules'.tr()),
              subtitle: Text('What Mint has learned about your bank messages'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openCaptureRules(context)),
        ]),
        const _BackupSection(),
        const Section('About', children: [
          ListTile(
              title: Text('Mint 1.0.0'),
              subtitle: Text('Works fully offline. The app has no internet permission, so nothing can leave this phone unless you export it.')),
        ]),
      ]),
    );
  }
}

Future<void> _setNotifications(BuildContext context, WidgetRef ref, bool on) async {
  final capture = ref.read(captureProvider);
  if (!on) {
    final waiting = await capture.waitingNotifications();
    if (!context.mounted) return;
    if (waiting > 0 &&
        !await confirm(context, 'Turn off and delete?'.tr(),
            trCount(waiting, '1 payment from notifications is waiting for review. It will be deleted.',
                '{n} payments from notifications are waiting for review. They will be deleted.'),
            action: 'Turn off'.tr())) {
      return;
    }
    return capture.setNotificationImport(false);
  }
  final hasAccess = await CaptureNative.hasNotificationAccess();
  if (!context.mounted) return;
  if (!await confirm(
      context,
      'Read payment notifications?'.tr(),
      [
        'Mint keeps only notifications with an amount and a word such as “paid” or “received”. It skips codes, SMS and chat apps, and you approve each payment.'.tr(),
        if (!hasAccess) ...[
          'Android opens its settings next. Turn Mint on there.'.tr(),
          'If Android says the setting is restricted, open App info for Mint, tap the menu at the top, choose “Allow restricted settings” and try again.'.tr(),
        ],
      ].join('\n\n'),
      action: 'Continue'.tr())) {
    return;
  }
  // First, because Android lists only apps that have this switched on.
  await capture.setNotificationImport(true);
  if (!hasAccess) await ref.read(lockProvider.notifier).whileAway(CaptureNative.openNotificationAccess);
}

/// Text under a switch that needs an Android permission. Says so when the
/// switch is on but the permission was taken away.
class _SwitchNote extends StatefulWidget {
  const _SwitchNote(this.text, {required this.on, required this.allowed});
  final String text;
  final bool on;
  final Future<bool> Function() allowed;
  @override
  State<_SwitchNote> createState() => _SwitchNoteState();
}

class _SwitchNoteState extends State<_SwitchNote> {
  late final _lifecycle = AppLifecycleListener(onResume: _check);
  bool _allowed = true;

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _check();
  }

  @override
  void didUpdateWidget(_SwitchNote old) {
    super.didUpdateWidget(old);
    if (widget.on != old.on) _check();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (!widget.on) return;
    var allowed = true;
    try {
      allowed = await widget.allowed();
    } catch (_) {
      // Not known, so claim nothing.
    }
    if (mounted) setState(() => _allowed = allowed);
  }

  @override
  Widget build(BuildContext context) => widget.on && !_allowed
      ? Text.rich(TextSpan(text: '${widget.text}\n', children: [
          TextSpan(
              text: 'Permission is off. Turn this off and on again to allow it.',
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]))
      : Text(widget.text);
}

class _BackupSection extends ConsumerWidget {
  const _BackupSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.read(dbProvider);
    final backup = ref.read(backupProvider);
    final lock = ref.read(lockProvider.notifier);
    final lastBackup = ref.watch(settingsProvider.select((s) => s.lastBackupAt));
    final stamp = DateTime.now().toIso8601String().substring(0, 10);

    Future<void> save(String name, String mime, Future<String> Function() build,
            {Future<void> Function()? onSaved}) =>
        guarded(context, () async {
          final data = utf8.encode(await build());
          final path = await lock.whileAway(() => FlutterFileDialog.saveFile(
              params: SaveFileDialogParams(data: data, fileName: name, mimeTypesFilter: [mime])));
          if (path == null) return;
          await onSaved?.call();
          if (context.mounted) toast(context, 'Saved $name');
        });

    Future<String?> open(List<String> extensions) async {
      final path = await lock.whileAway(() => FlutterFileDialog.pickFile(
          params: OpenFileDialogParams(fileExtensionsFilter: extensions)));
      if (path == null) return null;
      final file = File(path);
      try {
        return utf8.decode(await file.readAsBytes());
      } on FormatException {
        throw RuleException('This file is not UTF-8 text.');
      } finally {
        // The picker leaves a plain-text copy in the app cache.
        await file.delete();
      }
    }

    return Section('Backup & restore', children: [
      ListTile(
          leading: const Icon(Icons.save_alt),
          title: const Text('Export full backup'),
          subtitle: Text('JSON. Not encrypted, so keep it somewhere safe.\n'
              'Last backup: ${lastBackup == null ? 'Never' : shortDate(lastBackup)}'),
          onTap: () => save('mint-backup-$stamp.json', 'application/json', backup.exportJson,
              onSaved: () => db.settingsDao.put('lastBackupAt', DateTime.now().toIso8601String()))),
      ListTile(
        leading: const Icon(Icons.restore),
        title: const Text('Restore backup'),
        subtitle: const Text('Replaces everything in the app'),
        onTap: () => guarded(context, () async {
          final text = await open(['json']);
          if (text == null) return;
          final file = backup.readBackup(text);
          final now = await db.transactions.count().getSingle();
          if (!context.mounted) return;
          if (!await confirm(context, 'Replace all data?',
              'Backup made: ${file.exportedAt == null ? 'date unknown' : shortDate(file.exportedAt!)}\n'
              'Transactions in the backup: ${file.transactions}\n'
              'Transactions in Mint now: $now\n\n'
              'Everything now in Mint is deleted and replaced by the backup. This cannot be undone.',
              action: 'Replace')) {
            return;
          }
          await backup.restore(file);
          if (context.mounted) toast(context, 'Backup restored');
        }),
      ),
      ListTile(
          leading: const Icon(Icons.table_chart_outlined),
          title: const Text('Export transactions'),
          subtitle: const Text('CSV for Excel'),
          onTap: () => save('mint-transactions-$stamp.csv', 'text/csv', () => backup.exportCsv(ref.workspaceId))),
      ListTile(
        leading: const Icon(Icons.upload_file_outlined),
        title: const Text('Import transactions'),
        subtitle: const Text('From a CSV file'),
        onTap: () => guarded(context, () async {
          final text = await open(['csv', 'txt']);
          if (text == null) return;
          final account = (ref.read(accountsProvider).value ?? const []).where((a) => !a.archived).firstOrNull ??
              (throw RuleException('Add an account first.'));
          final result = await backup.previewCsv(text, ref.workspaceId, account, ref.read(ratesProvider));
          if (!context.mounted) return;
          final details = [
            if (result.duplicates > 0) '${result.duplicates} already in Mint and skipped.',
            if (result.problems.isNotEmpty) '${result.problems.length} rows cannot be read:',
            ...result.problems.take(5),
            if (result.problems.length > 5) 'and ${result.problems.length - 5} more',
          ].join('\n');
          if (result.rows.isEmpty) throw RuleException('Nothing to import.\n$details');
          if (!await confirm(context, 'Import ${result.rows.length} transactions?',
              'Rows without a matching account go to ${account.name}.\n$details',
              action: 'Import')) {
            return;
          }
          await backup.saveCsv(result);
          if (context.mounted) toast(context, 'Imported ${result.rows.length} transactions');
        }),
      ),
    ]);
  }
}

class RatesScreen extends ConsumerWidget {
  const RatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rates = ref.watch(ratesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Exchange rates')),
      body: ListView(padding: pagePadding, children: [
        Text('How many ${rates.base} is one unit? Mint is offline, so update these when they change.'),
        gap,
        Card(
          child: Column(children: [
            for (final c in {...currencies, ...rates.perUnit.keys})
              if (c != rates.base)
                ListTile(
                  title: Text('1 $c'),
                  trailing: Text(rates.perUnit[c] == null ? 'Not set' : '${rates.base} ${_text(rates.perUnit[c]!)}'),
                  onTap: () => showSheet(context, _RateSheet(c)),
                ),
          ]),
        ),
      ]),
    );
  }

  static String _text(double r) => double.parse(r.toStringAsPrecision(6)).toString();
}

class _RateSheet extends ConsumerStatefulWidget {
  const _RateSheet(this.currency);
  final String currency;
  @override
  ConsumerState<_RateSheet> createState() => _RateSheetState();
}

class _RateSheetState extends ConsumerState<_RateSheet> {
  late final _rate = TextEditingController(text: ref.read(ratesProvider).perUnit[widget.currency]?.toString());

  @override
  void dispose() {
    _rate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: '1 ${widget.currency} in ${ref.watch(ratesProvider).base}',
        onSave: () async {
          final v = double.tryParse(plainNumber(_rate.text)) ?? 0;
          if (v <= 0 || !v.isFinite) throw RuleException('Enter a rate above zero.');
          await ref.read(dbProvider).settingsDao.setRate(widget.currency, v);
        },
        children: [
          TextInput(_rate, 'Rate', keyboard: const TextInputType.numberWithOptions(decimal: true)),
          Text('Reports convert past transactions at the current rate.', style: Theme.of(context).textTheme.bodySmall),
        ],
      );
}

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(categoriesProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      body: ListView(padding: pagePadding, children: [
        for (final income in [false, true])
          Section(income ? 'Income' : 'Spending',
              action: 'Add',
              onAction: () => showSheet(context, _CategorySheet(isIncome: income)),
              children: [
                for (final c in all)
                  if (c.isIncome == income)
                    ListTile(
                        leading: Mark.category(c.icon, size: 36),
                        title: Text(c.name),
                        onTap: () => showSheet(context, _CategorySheet(edit: c, isIncome: income))),
              ]),
      ]),
    );
  }
}

class _CategorySheet extends ConsumerStatefulWidget {
  const _CategorySheet({this.edit, required this.isIncome});
  final Category? edit;
  final bool isIncome;
  @override
  ConsumerState<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends ConsumerState<_CategorySheet> {
  late final _name = TextEditingController(text: widget.edit?.name);
  late String _icon = widget.edit?.icon ?? 'other';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    final c = widget.edit;
    return FormSheet(
      title: c == null ? 'New category' : 'Edit category',
      onSave: () async {
        final row = CategoriesCompanion(
            workspaceId: Value(ref.workspaceId),
            name: Value(readText(_name, 'name')),
            icon: Value(_icon),
            isIncome: Value(widget.isIncome));
        c == null
            ? await db.into(db.categories).insert(row)
            : await (db.update(db.categories)..where((x) => x.id.equals(c.id))).write(row);
      },
      onDelete: c == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete ${c.name}?',
                  'Its transactions stay, without a category. Its budget is deleted.')) {
                return false;
              }
              await (db.delete(db.categories)..where((x) => x.id.equals(c.id))).go();
              return true;
            },
      children: [
        TextInput(_name, 'Name'),
        Wrap(children: [
          for (final e in categoryEmoji.entries)
            IconButton(
                tooltip: e.key,
                isSelected: e.key == _icon,
                style: e.key == _icon
                    ? IconButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.secondaryContainer)
                    : null,
                onPressed: () => setState(() => _icon = e.key),
                icon: Text(e.value.$1, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 22))),
        ]),
      ],
    );
  }
}
