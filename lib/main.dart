import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data/db/database.dart';
import 'l10n/tr.dart';
import 'models/money.dart';
import 'models/brands.dart';
import 'services/logo_service.dart';
import 'providers/glance_provider.dart';
import 'providers/lock_provider.dart';
import 'providers/providers.dart';
import 'quick_add.dart';
import 'repositories/ledger_repository.dart';
import 'repositories/settings_repository.dart';
import 'screens/draft_sheets.dart';
import 'screens/home_shell.dart';
import 'screens/lock_screen.dart';
import 'screens/quick_entry_sheet.dart';
import 'screens/sms_review_screen.dart';
import 'services/capture_native.dart';
import 'services/glance_native.dart';
import 'services/native.dart';
import 'services/reminder_service.dart';
import 'widgets/common.dart';
import 'widgets/theme.dart';

void main() => runApp(const ProviderScope(child: MintApp()));

/// Started by Capture.kt, without a screen, when a bank SMS comes or the widgets are out of date while the app is closed.
@pragma('vm:entry-point')
Future<void> smsArrived() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  const channel = MethodChannel('mint/arrived');
  Map<String, Object?>? result;
  final db = MintDatabase();
  try {
    // For the text of the notification. The app does this in providers.dart.
    final s = AppSettings(await db.settingsDao.readSettings());
    useArabic = s.arabic;
    hideAmounts = s.amountsHidden;
    final message = (await channel.invokeMethod<Map>('message'))!;
    result = message['widgets'] == true ? {'glance': await glanceNow(db)} : await CaptureNative.answer(message, SettingsRepository(db));
  } finally {
    await db.close();
    await channel.invokeMethod('done', result);
  }
}

/// Started by AddActivity.kt for the home-screen button and the quick settings tile.
@pragma('vm:entry-point')
void quickAdd() => runApp(const ProviderScope(child: QuickAddApp()));

class MintApp extends ConsumerStatefulWidget {
  const MintApp({super.key});
  @override
  ConsumerState<MintApp> createState() => _MintAppState();
}

class _MintAppState extends ConsumerState<MintApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CaptureNative.listen(repository: () => ref.read(settingsRepoProvider), changed: () {
      final db = ref.read(dbProvider);
      db.markTablesUpdated(db.allTables);
    }, newDay: () => ref.read(todayProvider.notifier).refresh());
    ref.listenManual(logosProvider, (_, now) => ownLogos.value = readLogos(now), fireImmediately: true);
    // Once the settings and rates have loaded.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) ref.read(lockProvider.notifier).onBackground();
    if (state == AppLifecycleState.resumed) {
      _askDrafts = true;
      ref.read(todayProvider.notifier).refresh();
      _refresh();
    }
  }

  /// The phone's language counts until one is chosen in Settings.
  @override
  void didChangeLocales(List<Locale>? locales) => ref.invalidate(settingsProvider);

  bool _refreshing = false, _askedLive = false;

  /// Work due on every open: automatic transactions, new bank SMS and a
  /// request from the home-screen widget.
  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      await ref.read(settingsReadyProvider.future);
      ref.read(arabicProvider); // Sets the language before a notification is written.
      final now = DateTime.now();
      // Not awaited: a slow connection holds nothing up.
      unawaited(_step('prices', () async {
        try {
          await ref.read(onlinePricesProvider).refresh(now);
        } on RuleException {
          // No connection. The last prices stay, and the next open tries again.
        }
      }));
      await _step('recurring', () async {
        final posted = await ref.read(planningProvider).postDue(now, ref.read(ratesProvider));
        if (posted > 0 && ref.read(settingsProvider).postedAlerts) {
          await ref.read(reminderProvider).show(Alert.posted,
              trCount(posted, 'Mint recorded a planned payment.', 'Mint recorded {n} planned payments.'));
        }
      });
      final settings = ref.read(settingsProvider);
      if (settings.smsImport) {
        await _step('alerts', () => askForAlerts(ref));
        // With SMS allowed already, Android grants this without a question. It lets Mint record while closed.
        await _step('live messages', () async {
          if (_askedLive || !settings.autoSms || !await Native.hasSmsPermission() || await CaptureNative.hasLiveSms()) return;
          _askedLive = true;
          await ref.read(lockProvider.notifier).whileAway(CaptureNative.requestLiveSms);
        });
        // Fails when the permission was revoked: Settings shows how to fix it.
        await _step('sms', () => ref.read(settingsRepoProvider).scanSms(settings, now));
        await _step('clear messages', () async {
          final ws = ref.read(workspaceProvider), context = navigatorKey.currentContext;
          if (ws == null) return;
          final n = await ref.read(settingsRepoProvider).addClear(settings, ws.id, ref.read(ratesProvider));
          if (n > 0 && context != null && context.mounted) {
            toast(context, trCount(n, 'Recorded 1 bank message.', 'Recorded {n} bank messages.'));
          }
        });
      }
      await _step('capture', () async {
        final capture = ref.read(captureProvider);
        await capture.applySettings();
        if (settings.notificationImport) await capture.drainNotifications();
        if (await CaptureNative.takeReviewRequest()) _reviewRequested = true;
        _tracked = await CaptureNative.takeTracked() ?? _tracked;
      });
      _openReview();
      await _openTracked();
      await _step('shortcut', () async {
        if (await Native.takeAddRequest()) _addRequested = true;
      });
      await _step('tab', () async => tabRequest.value = await GlanceNative.takeTab() ?? tabRequest.value);
      _openAdd();
      _openDrafts();
      await _step('backup', () => ref.read(autoBackupProvider).run(DateTime.now()));
    } finally {
      _refreshing = false;
    }
  }

  static Future<void> _step(String name, Future<void> Function() action) async {
    try {
      await action();
    } catch (e, s) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: s, library: 'mint $name'));
    }
  }

  bool _reviewRequested = false;
  void _openReview() {
    final navigator = navigatorKey.currentState;
    if (!_reviewRequested || navigator == null || ref.read(workspaceProvider) == null) return;
    if (ref.read(lockProvider).status != LockStatus.unlocked) return;
    _reviewRequested = false;
    if (SmsReviewScreen.isOpen) return;
    navigator.push(MaterialPageRoute<void>(builder: (_) => const SmsReviewScreen()));
  }

  int? _tracked;
  Future<void> _openTracked() async {
    final id = _tracked;
    if (id == null || ref.read(workspaceProvider) == null || ref.read(lockProvider).status != LockStatus.unlocked) return;
    _tracked = null;
    final db = ref.read(dbProvider);
    final t = await (db.select(db.transactions)..where((x) => x.id.equals(id))).getSingleOrNull();
    final context = navigatorKey.currentContext;
    if (t == null || context == null || !context.mounted) return;
    // Home asks which account it is.
    if (ref.read(settingsProvider).askAccounts[id]?.account == t.accountId) return;
    if (t.type.isExpense || t.type.isIncome || t.type == TxType.transfer) showSheet(context, QuickEntrySheet(edit: t));
  }

  /// Once each time the app is opened. After that Home has a card for it.
  bool _askDrafts = true;
  void _openDrafts() {
    final navigator = navigatorKey.currentState;
    if (!_askDrafts || navigator == null || ref.read(workspaceProvider) == null) return;
    if (ref.read(lockProvider).status != LockStatus.unlocked || ref.read(settingsProvider).drafts.isEmpty) return;
    _askDrafts = false;
    // Not over what the user was in the middle of, or what a notification opened.
    if (!navigator.canPop()) showSheet<void>(navigator.context, const DraftsSheet());
  }

  bool _addRequested = false;
  void _openAdd() {
    final context = navigatorKey.currentContext;
    if (!_addRequested || context == null || ref.read(workspaceProvider) == null) return;
    if (ref.read(lockProvider).status != LockStatus.unlocked) return;
    _addRequested = false;
    showSheet(context, const QuickEntrySheet());
  }

  @override
  Widget build(BuildContext context) {
    final locked = ref.watch(lockProvider.select((s) => s.status)) != LockStatus.unlocked;
    ref.listen(lockProvider, (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => _openAdd()));
    ref.listen(lockProvider, (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => _openReview()));
    ref.listen(lockProvider, (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => _openTracked()));
    ref.listen(lockProvider, (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => _openDrafts()));
    // Keep reminders in step with every change to bills and debts.
    ref.listen(
        reminderPlanProvider,
        (_, next) => _step('reminders', () async {
              if (next != null) await ref.read(reminderProvider).schedule(next, DateTime.now());
            }));
    ref.watch(glanceSyncProvider);
    ref.watch(hideAmountsProvider);
    // Text already on screen was made with the old setting.
    for (final p in [hideAmountsProvider, arabicProvider]) {
      ref.listen(p, (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => rebuildAll()));
    }
    final arabic = ref.watch(arabicProvider);
    return MaterialApp(
      title: 'Mint',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: mintTheme(Brightness.light),
      darkTheme: mintTheme(Brightness.dark),
      themeMode: ThemeMode.values.byName(ref.watch(settingsProvider).themeMode),
      locale: Locale(arabic ? 'ar' : 'en'),
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // A new key, because constant widgets would keep the old language.
      home: HomeShell(key: ValueKey(arabic)),
      // Above the navigator, so sheets and pages keep their state under the lock.
      builder: (context, child) => Stack(children: [
        Offstage(offstage: locked, child: ExcludeFocus(excluding: locked, child: child!)),
        if (locked) const Positioned.fill(child: _LockLayer()),
      ]),
    );
  }
}

/// The lock screen has text fields, which need an Overlay of their own here.
class _LockLayer extends StatelessWidget {
  const _LockLayer();
  @override
  Widget build(BuildContext context) =>
      Overlay(initialEntries: [OverlayEntry(builder: (_) => const LockScreen())]);
}
