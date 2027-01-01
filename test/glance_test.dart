import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/ar.dart';
import 'package:mint/l10n/ar_glance.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/main.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/glance_provider.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/alerts_screen.dart';
import 'package:mint/screens/backup_screens.dart';
import 'package:mint/services/auth_service.dart';
import 'package:mint/services/auto_backup.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/services/backup/sealed.dart';
import 'package:mint/services/reminder_service.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

class _FakeLock extends LockNotifier {
  _FakeLock(this._initial);
  final AppLock _initial;
  @override
  AppLock build() => _initial;
  void change(AppLock to) => state = to;
}

class _FakeReminders extends ReminderService {
  final shown = <Alert>[];
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> show(Alert alert, String body) async => shown.add(alert);
  @override
  Future<void> schedule(ReminderPlan plan, DateTime now) async {}
}

const _open = AppLock(LockStatus.unlocked), _pin = AppLock(LockStatus.unlocked, hasPin: true);

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late MintDatabase db;
  late List<MethodCall> calls;
  late List<String> pushed;
  Object? folder;
  Object Function()? onWrite;
  late List<File> handed; // Private files given to Kotlin.
  late List<int> written;

  /// Stands in for Kotlin: "encryption" that checks the passphrase and header.
  Object? fake(MethodCall call) {
    calls.add(call);
    File data() {
      handed.add(File((call.arguments as Map)['path'] as String));
      return handed.last;
    }

    switch (call.method) {
      case 'push':
        pushed.add(call.arguments as String);
      case 'watchFlip':
        return true;
      case 'folder':
        return folder;
      case 'writeBackup':
        written = data().readAsBytesSync();
        return onWrite?.call();
      case 'crypt':
        final a = call.arguments as Map;
        final tag = utf8.encode('${a['passphrase']}|${utf8.decode(a['header'] as List<int>)}|'.padRight(20));
        final file = data(), bytes = file.readAsBytesSync();
        if (a['encrypt'] == true) {
          file.writeAsBytesSync([...tag, ...bytes]);
        } else {
          if (bytes.length < tag.length || !_same(bytes.sublist(0, tag.length), tag)) throw PlatformException(code: 'bad');
          file.writeAsBytesSync(bytes.sublist(tag.length));
        }
    }
    return null;
  }

  setUp(() async {
    db = await openTestDb();
    calls = [];
    pushed = [];
    folder = 'Backups';
    onWrite = null;
    handed = [];
    written = [];
    FlutterSecureStorage.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('mint/glance'), (c) async => fake(c));
    messenger.setMockMethodCallHandler(const MethodChannel('mint/native'), (_) async => null);
  });
  tearDown(() async {
    expect(handed.where((f) => f.parent.existsSync()), isEmpty); // Deleted after success and failure.
    hideAmounts = false;
    useArabic = false;
    await db.close();
  });

  group('hidden amounts', () {
    test('every amount for display is masked, and nothing that is saved', () async {
      hideAmounts = true;
      expect(formatMoney(-123450, 'EGP', sign: true), 'EGP •••');
      expect(formatCompact(123450, 'EGP'), '•••');
      expect(hideDigits('Paid EGP 1,234.50 at Shop, متاح ٥٠٠'), 'Paid EGP ••• at Shop, متاح •••');
      expect(moneyToInput(123450, 'EGP'), '1234.50');
      final ws = await db.ws(), cash = await db.cash(ws);
      await LedgerRepository(db).saveTxn(
          workspaceId: ws, type: TxType.expense, amount: 123450, currency: 'EGP', account: cash,
          date: DateTime(2026, 1, 2), title: 'x', rates: egp);
      final backup = BackupService(db);
      for (final text in [await backup.exportCsv(ws), await backup.exportJson()]) {
        expect(text, isNot(contains('•')));
      }
      expect(await backup.exportCsv(ws), contains('1234.50'));
    });

    testWidgets('the eye masks a screen that is already open, and flipping the phone does too', (tester) async {
      tester.view
        ..physicalSize = const Size(400, 860)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        final cash = await db.cash(await db.ws());
        await (db.update(db.accounts)..where((a) => a.id.equals(cash.id)))
            .write(const AccountsCompanion(openingBalance: Value(77700)));
        await db.settingsDao.put('flipToHide', 'true');
      });
      await tester.pumpWidget(ProviderScope(overrides: [
        dbProvider.overrideWithValue(db),
        lockProvider.overrideWith(() => _FakeLock(_open)),
        reminderProvider.overrideWithValue(_FakeReminders()),
      ], child: const MintApp()));
      await tester.pumpAndSettle();
      expect(find.text('EGP 777'), findsWidgets);
      await tester.tap(find.byTooltip('Hide amounts'));
      await tester.pumpAndSettle();
      expect(find.text('EGP 777'), findsNothing);
      expect(find.text('EGP •••'), findsWidgets);
      await tester.tap(find.byTooltip('Show amounts'));
      await tester.pumpAndSettle();
      expect(find.text('EGP 777'), findsWidgets);
      await messenger.handlePlatformMessage(
          'mint/glance', const StandardMethodCodec().encodeMethodCall(const MethodCall('flipped')), (_) {});
      await tester.pumpAndSettle();
      expect(find.text('EGP 777'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('widgets', () {
    Future<(ProviderContainer, _FakeLock)> start(AppLock initial, {ReminderService? service}) async {
      final lock = _FakeLock(initial);
      final c = ProviderContainer(overrides: [
        dbProvider.overrideWithValue(db),
        lockProvider.overrideWith(() => lock),
        reminderProvider.overrideWithValue(service ?? _FakeReminders()),
      ]);
      addTearDown(c.dispose);
      c.listen(glanceSyncProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      return (c, lock);
    }

    Map last() => jsonDecode(pushed.last) as Map;

    test('show the numbers, and say how long they are true for', () async {
      final ws = await db.ws(), cash = await db.cash(ws);
      final now = DateTime.now(), today = dayOf(now);
      final period = Period.containing(today, 1);
      await db.planningDao.setBudget(ws, null, 3100000, 80);
      await LedgerRepository(db).saveTxn(
          workspaceId: ws, type: TxType.expense, amount: 100000, currency: 'EGP', account: cash, date: today, title: 'x', rates: egp);
      for (var i = 0; i < 4; i++) {
        await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
            workspaceId: ws, title: 'Bill $i', type: TxType.expense, amount: 5000, currency: 'EGP', accountId: cash.id,
            autoPost: const Value(false), frequency: Frequency.yearly,
            startDate: DateTime(today.year, today.month, today.day + 32 + i)));
        await db.into(db.accounts).insert(AccountsCompanion.insert(
            workspaceId: ws, name: 'Dollars $i', type: AccountType.bank, currency: 'USD', openingBalance: const Value(100)));
      }
      for (final (name, days) in [('Late goal', -5), ('Trip', 60), ('House', 900)]) {
        await db.into(db.goals).insert(GoalsCompanion.insert(
            workspaceId: ws, name: name, target: 200000, currency: 'EGP',
            deadline: Value(DateTime(today.year, today.month, today.day + days))));
      }
      final trip = (await db.planningDao.watchGoals(ws).first)[1];
      await db.into(db.goalContributions).insert(GoalContributionsCompanion.insert(goalId: trip.id, amount: 50000, date: now));
      await start(_open);

      final w = last()['widgets'] as Map;
      final tomorrow = DateTime(today.year, today.month, today.day + 1).millisecondsSinceEpoch;
      expect((w['safe']['from'], w['safe']['until']), (today.millisecondsSinceEpoch, tomorrow));
      final daily = 3000000 ~/ daysBetween(today, period.end);
      expect(w['safe']['big'], contains(formatMoney(daily, 'EGP')));
      expect(w['safe']['bar'], 3);
      expect([for (final r in w['bills']['rows'] as List) r[0]], ['Bill 0', 'Bill 1', 'Bill 2', 'Bill 3']);
      expect(w['bills']['until'], DateTime(today.year, today.month, today.day + 33).millisecondsSinceEpoch);
      // No rate for the dollar, so it is named instead of counted.
      expect(w['balance']['big'], contains('−EGP 1,000'));
      expect(w['balance']['note'], contains('USD'));
      expect(w['balance']['until'], period.end.millisecondsSinceEpoch);
      expect(w['accounts']['rows'], hasLength(5));
      expect((w['accounts']['rows'] as List).first[3], '💵');
      expect((w['goal']['title'], w['goal']['bar']), ('Trip', 25));
    });

    test('without a budget the dial is about the income, as on Home', () async {
      final ws = await db.ws(), cash = await db.cash(ws), today = dayOf(DateTime.now());
      for (final (type, amount) in [(TxType.income, 100000), (TxType.expense, 25000)]) {
        await LedgerRepository(db).saveTxn(
            workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: cash, date: today, title: 'x', rates: egp);
      }
      await start(_open);
      final safe = (last()['widgets'] as Map)['safe'] as Map;
      expect((safe['title'], safe['bar']), ('Left from your income', 25));
      expect(safe['big'], contains('EGP 750'));
    });

    test('are worked out without the app, and stay hidden behind a PIN', () async {
      expect(jsonDecode((await glanceNow(db))!), contains('widgets'));
      await AuthService().setPin('1234');
      expect(jsonDecode((await glanceNow(db))!), isNot(contains('widgets')));
      await db.settingsDao.put('widgetAmounts', 'true');
      expect(jsonDecode((await glanceNow(db))!), contains('widgets'));
    });

    testWidgets('a tap on a hidden one offers to show the amounts', (tester) async {
      messenger.setMockMethodCallHandler(const MethodChannel('mint/capture'), (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('mint/capture'), null));
      messenger.setMockMethodCallHandler(
          const MethodChannel('mint/glance'), (c) async => c.method == 'takeTab' ? 'Amounts' : fake(c));
      await tester.pumpWidget(ProviderScope(overrides: [
        dbProvider.overrideWithValue(db),
        lockProvider.overrideWith(() => _FakeLock(const AppLock(LockStatus.unlocked, hasPin: true))),
        reminderProvider.overrideWithValue(_FakeReminders()),
      ], child: const MintApp()));
      for (var i = 0; i < 20 && find.text('Show').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(AppSettings((await tester.runAsync(db.settingsDao.readSettings))!).widgetAmounts, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    test('a PIN keeps amounts off the phone until the user allows them', () async {
      final (_, lock) = await start(_open);
      expect(last()['widgets'], isNotNull);

      // At once: long before the delay that groups other changes.
      lock.change(_pin);
      await pumpEventQueue();
      expect(last().containsKey('widgets'), isFalse);
      expect(pushed.last, isNot(contains('EGP')));

      await db.settingsDao.put('widgetAmounts', 'true');
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(last()['widgets'], isNotNull);
      await db.settingsDao.put('widgetAmounts', 'false');
      await pumpEventQueue();
      expect(last().containsKey('widgets'), isFalse);
    });

    test('a new PIN withdraws an old permission to show amounts', () async {
      await db.settingsDao.put('widgetAmounts', 'true');
      final (_, lock) = await start(_open);
      lock.change(_pin);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(last().containsKey('widgets'), isFalse);
      expect(AppSettings(await db.settingsDao.readSettings()).widgetAmounts, isFalse);
    });

    test('an unreadable PIN counts as a PIN', () async {
      await start(const AppLock(LockStatus.storageError));
      expect(last().containsKey('widgets'), isFalse);
    });

    test('a passed budget alerts once', () async {
      final ws = await db.ws(), cash = await db.cash(ws);
      final service = _FakeReminders();
      await db.settingsDao.put('budgetAlerts', 'true');
      await db.planningDao.setBudget(ws, null, 10000, 80);
      await start(_open, service: service);
      Future<void> spend(int amount) async {
        await LedgerRepository(db).saveTxn(
            workspaceId: ws, type: TxType.expense, amount: amount, currency: 'EGP', account: cash, date: DateTime.now(),
            title: 'x', rates: egp);
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      }

      await spend(5000);
      expect(service.shown, isEmpty);
      await spend(3500);
      await spend(100);
      expect(service.shown, [Alert.budget]);
      await spend(5000);
      expect(service.shown, [Alert.budget, Alert.budget]);
    });
  });

  group('notifications', () {
    Upcoming bill(UpcomingKind kind, DateTime date) => Upcoming(kind, 1, 'Gym', date, 100, 'EGP');

    test('come at the chosen time, the chosen days before and on the day', () {
      final now = DateTime(2026, 3, 10, 12);
      final notes = scheduledNotes((
        items: [bill(UpcomingKind.recurring, DateTime(2026, 3, 10)), bill(UpcomingKind.recurring, DateTime(2026, 3, 15))],
        minutes: 20 * 60 + 30, daysBefore: 3, weeklyDay: null, //
      ), now);
      expect([for (final n in notes) (n.at, n.body)], [
        (DateTime(2026, 3, 10, 20, 30), 'Due today'),
        (DateTime(2026, 3, 12, 20, 30), 'Due in 3 days'),
        (DateTime(2026, 3, 15, 20, 30), 'Due today'),
      ]);
      // Never an amount.
      expect(notes.any((n) => '${n.title}${n.body}'.contains('EGP')), isFalse);
    });

    test('a warranty warns two weeks before, and "only on the day" does not repeat', () {
      final notes = scheduledNotes((
        items: [bill(UpcomingKind.warranty, DateTime(2026, 3, 30))], minutes: 540, daysBefore: 0, weeklyDay: null, //
      ), DateTime(2026, 3, 10));
      expect([for (final n in notes) n.at.day], [16, 30]);
    });

    test('the weekly note falls on its day', () {
      for (final hour in [8, 10]) {
        final notes = scheduledNotes(
            (items: [], minutes: 540, daysBefore: 1, weeklyDay: DateTime.friday), DateTime(2026, 3, 13, hour)); // A Friday.
        expect(notes.first.at, DateTime(2026, 3, hour == 8 ? 13 : 20, 9));
        expect(notes.every((n) => n.at.weekday == DateTime.friday), isTrue);
        expect(notes.length, inInclusiveRange(4, 5));
      }
    });

    test('money running out and a nearly full card', () {
      final period = Period.containing(DateTime(2026, 3, 10), 1);
      Account card(int limit) => Account(excluded: false, isDefault: false, 
          id: 1, workspaceId: 1, name: 'Visa', type: AccountType.card, currency: 'EGP', openingBalance: 0, creditLimit: limit,
          cardDigits: '', archived: false);
      List<Alert> due(int balance, List<int> line, {Set<String> sent = const {}, bool on = true}) => [
            for (final a in dueAlerts(
              settings: AppSettings({'runOutAlerts': '$on', 'cardAlerts': '$on'}),
              period: period, budgets: const [], accounts: [card(1000)], balances: {1: balance}, sent: sent, //
              line: [for (final v in line) (DateTime(2026, 3, 10), v)],
            ))
              a.alert,
          ];
      expect(due(-899, [5, 0]), isEmpty);
      expect(due(-900, [5, -1]), [Alert.runOut, Alert.card]);
      expect(due(-900, [5, -1], on: false), isEmpty);
      // Already below zero is not news.
      expect(due(0, [-5, -9]), isEmpty);
      expect(due(-900, [5, -1], sent: {'card:1:2026-3-1', 'runOut::2026-3-1'}), isEmpty);
      expect(due(-900, [5, -1], sent: {'card:1:2026-2-1'}), [Alert.runOut, Alert.card]);
    });
  });

  group('encrypted backups', () {
    Matcher refuses(String text) => throwsA(isA<RuleException>().having((e) => e.message, 'message', contains(text)));

    test('round trip, with a new salt and nonce each time', () async {
      final a = await Sealed.seal('{"قهوة": 1}', 'correct horse'), b = await Sealed.seal('{"قهوة": 1}', 'correct horse');
      expect(Sealed.isSealed(a), isTrue);
      expect(a.split('\n').first, startsWith('MINT-SEALED 1 600000 '));
      expect(a.split('\n').first, isNot(b.split('\n').first));
      expect(await Sealed.parse(a).open('correct horse'), '{"قهوة": 1}');
      // As another program may save it.
      expect(await Sealed.parse(a.replaceAll('\n', '\r\n')).open('correct horse'), '{"قهوة": 1}');
      await expectLater(Sealed.parse(a).open('wrong horse'), refuses('Wrong passphrase or damaged file'));
      await expectLater(Sealed.parse(a).open(''), refuses('Wrong passphrase'));
    });

    test('a plain backup is not taken for an encrypted one, and an old app would refuse the new file', () async {
      final backup = BackupService(db);
      expect(Sealed.isSealed(await backup.exportJson()), isFalse);
      final sealed = await Sealed.seal('{}', 'correct horse');
      expect(() => backup.readBackup(sealed), refuses('not a Mint backup'));
    });

    test('a changed header is refused before the phone does any work', () async {
      final good = await Sealed.seal('{}', 'correct horse');
      final [head, data, ...] = good.split('\n');
      final p = head.split(' ');
      calls.clear();
      for (final bad in [
        '${p[0]} 1 1000 ${p[3]} ${p[4]}\n$data', // A weak key.
        '${p[0]} 1 999999999 ${p[3]} ${p[4]}\n$data', // Hours of work.
        '${p[0]} 1 600000 AAAA ${p[4]}\n$data',
        '${p[0]} 1 600000 ${p[3]} AAAA\n$data',
        '${p[0]} 1 600000 ${p[3]}\n$data',
        '${p[0]} x 600000 ${p[3]} ${p[4]}\n$data',
        '$head\nnot base64!',
        head,
      ]) {
        expect(() => Sealed.parse(bad), refuses('Wrong passphrase or damaged file'), reason: bad);
      }
      expect(() => Sealed.parse('${p[0]} 2 something else\n$data'), refuses('newer version'));
      expect(calls, isEmpty);
    });
  });

  group('automatic backup', () {
    final now = DateTime(2026, 3, 10, 12, 5);
    AutoBackup auto() => AutoBackup(db.settingsDao, BackupService(db));
    Future<AppSettings> settings() async => AppSettings(await db.settingsDao.readSettings());
    Iterable<MethodCall> writes() => calls.where((c) => c.method == 'writeBackup');

    test('is due after a week, or when the clock was wrong', () {
      bool due(String? at, {bool on = true}) =>
          AutoBackup.isDue(AppSettings({'autoBackup': '$on', 'autoBackupAt': ?at}), now);
      expect(due(null), isTrue);
      expect(due(null, on: false), isFalse);
      expect(due('2026-03-04T10:00:00'), isFalse);
      expect(due('2026-03-03T23:00:00'), isTrue);
      expect(due('2027-01-01T00:00:00'), isTrue);
    });

    test('writes a file that restores, and counts as a backup', () async {
      await db.settingsDao.put('autoBackup', 'true');
      await auto().run(now);
      final a = writes().single.arguments as Map;
      expect((a['name'], a['keep']), ('mint-auto-2026-03-10-12-05.json', 4));
      expect(() => BackupService(db).readBackup(utf8.decode(written)), returnsNormally);
      final s = await settings();
      expect((s.lastBackupAt, s.autoBackupAt, s.autoBackupError), (now, now, null));
      await auto().run(now.add(const Duration(days: 1)));
      expect(writes(), hasLength(1));
    });

    test('many backups in one day do not push out older days', () async {
      await db.settingsDao.put('autoBackup', 'true');
      final keeps = <Object?>[];
      for (final at in [1, 8, 15, 15, 15, 15, 22, 29]) {
        await db.settingsDao.put('autoBackupAt', '');
        await auto().run(DateTime(2026, 3, at));
        keeps.add((writes().last.arguments as Map)['keep']);
      }
      // The third backup of the 15th leaves the 1st and the 8th, and room for one older file.
      expect(keeps, [4, 4, 4, 5, 6, 7, 7, 7]);
    });

    test('a passphrase is used, stays out of the database, and its loss never means a plain file', () async {
      await db.settingsDao.put('autoBackup', 'true');
      await auto().setPassphrase('correct horse');
      await auto().run(now);
      final a = writes().single.arguments as Map;
      final text = utf8.decode(written);
      expect(a['name'], endsWith('.mint'));
      expect(await Sealed.parse(text).open('correct horse'), contains('"app":"mint"'));
      expect(await BackupService(db).exportJson(), isNot(contains('correct horse')));

      FlutterSecureStorage.setMockInitialValues({});
      await auto().run(now.add(const Duration(days: 8)));
      expect(writes(), hasLength(1));
      expect((await settings()).autoBackupError, contains('passphrase'));
    });

    test('a failure is kept for Home, tried again the next day, and cleared by a success', () async {
      final tomorrow = now.add(const Duration(days: 1)), after = now.add(const Duration(days: 2));
      await db.settingsDao.put('autoBackup', 'true');
      onWrite = () => throw PlatformException(code: 'failed');
      await auto().run(now);
      var s = await settings();
      expect((s.autoBackupError, s.lastBackupAt, AutoBackup.isDue(s, now), AutoBackup.isDue(s, tomorrow)),
          ('Could not write to the folder.', null, false, true));
      await auto().run(now);
      expect(writes(), hasLength(1));
      folder = null;
      await auto().run(tomorrow);
      expect((await settings()).autoBackupError, 'Choose the folder again.');
      folder = 'Backups';
      onWrite = null;
      await auto().run(after);
      s = await settings();
      expect((s.autoBackupError, s.autoBackupAt, s.autoBackupTriedAt), (null, after, null));
    });

    test('a crash during a backup does not come back at every start, and is shown', () async {
      await db.settingsDao.put('autoBackup', 'true');
      late AppSettings during;
      folder = null;
      messenger.setMockMethodCallHandler(const MethodChannel('mint/glance'), (c) async {
        during = await settings();
        return fake(c);
      });
      await auto().run(now);
      expect((during.autoBackupTriedAt, AutoBackup.isDue(during, now)), (now, false));

      // What a crash leaves behind.
      await db.settingsDao.put('autoBackupError', '');
      calls.clear();
      await auto().run(now);
      expect(calls, isEmpty);
      expect((await settings()).autoBackupError, 'Could not write to the folder.');
    });
  });

  group('screens', () {
    Future<void> open(WidgetTester tester, Widget home, {Map<String, String> settings = const {}, bool arabic = false}) async {
      tester.view
        ..physicalSize = const Size(360, 640)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      useArabic = arabic;
      await tester.runAsync(() async {
        for (final e in settings.entries) {
          await db.settingsDao.put(e.key, e.value);
        }
      });
      await tester.pumpWidget(ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(db),
            lockProvider.overrideWith(() => _FakeLock(_open)),
            reminderProvider.overrideWithValue(_FakeReminders()),
          ],
          child: MaterialApp(
              theme: mintTheme(Brightness.light),
              builder: (_, child) =>
                  Directionality(textDirection: arabic ? TextDirection.rtl : TextDirection.ltr, child: child!),
              home: home)));
      await tester.pumpAndSettle();
    }

    for (final arabic in [false, true]) {
      testWidgets('alerts page (${arabic ? 'Arabic' : 'English'})', (tester) async {
        await open(tester, const AlertsScreen(), arabic: arabic, settings: {'reminders': 'true', 'weeklyDay': '6'});
        await tester.tap(find.byType(Switch).first);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Mint checks these when you open it.'.tr()), 200,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Automatic payments'.tr()));
        await tester.pumpAndSettle();
        final s = await tester.runAsync(() async => AppSettings(await db.settingsDao.readSettings()));
        expect((s!.reminders, s.postedAlerts, s.weeklyDay), (false, true, 6));
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('automatic backup page (${arabic ? 'Arabic' : 'English'})', (tester) async {
        await open(tester, const AutoBackupScreen(),
            arabic: arabic, settings: {'autoBackup': 'true', 'autoBackupSealed': 'true', 'autoBackupError': 'Choose the folder again.'});
        expect(find.text('Backups'), findsOneWidget);
        expect(find.text('Choose the folder again.'.tr()), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a passphrase is asked for twice and has a minimum length', (tester) async {
      ({String? passphrase})? kind;
      await open(
          tester,
          Builder(
              builder: (context) => Scaffold(
                  body: TextButton(onPressed: () async => kind = await askBackupKind(context), child: const Text('go')))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('With a passphrase'));
      await tester.pumpAndSettle();
      Future<void> enter(String a, String b) async {
        await tester.enterText(find.byType(TextField).first, a);
        await tester.enterText(find.byType(TextField).last, b);
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
      }

      await enter('short', 'short');
      expect(find.text('Use at least 8 characters.'), findsOneWidget);
      await enter('long enough', 'long enouhg');
      expect(find.text('The two passphrases do not match.'), findsOneWidget);
      await enter('long enough', 'long enough');
      expect(kind?.passphrase, 'long enough');
    });

    testWidgets('a wrong passphrase stays in the sheet, the right one closes only the sheet', (tester) async {
      final sealed = (await tester.runAsync(() => Sealed.seal('{"x":1}', 'correct horse')))!;
      String? opened;
      await open(
          tester,
          Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => showSheet<void>(context, UnsealSheet(Sealed.parse(sealed), (t) => opened = t)),
                      child: const Text('go')))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      Future<void> tapOpen() async {
        await tester.tap(find.text('Open'));
        // Real files need real time.
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byType(TextField), 'wrong horse');
      await tapOpen();
      expect(find.text('Wrong passphrase or damaged file'), findsOneWidget);
      expect(opened, isNull);
      await tester.enterText(find.byType(TextField), 'correct horse');
      await tapOpen();
      expect(opened, '{"x":1}');
      expect(find.text('go'), findsOneWidget);
      expect(find.byType(UnsealSheet), findsNothing);
    });
  });

  test('every new text has Arabic', () {
    final literal = RegExp(r"'((?:[^'\\]|\\.)*)'\s*\.tr\(");
    for (final f in [
      'lib/screens/alerts_screen.dart', 'lib/screens/backup_screens.dart', 'lib/services/reminder_service.dart', //
      'lib/providers/glance_provider.dart', 'lib/services/backup/sealed.dart', 'lib/screens/settings_screen.dart',
    ]) {
      for (final m in literal.allMatches(File(f).readAsStringSync())) {
        final text = m[1]!.replaceAll(r"\'", "'");
        // The last line of a text split over two.
        expect(ar.keys.any((k) => k == text || k.endsWith(text)), isTrue, reason: '$f: $text');
      }
    }
  });

  test('Arabic keeps every placeholder', () {
    final names = RegExp(r'\{\w+\}');
    Set<String> of(String s) => {for (final m in names.allMatches(s)) m[0]!};
    for (final e in arGlance.entries) {
      for (final form in e.value.split('|')) {
        expect(of(e.key).difference({'{n}'}), of(form).difference({'{n}'}), reason: e.key);
      }
      expect(e.value.split('|').length, anyOf(1, 4), reason: e.key);
    }
  });
}

bool _same(List<int> a, List<int> b) {
  for (var i = 0; i < b.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
