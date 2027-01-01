import 'dart:io';

import 'package:drift/drift.dart' show TableOrViewStatements, Value;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/ar.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/main.dart';
import 'package:mint/models/money.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/screens/settings_screen.dart';
import 'package:mint/services/backup/csv_mapping.dart';
import 'package:mint/services/reminder_service.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';
import 'tr_scan.dart';

/// Files whose Arabic comes with the other translation branch. Empty this,
/// and [_pendingWords], once both are merged.
const _pendingFiles = <String>{};

/// The seeded categories and account.
const _pendingWords = <String>{};

/// Names typed by the user, and words that are the same in Arabic.
const _names = ['Vodafone Cash', 'Uber', 'Gym'];
const _words = {'Mint', 'CSV', 'Excel', 'English', 'GitHub', ...currencies};

class _FakeLock extends LockNotifier {
  @override
  AppLock build() => const AppLock(LockStatus.unlocked);
  void change(AppLock to) => state = to;
}

class _FakeReminders extends ReminderService {
  final titles = <String>[];
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> show(Alert alert, String body) async {}
  @override
  Future<void> schedule(ReminderPlan plan, DateTime now) async =>
      titles.addAll(scheduledNotes(plan, now).map((n) => n.title));
}

Future<void> _seed(MintDatabase db) async {
  final ws = await db.ws(), cash = await db.cash(ws);
  final ledger = LedgerRepository(db);
  final today = DateTime.now();
  await db.into(db.accounts).insert(AccountsCompanion.insert(
      workspaceId: ws, name: _names[0], type: AccountType.wallet, currency: 'USD', openingBalance: const Value(125050)));
  final categories = await db.ledgerDao.watchCategories(ws).first;
  for (final (i, icon) in ['food', 'coffee', 'home', 'bills', 'family', 'fun', 'travel'].indexed) {
    final c = categories.firstWhere((c) => c.icon == icon);
    await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 100000 + 1000 * i, currency: 'EGP', account: cash, categoryId: c.id,
        date: today, title: i == 0 ? _names[1] : '', rates: egp);
    await db.planningDao.setBudget(ws, c.id, 90000, 80);
  }
  await db.planningDao.setBudget(ws, null, 600000, 80);
  for (final (i, days) in [-3, 0, 1, 2].indexed) {
    await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
        workspaceId: ws, title: '${_names[2]} $i', type: TxType.expense, amount: 5000, currency: 'EGP', accountId: cash.id,
        autoPost: const Value(false), frequency: Frequency.yearly,
        startDate: DateTime(today.year, today.month, today.day + days)));
  }
  for (var i = 0; i < 3; i++) {
    await db.into(db.smsItems).insert(SmsItemsCompanion.insert(
        key: '$i', sender: 'CIB', body: 'x', date: today, status: SmsStatus.pending));
  }
  await db.settingsDao.put('autoBackupError', 'Choose the folder again.');
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late MintDatabase db;

  setUpAll(() async {
    // The default test font is far wider than the app's own and reports false overflows.
    final font = FontLoader('Readex Pro');
    for (final w in ['400Regular', '600SemiBold', '700Bold']) {
      font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
    }
    await font.load();
  });
  setUp(() async {
    db = await openTestDb();
    FlutterSecureStorage.setMockInitialValues({});
    for (final channel in ['mint/glance', 'mint/native']) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => null);
    }
  });
  tearDown(() async {
    useArabic = false;
    Intl.defaultLocale = null;
    await db.close();
  });

  void expectArabic(WidgetTester tester) {
    final texts = [
      for (final t in tester.widgetList<RichText>(find.byType(RichText))) t.text.toPlainText(),
      for (final t in tester.widgetList<Tooltip>(find.byType(Tooltip))) t.message ?? '',
    ];
    for (final p in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
      final text = p.text.toPlainText();
      if (!text.startsWith(RegExp('[\u2066\u2067]'))) continue;
      final lines = {for (final b in p.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: text.length))) b.top.round()};
      expect(lines, hasLength(lessThan(2)), reason: 'An amount on two lines: "$text"');
      expect(p.didExceedMaxLines, isFalse, reason: 'An amount cut off: "$text"');
    }
    for (final text in texts) {
      expect(text, isNot(contains(RegExp('[٠-٩]'))));
      final ours = _names.fold(text, (s, n) => s.replaceAll(n, ''));
      final english = [
        for (final w in RegExp('[A-Za-z]{2,}').allMatches(ours))
          if (!_words.contains(w[0]) && !_pendingWords.contains(w[0])) w[0],
      ];
      expect(english, isEmpty, reason: 'In English: "$text"');
    }
  }

  Future<void> scrollThrough(WidgetTester tester) async {
    expectArabic(tester);
    final position = tester.state<ScrollableState>(find.byType(Scrollable).hitTestable().first).position;
    while (position.pixels < position.maxScrollExtent) {
      position.jumpTo((position.pixels + 300).clamp(0, position.maxScrollExtent));
      await tester.pumpAndSettle();
      expectArabic(tester);
    }
  }

  Future<(_FakeLock, _FakeReminders)> start(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher
      ..textScaleFactorTestValue = 1.5
      ..localeTestValue = const Locale('ar', 'EG');
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final lock = _FakeLock(), reminders = _FakeReminders();
    await tester.pumpWidget(ProviderScope(overrides: [
      dbProvider.overrideWithValue(db),
      lockProvider.overrideWith(() => lock),
      reminderProvider.overrideWithValue(reminders),
    ], child: const MintApp()));
    await tester.pumpAndSettle();
    return (lock, reminders);
  }

  testWidgets('a phone in Arabic opens the app in Arabic, and every text of it is', (tester) async {
    await tester.runAsync(() => _seed(db));
    final (lock, _) = await start(tester);
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(Directionality.of(tester.element(find.text('الرئيسية'))), TextDirection.rtl);
    await scrollThrough(tester);

    Future<void> tapRow(String english) async {
      final row = find.text(english.tr());
      for (var i = 0; i < 20 && row.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -150));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(row.last);
      await tester.pumpAndSettle();
      await tester.tap(row.last);
      await tester.pumpAndSettle();
    }

    Future<void> openPage(String english, {String? sheet}) async {
      await tapRow(english);
      await scrollThrough(tester);
      if (sheet != null) {
        await tapRow(sheet);
        expectArabic(tester);
        await tester.tap(find.byTooltip('إغلاق'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byType(BackButton).hitTestable());
      await tester.pumpAndSettle();
      tester.state<ScrollableState>(find.byType(Scrollable).hitTestable().first).position.jumpTo(0);
      await tester.pumpAndSettle();
    }

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await scrollThrough(tester);
    tester.state<ScrollableState>(find.byType(Scrollable).hitTestable().first).position.jumpTo(0);
    await tester.pumpAndSettle();
    Future<void> back() async {
      await tester.tap(find.byType(BackButton).hitTestable());
      await tester.pumpAndSettle();
    }

    await openPage('Look & language');
    await openPage('Bank messages');
    await openPage('Alerts');
    await openPage('About & updates');
    await tapRow('Money & categories');
    await openPage('Exchange rates');
    await openPage('Categories & tags', sheet: 'Add');
    await back();
    await tapRow('Backup & restore');
    await scrollThrough(tester);
    await openPage('Automatic backup');
    await tapRow('Delete everything and start again');
    expectArabic(tester);
    await tester.ensureVisible(find.text('حذف كل شيء').last);
    await tester.tap(find.text('حذف كل شيء').last);
    await tester.pumpAndSettle();
    expect(find.text('شغّل "أفهم ذلك" أولًا.'), findsOneWidget);
    await tester.runAsync(() async => expect(await db.transactions.count().getSingle(), greaterThan(1)));
    await tester.tap(find.byTooltip('إغلاق'));
    await tester.pumpAndSettle();
    await back();
    await tapRow('Security');
    await tapRow('PIN lock');
    expect(find.textContaining('ستتوقف أدوات Mint المصغّرة'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('حفظ الرقم السري'), findsNothing);
    await tapRow('PIN lock');
    expectArabic(tester);
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    expect(find.text('حفظ الرقم السري'), findsOneWidget);
    expectArabic(tester);
    await tester.tap(find.text('حفظ الرقم السري'));
    await tester.pumpAndSettle();
    expect(find.text('استخدم 4 أرقام على الأقل.'), findsOneWidget);
    await tester.tap(find.byTooltip('إغلاق'));
    await tester.pumpAndSettle();

    for (final state in const [
      AppLock(LockStatus.locked, hasPin: true, biometrics: true),
      AppLock(LockStatus.storageError),
    ]) {
      lock.change(state);
      await tester.pumpAndSettle();
      expect(find.text(state.hasPin ? 'اكتب الرقم السري' : 'لا يستطيع Mint قراءة الرقم السري'), findsOneWidget);
      expectArabic(tester);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an empty app is in Arabic, and a new language reaches open pages, reminders and dates', (tester) async {
    await tester.runAsync(() => db.settingsDao.put('weeklyDay', '5'));
    final (_, reminders) = await start(tester);
    await scrollThrough(tester);
    expect(reminders.titles.toSet(), {'ملخص أسبوعك جاهز'});
    reminders.titles.clear();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('المظهر واللغة'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('اللغة'), 150, scrollable: find.byType(Scrollable).hitTestable().first);
    await tester.tap(find.text('اللغة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Look & language'), findsOneWidget);
    expect(find.textContaining(RegExp('[ء-ي]')), findsNothing);
    expect(reminders.titles.toSet(), {'Your week is ready'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('saving a category under its Arabic name keeps the stored one', (tester) async {
    final (_, _) = await start(tester);
    Navigator.push(navigatorKey.currentContext!, MaterialPageRoute<void>(builder: (_) => const CategoriesScreen()));
    await tester.pumpAndSettle();
    final row = find.text('Subscriptions'.tr());
    await tester.scrollUntilVisible(row, 150, scrollable: find.byType(Scrollable).hitTestable().first);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(find.byType(FormSheet), findsNothing);
    await tester.runAsync(() async {
      final all = await db.ledgerDao.watchCategories(await db.ws()).first;
      expect(all.where((c) => c.name == 'Subscriptions'), hasLength(1));
    });
    await tester.pumpWidget(const SizedBox());
  });

  test('dates have Arabic months and digits 0-9', () {
    useArabic = true;
    final year = DateTime.now().year;
    expect(shortDate(DateTime(year, 3, 5)), '5 مارس');
    expect(shortDate(DateTime(2019, 12, 31)), '31 ديسمبر 2019');
    expect(dateFormat('yMMMM').format(DateTime(2027, 3)), 'مارس 2027');
    expect(dateFormat('EEEE').format(DateTime(2027, 3, 5)), 'الجمعة');
    expect(relativeDay(DateTime(year, 3, 8), DateTime(year, 3, 5)), 'بعد 3 أيام');
    useArabic = false;
    expect(shortDate(DateTime(2019, 12, 31)), '31 Dec 2019');
  });

  test('every text that is looked up has Arabic with the same placeholders', () {
    Set<String> names(String s) => {for (final m in RegExp(r'\{\w+\}').allMatches(s)) m[0]!};
    final problems = <String>{};
    void check(String text, String from, {bool isCount = false}) {
      final arabic = ar[text];
      if (arabic == null) {
        if (!_pendingFiles.contains(from)) problems.add('$from: no Arabic for "$text"');
        return;
      }
      final forms = arabic.split('|');
      if (isCount && forms.length != 4) problems.add('$from: "$text" needs 4 forms');
      for (final (i, f) in forms.indexed) {
        // "يوم واحد" and "يومان" need no number.
        final all = isCount && i < 2 ? {...names(f), '{n}'} : names(f);
        if (!all.containsAll(names(text)) || !names(text).containsAll(names(f))) {
          problems.add('$from: other placeholders in the Arabic for "$text"');
        }
      }
    }

    var found = 0;
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = file.path;
      if (!path.endsWith('.dart') || path.endsWith('.g.dart') || path.startsWith('lib/l10n/')) continue;
      for (final (:text, :isCount) in translatedLiterals(file.readAsStringSync())) {
        found++;
        if (text.isNotEmpty) check(text, path, isCount: isCount);
      }
    }
    expect(found, greaterThan(400));
    // Looked up through a variable.
    for (final text in [
      'Home', 'Plan', 'Insights', 'Wealth', 'Save', 'Delete', 'Amount', 'Currency', 'Date', //
      'Enter a valid amount.', 'Enter a name.',
      'Choose the folder again.', 'Set the passphrase again.', 'Could not write to the folder.',
      ...categoryEmoji.keys, for (final a in Alert.values) a.title, for (final f in CsvField.values) f.label,
    ]) {
      check(text, 'a variable');
    }
    for (final name in ['price', 'target', 'cost', 'total', 'balance', 'credit limit']) {
      check('Enter a valid $name.', 'lib/screens/plan_sheets.dart');
    }
    check('Enter a title.', 'lib/screens/plan_sheets.dart');
    expect(problems, isEmpty);
  });

  test('the source scan finds each kind of call', () {
    final found = translatedLiterals(r'''
      // 'comment'.tr()
      a('no').tr(); 'it\'s'.tr(); 'x' 'y'.tr({'a': 'z'.tr()}); (b ? 'p' : "q").tr();
      '${c ? 'in'.tr() : 'plain'} r'; trCount(f(1), 'one', 'many {n}', {'k': 'v'});
    ''');
    expect({for (final f in found) f.text}, {"it's", 'xy', 'z', 'p', 'q', 'in', 'many {n}'});
  });
}
