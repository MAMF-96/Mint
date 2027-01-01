import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show TableOrViewStatements, Value;
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/category_pictures.dart';
import '../models/money.dart';
import '../providers/lock_provider.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/backup/sealed.dart';
import '../services/backup/ledger_import.dart';
import '../services/glance_native.dart';
import '../services/capture_native.dart';
import '../services/native.dart';
import '../services/update_service.dart';
import '../widgets/common.dart';
import '../repositories/settings_repository.dart';
import '../widgets/fields.dart';
import '../widgets/split_fields.dart';
import '../widgets/theme.dart';
import 'alerts_screen.dart';
import 'backup_screens.dart';
import 'sms_review_screen.dart';
import 'export_sheet.dart';
import 'import_screen.dart';
import 'capture_rules_screen.dart';
import 'lock_screen.dart';
import 'transactions_screen.dart';
import 'online_prices.dart';
import 'update_dialog.dart';

void openRates(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const RatesScreen()));

/// The pages of Settings.
enum SettingsPart {
  look('Look & language', Icons.palette_outlined),
  money('Money & categories', Icons.payments_outlined),
  security('Security', Icons.lock_outline),
  messages('Bank messages', Icons.sms_outlined),
  backup('Backup & restore', Icons.save_alt),
  about('About & updates', Icons.info_outline);

  const SettingsPart(this._label, this.icon);
  final String _label;
  final IconData icon;
  String get label => _label.tr();
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key, this.part});

  /// Null for the list of all of them.
  final SettingsPart? part;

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

    final themes = {'system': 'System'.tr(), 'light': 'Light'.tr(), 'dark': 'Dark'.tr()};
    final messages = ref.watch(pendingSmsProvider).value?.length ?? 0;
    void go(Widget page) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

    if (part == null) {
      final warning = backupWarning(ref);
      Widget row(SettingsPart p) => ListTile(
          leading: Icon(p.icon),
          title: Text(p.label),
          subtitle: switch (p) {
            SettingsPart.messages when messages > 0 =>
              Text(trCount(messages, '{n} bank message to review', '{n} bank messages to review')),
            SettingsPart.backup when warning != null => Text(warning.text),
            _ => null,
          },
          trailing: Badge(
              isLabelVisible: p == SettingsPart.messages && messages > 0 || p == SettingsPart.backup && warning != null,
              child: const Icon(Icons.chevron_right)),
          onTap: () => go(SettingsScreen(part: p)));
      return Scaffold(
        appBar: AppBar(title: Text('Settings'.tr())),
        body: ListView(padding: pagePadding, children: [
          Card(child: Column(children: divided([row(SettingsPart.look), row(SettingsPart.money), row(SettingsPart.security)]))),
          gap,
          Card(
            child: Column(children: divided([
              row(SettingsPart.messages),
              ListTile(
                  leading: const Icon(Icons.notifications_none),
                  title: Text('Alerts'.tr()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => go(const AlertsScreen())),
              row(SettingsPart.backup),
            ])),
          ),
          gap,
          Card(child: row(SettingsPart.about)),
        ]),
      );
    }
    final rows = switch (part!) {
      SettingsPart.look => [
        ListTile(
          leading: const Icon(Icons.dark_mode_outlined),
          title: Text('Theme'.tr()),
          trailing: Text(themes[s.themeMode]!),
          onTap: () => pick('Theme'.tr(), s.themeMode, themes, (t) => dao.put('themeMode', t)),
        ),
        ListTile(
          leading: const Icon(Icons.language),
          title: Text('Language'.tr()),
          trailing: Text(s.arabic ? 'العربية' : 'English'),
          onTap: () => pick('Language'.tr(), s.arabic ? 'ar' : 'en', const {'en': 'English', 'ar': 'العربية'},
              (l) => dao.put('language', l)),
        ),
      ],
      SettingsPart.money => [
        ListTile(
          leading: const Icon(Icons.payments_outlined),
          title: Text('Main currency'.tr()),
          subtitle: Text('Totals and budgets use it'.tr()),
          trailing: Text(s.baseCurrency),
          onTap: () => pick('Main currency'.tr(), s.baseCurrency, {for (final c in currencies) c: c},
              (c) async {
            await ref.read(settingsRepoProvider).changeBaseCurrency(ref.read(ratesProvider), c);
            await ref.read(onlinePricesProvider).apply();
          }),
        ),
        ListTile(
            leading: const Icon(Icons.currency_exchange),
            title: Text('Exchange rates'.tr()),
            subtitle: Text('From the internet, or typed by you'.tr()),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openRates(context)),
        ListTile(
          leading: const Icon(Icons.event_outlined),
          title: Text('Month starts on'.tr()),
          subtitle: Text('Set it to your payday'.tr()),
          trailing: Text('Day {n}'.tr({'n': s.monthStartDay})),
          onTap: () => pick('Month starts on day'.tr(), s.monthStartDay, {for (var d = 1; d <= 28; d++) d: '$d'},
              (d) => dao.put('monthStartDay', '$d')),
        ),
        ListTile(
            leading: const Icon(Icons.category_outlined),
            title: Text('Categories & tags'.tr()),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(const CategoriesScreen())),
      ],
      SettingsPart.security => [
        SwitchListTile(
            secondary: const Icon(Icons.pin_outlined),
            title: Text('PIN lock'.tr()),
            subtitle: Text([
              'Locks when you leave the app and hides it from screenshots'.tr(),
              if (lock.hasPin) 'Widgets are off while you use a PIN, apart from “Add to Mint”.'.tr(),
            ].join('\n')),
            value: lock.hasPin,
            onChanged: (on) async {
              if (on &&
                  !await confirm(context, 'A PIN turns widgets off'.tr(),
                      '${'Mint widgets will stop working and disappear from your home screen. You cannot add them again until you turn the PIN off.'.tr()}\n\n${'Only “Add to Mint” stays. What you add with it goes to your cash account, after you confirm it in Mint.'.tr()}',
                      action: 'Continue')) {
                return;
              }
              if (context.mounted) showSheet<void>(context, PinSheet(remove: !on));
            }),
        if (lock.hasPin) ...[
          ListTile(leading: const Icon(Icons.password), title: Text('Change PIN'.tr()), onTap: () => showSheet(context, const PinSheet())),
          SwitchListTile(
            secondary: const Icon(Icons.fingerprint),
            title: Text('Fingerprint or face'.tr()),
            value: lock.biometrics,
            onChanged: (on) => guarded(context, () async {
              final auth = ref.read(authProvider);
              final notifier = ref.read(lockProvider.notifier);
              if (on) {
                if (!await auth.biometricsAvailable()) {
                  throw RuleException('Add a fingerprint or face in your phone settings first.'.tr());
                }
                if (!await notifier.whileAway(auth.authenticate)) return;
              }
              await notifier.setBiometrics(on);
            }),
          ),
        ],
        SwitchListTile(
            secondary: const Icon(Icons.visibility_off_outlined),
            title: Text('Hide amounts when face down'.tr()),
            subtitle: Text('Lay the phone on its face while Mint is open. The eye on Home shows them again.'.tr()),
            value: s.flipToHide,
            onChanged: (on) => guarded(context, () async {
                  if (on && !await GlanceNative.watchFlip(null)) {
                    throw RuleException('This phone has no motion sensor.'.tr());
                  }
                  await dao.put('flipToHide', '$on');
                })),
      ],
      SettingsPart.messages => [
        ListTile(
            leading: const Icon(Icons.rate_review_outlined),
            title: Text('Messages to review'.tr()),
            trailing: Badge(
                isLabelVisible: messages > 0, label: Text('$messages'), child: const Icon(Icons.chevron_right)),
            onTap: () => go(const SmsReviewScreen())),
        SwitchListTile(
          secondary: const Icon(Icons.sms_outlined),
          title: Text('Read bank SMS'.tr()),
          subtitle: _SwitchNote('Finds payments in your inbox. Read on this phone only.'.tr(),
              on: s.smsImport, allowed: Native.hasSmsPermission),
          value: s.smsImport,
          onChanged: (on) => guarded(context, () async {
            if (on && !await ref.read(lockProvider.notifier).whileAway(Native.requestSmsPermission)) {
              throw RuleException('Allow SMS for Mint in your phone settings.'.tr());
            }
            if (on) await ref.read(lockProvider.notifier).whileAway(CaptureNative.requestLiveSms);
            await ref.read(captureProvider).setSmsImport(on);
            if (on) await askForAlerts(ref);
            if (on) {
              final n = await ref.read(settingsRepoProvider).scanSms(ref.read(settingsProvider), DateTime.now());
              if (!context.mounted) return;
              toast(context,
                  n == 0 ? 'No bank messages found'.tr() : trCount(n, '{n} message to review', '{n} messages to review'));
            }
          }),
        ),
        if (s.smsImport)
          SwitchListTile(
              secondary: const Icon(Icons.auto_awesome_outlined),
              title: Text('Record clear messages by itself'.tr()),
              subtitle: Text('New purchases, withdrawals and other clear bank SMS are recorded when they arrive. Unclear ones still wait for you.'.tr()),
              value: s.autoSms,
              onChanged: (on) => guarded(context, () async {
                    await dao.put('autoSmsSince', on ? '${DateTime.now().millisecondsSinceEpoch}' : '');
                    await ref.read(captureProvider).applySettings();
                  })),
        SwitchListTile(
            secondary: const Icon(Icons.price_change_outlined),
            title: Text('Add InstaPay fees to transfers'.tr()),
            subtitle: Text('0.1% of what you send, from EGP 0.50 to EGP 20, as spending of its own. From bank messages, only for those that say InstaPay or instant transfer.'.tr()),
            value: s.instapayFees,
            onChanged: (on) => guarded(context, () => dao.put('instapayFees', '$on'))),
        if (s.smsImport)
          SwitchListTile(
            secondary: const Icon(Icons.mark_chat_unread_outlined),
            title: Text('Tell me when a bank SMS arrives'.tr()),
            subtitle: _SwitchNote('With the amount, the shop and the account. A locked phone that hides private notifications shows none of them.'.tr(),
                on: s.liveSms,
                allowed: () async =>
                    await CaptureNative.hasLiveSms() && await ref.read(reminderProvider).hasPermission()),
            value: s.liveSms,
            onChanged: (on) => guarded(context, () async {
              if (on) {
                final lock = ref.read(lockProvider.notifier);
                if (!await lock.whileAway(CaptureNative.requestLiveSms)) {
                  throw RuleException('Allow SMS for Mint in your phone settings.'.tr());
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
          secondary: const Icon(Icons.notifications_active_outlined),
          title: Text('Read payment notifications'.tr()),
          subtitle: _SwitchNote('For banks and wallets that tell you in their app instead of by SMS. Kept on this phone only.'.tr(),
              on: s.notificationImport, allowed: CaptureNative.hasNotificationAccess),
          value: s.notificationImport,
          onChanged: (on) => guarded(context, () => _setNotifications(context, ref, on)),
        ),
        if (s.notificationImport)
          ListTile(
            leading: const Icon(Icons.admin_panel_settings_outlined),
            title: Text('Notification access in Android'.tr()),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => guarded(
                context, () => ref.read(lockProvider.notifier).whileAway(CaptureNative.openNotificationAccess)),
          ),
        ListTile(
            leading: const Icon(Icons.rule),
            title: Text('Keywords'.tr()),
            subtitle: Text('Words that help Mint read your bank messages'.tr()),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openCaptureRules(context)),
      ],
      SettingsPart.about => [
        const ListTile(leading: Icon(Icons.info_outline), title: Text('Mint ${UpdateService.version}')),
        ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: Text('Check for updates'.tr()),
            subtitle: Text('From the internet'.tr()),
            onTap: () => guarded(context, () async {
                  final update = await UpdateService.newer();
                  if (!context.mounted) return;
                  if (update == null) return toast(context, 'You have the newest version'.tr());
                  await offerUpdate(context, ref, update);
                })),
        SwitchListTile(
            secondary: const Icon(Icons.autorenew),
            title: Text('Check when Mint opens'.tr()),
            subtitle: Text('It asks for the newest version and sends none of your data.'.tr()),
            value: s.checkUpdates,
            onChanged: (on) => guarded(context, () => dao.put('checkUpdates', '$on'))),
        SwitchListTile(
            secondary: const Icon(Icons.image_search_outlined),
            title: Text('Find logos by itself'.tr()),
            subtitle: Text('While you add a company Mint does not know, it sends the name you type and nothing else.'.tr()),
            value: s.findLogos,
            onChanged: (on) => guarded(context, () => dao.put('findLogos', '$on'))),
      ],
      SettingsPart.backup => const <Widget>[],
    };
    return Scaffold(
      appBar: AppBar(title: Text(part!.label)),
      body: ListView(padding: pagePadding, children: [
        if (part == SettingsPart.backup)
          const _BackupSection()
        else
          Card(child: Column(children: divided(rows))),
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
typedef SwitchNote = _SwitchNote;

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
              text: 'Permission is off. Turn this off and on again to allow it.'.tr(),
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

    Future<void> save(String name, String mime, Future<void> Function(File file) build,
            {Future<void> Function()? onSaved}) =>
        guarded(context, () async {
          final path = await GlanceNative.withFile(name: name, (file) async {
            await build(file);
            return lock.whileAway(() => FlutterFileDialog.saveFile(
                params: SaveFileDialogParams(sourceFilePath: file.path, fileName: name, mimeTypesFilter: [mime])));
          });
          if (path == null) return;
          await onSaved?.call();
          if (context.mounted) toast(context, 'Saved {name}'.tr({'name': ltr(name)}));
        });

    Future<void> exportAll() async {
      final kind = await askBackupKind(context);
      if (kind == null || !context.mounted) return;
      final sealed = kind.passphrase != null;
      await save('mint-backup-$stamp.${sealed ? 'mint' : 'json'}',
          sealed ? 'application/octet-stream' : 'application/json',
          (file) async {
            await backup.exportTo(file);
            if (kind.passphrase case final passphrase?) await Sealed.sealFile(file, passphrase);
          },
          onSaved: () => db.settingsDao.put('lastBackupAt', DateTime.now().toIso8601String()));
    }

    Future<String?> open(List<String> extensions) async {
      final path = await lock.whileAway(() => FlutterFileDialog.pickFile(
          params: OpenFileDialogParams(fileExtensionsFilter: extensions)));
      if (path == null) return null;
      final file = File(path);
      try {
        return utf8.decode(await file.readAsBytes());
      } on FormatException {
        throw RuleException('This file is not UTF-8 text.'.tr());
      } finally {
        // The picker leaves a plain-text copy in the app cache.
        await file.delete();
      }
    }

    Future<void> importCsv() => guarded(context, () async {
          final text = await open(['csv', 'txt']);
          if (text == null) return;
          final table = CsvTable.parse(text);
          if (LedgerImport.fits(table)) {
            final ledger = await LedgerImport.read(db, ref.workspaceId, table, ref.read(settingsProvider).baseCurrency);
            if (context.mounted) await showSheet<void>(context, LedgerImportSheet(ledger));
            return;
          }
          final account = (ref.read(accountsProvider).value ?? const []).where((a) => !a.archived).firstOrNull ??
              (throw RuleException('Add an account first.'.tr()));
          if (!table.isMint) {
            final saved = await db.settingsDao.readSettings();
            if (!context.mounted) return;
            await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ImportScreen(text, saved)));
            return;
          }
          final result = await backup.previewCsv(text, ref.workspaceId, account, ref.read(ratesProvider));
          if (context.mounted) await confirmImport(context, backup, result, account);
        });

    final warning = backupWarning(ref);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (warning != null)
        Notice(
            icon: warning.failed ? Icons.sync_problem : Icons.save_alt,
            warning: warning.failed,
            text: warning.text,
            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AutoBackupScreen()))),
      gap,
      Card(
        child: Column(children: divided([
          ListTile(
              leading: const Icon(Icons.save_alt),
              title: Text('Export full backup'.tr()),
              subtitle: Text('${'Last backup: {date}'.tr({'date': lastBackup == null ? 'Never'.tr() : shortDate(lastBackup)})}'
                  '${photosNote(ref.watch(photoSizeProvider).value)}'),
              onTap: exportAll),
          ListTile(
              leading: const Icon(Icons.event_repeat),
              title: Text('Automatic backup'.tr()),
              subtitle: Text((ref.watch(settingsProvider.select((s) => s.autoBackup)) ? 'Every week' : 'Off').tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AutoBackupScreen()))),
          ListTile(
            leading: const Icon(Icons.restore),
            title: Text('Restore backup'.tr()),
            subtitle: Text('Replaces everything in the app'.tr()),
            onTap: () => guarded(context, () async {
              var text = await open(['json', 'mint']);
              if (text == null || !context.mounted) return;
              if (Sealed.isSealed(text)) {
                final file = Sealed.parse(text);
                text = null;
                await showSheet<void>(context, UnsealSheet(file, (t) => text = t));
                if (text == null) return;
              }
              final file = backup.readBackup(text!);
              final now = await db.transactions.count().getSingle();
              if (!context.mounted) return;
              if (!await confirm(context, 'Replace all data?'.tr(),
                  'Backup made: {date}\n'
                  'Transactions in the backup: {backup}\n'
                  'Transactions in Mint now: {now}\n\n'
                  'Everything now in Mint is deleted and replaced by the backup. This cannot be undone.'.tr({
                    'date': file.exportedAt == null ? 'date unknown'.tr() : shortDate(file.exportedAt!), //
                    'backup': file.transactions, 'now': now,
                  }),
                  action: 'Replace'.tr())) {
                return;
              }
              await backup.restore(file);
              // Another phone: the switches in the file are on, but Android has not been asked.
              final s = AppSettings(await db.settingsDao.readSettings());
              final reminders = ref.read(reminderProvider);
              final wants = s.reminders || s.weeklyDay != null || s.budgetAlerts || s.runOutAlerts || s.cardAlerts || s.postedAlerts;
              if (wants && !await reminders.hasPermission()) await lock.whileAway(reminders.requestPermission);
              if (!context.mounted) return;
              toast(context, 'Backup restored'.tr());
              if (!s.autoBackup &&
                  await confirm(context, 'Turn on automatic backup?'.tr(),
                      'Restoring does not turn it on, because this phone may need another folder.'.tr(), action: 'Choose a folder') &&
                  context.mounted) {
                await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AutoBackupScreen()));
              }
            }),
          ),
          ListTile(
              leading: const Icon(Icons.table_chart_outlined),
              title: Text('Export transactions'.tr()),
              subtitle: Text('CSV for Excel, or a report to print'.tr()),
              onTap: () async {
                ExportChoice? choice;
                await showSheet<void>(context, ExportSheet((c) => choice = c));
                if (choice case (:final from, :final to, :final report)?) {
                  await (report
                      ? save('mint-report-$stamp.html', 'text/html', (file) async => file.writeAsString(await buildReport(ref, from, to)))
                      : save('mint-transactions-$stamp.csv', 'text/csv',
                          (file) async => file.writeAsString(await backup.exportCsv(ref.workspaceId, from: from, to: to))));
                }
              }),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: Text('Import transactions'.tr()),
            subtitle: Text('A CSV file from your bank or another app'.tr()),
            onTap: importCsv,
          ),
        ])),
      ),
      gap,
      Card(
        child: ListTile(
          leading: Icon(Icons.restart_alt, color: Theme.of(context).colorScheme.error),
          title: Text('Delete everything and start again'.tr()),
          subtitle: Text('Empties Mint, as on the first day'.tr()),
          onTap: () async {
            var done = false;
            await showSheet<void>(context, StartOverSheet(onBackup: exportAll, onDone: () => done = true));
            if (!done || !context.mounted) return;
            toast(context, 'Everything was deleted. Mint starts again.'.tr());
            Navigator.popUntil(context, (r) => r.isFirst);
          },
        ),
      ),
    ]);
  }
}

class RatesScreen extends ConsumerWidget {
  const RatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rates = ref.watch(ratesProvider), s = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(title: Text('Exchange rates'.tr())),
      body: ListView(padding: pagePadding, children: [
        const OnlinePricesCard(),
        gap,
        Text((s.onlinePrices
                ? 'How many {base} is one unit? These are world rates, and your bank may differ. Tap one to type your own.'
                : 'How many {base} is one unit? Update these when they change.')
            .tr({'base': rates.base})),
        gap,
        Card(
          child: Column(children: [
            for (final c in {...currencies, ...rates.perUnit.keys})
              if (c != rates.base)
                ListTile(
                  title: Text(ltr('1 $c')),
                  subtitle: s.typed(c)
                      ? Text('Typed by you'.tr())
                      : s.prices?.rate(c, rates.base) == null ? null : Text('From the internet'.tr()),
                  trailing: Text(rates.perUnit[c] == null ? 'Not set'.tr() : ltr('${rates.base} ${_text(rates.perUnit[c]!)}')),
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
  late final _before = ref.read(ratesProvider).perUnit[widget.currency]?.toString() ?? '';
  late final _rate = TextEditingController(text: _before);

  @override
  void dispose() {
    _rate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    return FormSheet(
        title: '1 {from} in {to}'.tr({'from': widget.currency, 'to': ref.watch(ratesProvider).base}),
        onSave: () async {
          final v = double.tryParse(plainNumber(_rate.text)) ?? 0;
          if (v <= 0 || !v.isFinite) throw RuleException('Enter a rate above zero.'.tr());
          if (_rate.text == _before) return; // Not the user's own just because it was looked at.
          final db = ref.read(dbProvider);
          await db.transaction(() async {
            await db.settingsDao.setRate(widget.currency, v);
            await db.settingsDao.put('typed.${widget.currency}', 'true');
          });
        },
        children: [
          TextInput(_rate, 'Rate'.tr(), keyboard: const TextInputType.numberWithOptions(decimal: true)),
          Text('Reports convert past transactions at the current rate.'.tr(), style: Theme.of(context).textTheme.bodySmall),
          if (s.typed(widget.currency) && s.prices?.rate(widget.currency, s.baseCurrency) != null)
            OutlinedButton(
                onPressed: () => guarded(context, () async {
                      await ref.read(onlinePricesProvider).followRate(widget.currency);
                      if (context.mounted) Navigator.pop(context);
                    }),
                child: Text('Use the internet price'.tr())),
        ],
      );
  }
}

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(categoriesProvider).value ?? const [];
    final tags = ref.watch(tagsProvider).value ?? const <Tag>[];
    return Scaffold(
      appBar: AppBar(title: Text('Categories & tags'.tr())),
      body: ListView(padding: pagePadding, children: [
        Section('Tags'.tr(), action: 'Add'.tr(), onAction: () => showSheet(context, const TagSheet()), children: [
          if (tags.isEmpty) EmptyHint('A tag brings together spending from different categories, such as a trip or a wedding.'.tr()),
          for (final t in tags)
            ListTile(
                leading: const Icon(Icons.tag),
                title: Text(t.name),
                trailing: IconButton(
                    tooltip: 'Edit {name}'.tr({'name': t.name}),
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => showSheet(context, TagSheet(edit: t))),
                onTap: () => openTxns(context, t.name, TxFilter(tagId: t.id))),
        ]),
        for (final income in [false, true])
          Section((income ? 'Income' : 'Spending').tr(),
              action: 'Add'.tr(),
              onAction: () => showSheet(context, _CategorySheet(isIncome: income)),
              children: [
                for (final c in all)
                  if (c.isIncome == income)
                    ListTile(
                        leading: Mark.category(c.icon, size: 36),
                        title: Text(c.name.tr()),
                        onTap: () => showSheet(context, _CategorySheet(edit: c, isIncome: income))),
              ]),
      ]),
    );
  }
}

/// Asks for a new category and returns its id, or null when it was not saved.
Future<int?> newCategory(BuildContext context, {required bool isIncome}) async {
  int? id;
  await showSheet<void>(context, _CategorySheet(isIncome: isIncome, onAdded: (added) => id = added));
  return id;
}

class _CategorySheet extends ConsumerStatefulWidget {
  const _CategorySheet({this.edit, required this.isIncome, this.onAdded});
  final ValueChanged<int>? onAdded;
  final Category? edit;
  final bool isIncome;
  @override
  ConsumerState<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends ConsumerState<_CategorySheet> {
  late final _name = TextEditingController(text: widget.edit?.name.tr());
  /// The one tapped. Until then a new category gets what its name suggests.
  String? _picked;

  /// Null follows the icon, and [_newGroup] is one still to be typed.
  late String? _group = widget.edit?.groupName;
  final _groupName = TextEditingController();
  static const _newGroup = '';

  @override
  void dispose() {
    _name.dispose();
    _groupName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    final c = widget.edit;
    final all = ref.watch(categoriesProvider).value ?? const <Category>[];
    final groups = groupsIn(all);
    final used = {for (final o in all) if (o.id != c?.id) o.icon};
    final icon = _picked ?? c?.icon ?? freePicture(_name.text, used, isIncome: widget.isIncome);
    return FormSheet(
      title: (c == null ? 'New category' : 'Edit category').tr(),
      onSave: () async {
        final name = readText(_name, 'name');
        final typed = _group == _newGroup ? readText(_groupName, 'name') : null;
        final row = CategoriesCompanion(
            workspaceId: Value(ref.workspaceId),
            // A name shown in Arabic stays as it was, so it still follows the language.
            name: Value(name == c?.name.tr() ? c!.name : name),
            icon: Value(_picked ?? c?.icon ?? freePicture(name, used, isIncome: widget.isIncome)),
            isIncome: Value(widget.isIncome),
            // A group typed again is the one that is there.
            groupName: Value(typed == null
                ? _group
                : groups.where((g) => g.tr().toLowerCase() == typed.toLowerCase()).firstOrNull ?? typed));
        if (c == null) {
          final id = await db.into(db.categories).insert(row);
          return widget.onAdded?.call(id);
        }
        await (db.update(db.categories)..where((x) => x.id.equals(c.id))).write(row);
      },
      onDelete: c == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete {name}?'.tr({'name': c.name.tr()}),
                  'Its transactions stay, without a category. Its budget is deleted.'.tr())) {
                return false;
              }
              await db.planningDao.deleteCategory(c.id);
              return true;
            },
      children: [
        TextInput(_name, 'Name'.tr(), onChanged: (_) => setState(() {})),
        Text('Each category has a picture of its own. Those in use are not shown.'.tr(), style: Theme.of(context).textTheme.bodySmall),
        Wrap(children: [
          for (final e in categoryEmoji.entries)
            if (!used.contains(e.key) || e.key == icon)
            IconButton(
                tooltip: e.key.tr(),
                isSelected: e.key == icon,
                style: e.key == icon
                    ? IconButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.secondaryContainer)
                    : null,
                onPressed: () => setState(() => _picked = e.key),
                icon: Text(e.value.$1, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 22))),
        ]),
        if (!widget.isIncome) ...[
          Picker<String>(
              label: 'Group'.tr(),
              value: _group ?? groupOf(null, icon),
              items: {for (final g in groups) g: g.tr(), _newGroup: 'New group'.tr()},
              onChanged: (g) => setState(() => _group = g)),
          if (_group == _newGroup) TextInput(_groupName, 'Name of the group'.tr()),
        ],
      ],
    );
  }
}
