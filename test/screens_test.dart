import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/screens/asset_sheets.dart';
import 'package:mint/screens/home_shell.dart';
import 'package:mint/screens/lock_screen.dart';
import 'package:mint/screens/settings_screen.dart';
import 'package:mint/screens/subscription_sheet.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

/// Opens every screen with real data. A layout overflow or build error fails
/// the test. Set MINT_SHOTS to a folder to save screenshots.
final _shots = Platform.environment['MINT_SHOTS'];

class _FakeLock extends LockNotifier {
  _FakeLock(this._initial);
  final AppLock _initial;
  @override
  AppLock build() => _initial;
}

// The default test font is far wider than the app's own and reports false overflows.
Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String f) async => ByteData.sublistView(await File('$dir/$f').readAsBytes());
  final font = FontLoader('Readex Pro');
  for (final w in ['400Regular', '600SemiBold', '700Bold']) {
    font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
  }
  await font.load();
  final emoji = File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf');
  if (_shots != null && emoji.existsSync()) {
    await (FontLoader('Noto Color Emoji')..addFont(emoji.readAsBytes().then(ByteData.sublistView))).load();
  }
  await (FontLoader('MaterialIcons')..addFont(read('MaterialIcons-Regular.otf'))).load();
}

Future<void> seedSample(MintDatabase db) async {
  final ledger = LedgerRepository(db);
  final planning = PlanningRepository(db, ledger);
  final now = DateTime.now(), ws = await db.ws();
  final cash = await db.cash(ws);
  await db.settingsDao.setRate('USD', 50);
  // One account is far larger than the rest, to test long amounts.
  Future<Account> account(String name, AccountType type, {String currency = 'EGP', int opening = 0, int? limit}) async {
    final id = await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: name, type: type, currency: currency, openingBalance: Value(opening),
        creditLimit: Value(limit), dueDay: Value(limit == null ? null : 5), cardDigits: const Value('1234')));
    return db.ledgerDao.account(id);
  }

  final bank = await account('CIB', AccountType.bank, opening: 8000000);
  await account('Vodafone Cash', AccountType.wallet, opening: 125050);
  await account('A very long account name for land', AccountType.bank, opening: 98765432109);
  final visa = await account('Visa Platinum', AccountType.card, limit: 5000000);
  await account('Dollar savings', AccountType.bank, currency: 'USD', opening: 120000);
  final cats = {for (final c in await db.ledgerDao.watchCategories(ws).first) (c.icon, c.isIncome): c.id};
  for (var m = 0; m < 6; m++) {
    final month = addMonths(DateTime(now.year, now.month), -m);
    Future<void> add(TxType type, int amount, String title, String icon, Account a, [int day = 1]) => ledger.saveTxn(
        workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: a, title: title,
        categoryId: cats[(icon, type.isIncome)], date: DateTime(month.year, month.month, day, 12), rates: egp);
    await add(TxType.income, 3500000, 'Salary', 'salary', bank);
    await add(TxType.expense, 900000, 'Rent', 'home', bank);
    await add(TxType.expense, 420000 + m * 35000, 'Carrefour', 'groceries', visa);
    await add(TxType.expense, 260000 - m * 20000, 'Talabat', 'food', visa);
    await add(TxType.expense, 19999, 'Netflix', 'subscription', visa);
    await add(TxType.expense, 95000, 'Uber', 'transport', cash);
    await add(TxType.expense, 8500, 'قهوة مع أحمد', 'coffee', cash);
  }
  await db.planningDao.setBudget(ws, null, 2000000, 80);
  await db.planningDao.setBudget(ws, cats[('groceries', false)], 400000, 80);
  await db.planningDao.setBudget(ws, cats[('food', false)], 300000, 80);
  await planning.saveRule(RecurringRulesCompanion.insert(
      workspaceId: ws, title: 'Gym', type: TxType.expense, amount: 65000, currency: 'EGP', accountId: cash.id,
      frequency: Frequency.monthly, startDate: DateTime(now.year, now.month, now.day + 1),
      isSubscription: const Value(true)));
  await planning.addDebt(
      DebtsCompanion.insert(
          workspaceId: ws, title: 'Laptop, B.TECH', direction: DebtDirection.owedByMe, principal: 3600000,
          currency: 'EGP', isInstallment: const Value(true), installments: const Value(12),
          firstDue: Value(DateTime(now.year, now.month, now.day - 2))),
      date: now, rates: egp);
  await planning.addDebt(
      DebtsCompanion.insert(
          workspaceId: ws, title: 'Ahmed', direction: DebtDirection.owedToMe, principal: 500000, currency: 'EGP'),
      account: cash, date: now, rates: egp);
  final gold = await db.into(db.assets).insert(AssetsCompanion.insert(
      workspaceId: ws, name: '21k bracelet', kind: AssetKind.gold, quantity: 12.5, unitPrice: 520000,
      cost: const Value(4500000), currency: 'EGP'));
  await db.into(db.goals).insert(GoalsCompanion.insert(
      workspaceId: ws, name: 'New car', target: 40000000, currency: 'EGP', assetId: Value(gold),
      deadline: Value(DateTime(now.year + 2))));
  await db.into(db.goals).insert(GoalsCompanion.insert(
      workspaceId: ws, name: 'Ramadan', target: 1500000, currency: 'EGP', season: const Value(Season.ramadan),
      deadline: Value(nextSeason(Season.ramadan, now))));
  await planning.addCircle(
      CirclesCompanion.insert(
          workspaceId: ws, name: "Work gam'eya", share: 200000, currency: 'EGP', members: 10, myTurn: 6,
          startDate: DateTime(now.year, now.month - 3, 5)),
      sharesPaid: 3, rates: egp);
  await db.settingsDao.put('goldPrice', '620000');
  await db.settingsDao.put('zakatDue', DateTime(now.year, now.month, now.day + 20).toIso8601String());
  await db.planningDao.saveWarranty(
      WarrantiesCompanion.insert(
          workspaceId: ws, name: 'Washing machine', store: const Value('B.TECH'),
          bought: DateTime(now.year - 1, now.month, now.day), expires: DateTime(now.year, now.month, now.day + 12)),
      // One pixel.
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
}

void main() {
  late MintDatabase db;
  setUpAll(_loadFonts);
  setUp(() async {
    db = await openTestDb();
  });
  tearDown(() => db.close());

  // Phones fall back to their own emoji font. Tests have to name one.
  ThemeData themeOf(Brightness b) {
    final t = mintTheme(b);
    return _shots == null ? t : t.copyWith(textTheme: t.textTheme.apply(fontFamilyFallback: ['Noto Color Emoji']));
  }

  final boundary = GlobalKey();
  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    if (_shots == null) return;
    // Shadows are drawn as outlines in tests unless asked for.
    debugDisableShadows = false;
    void repaint(RenderObject o) => o
      ..markNeedsPaint()
      ..visitChildren(repaint);
    repaint(boundary.currentContext!.findRenderObject()!);
    await tester.pump();
    debugDisableShadows = true;
    await tester.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  Future<void> start(WidgetTester tester, {Brightness brightness = Brightness.light, double scale = 1, Size size = const Size(400, 860), Widget home = const HomeShell(), AppLock lock = const AppLock(LockStatus.unlocked)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(() => _FakeLock(lock))],
      child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: themeOf(brightness),
              locale: Locale(useArabic ? 'ar' : 'en'),
              supportedLocales: const [Locale('en'), Locale('ar')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: home)),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, String name) async {
    await tester.tap(find.descendant(of: find.byType(MintNavBar), matching: find.text(name)));
    await tester.pumpAndSettle();
  }

  Future<void> scrollDown(WidgetTester tester) async {
    await tester.dragFrom(tester.getCenter(find.byType(MaterialApp)), const Offset(0, -250));
    await tester.pumpAndSettle();
  }

  // Large text on a small phone finds overflow; the other two are for looking at.
  for (final (label, brightness, scale, size) in [
    ('arabic', Brightness.light, 1.0, const Size(400, 860)),
    ('light', Brightness.light, 1.0, const Size(400, 860)),
    ('dark', Brightness.dark, 1.0, const Size(400, 860)),
    ('small', Brightness.light, 1.5, const Size(340, 600)),
  ]) {
    testWidgets('every screen renders ($label)', (tester) async {
      final arabic = label == 'arabic';
      useArabic = arabic;
      addTearDown(() => useArabic = false);
      await tester.runAsync(() => seedSample(db));
      if (arabic) await tester.runAsync(() => db.settingsDao.put('language', 'ar'));
      await start(tester, brightness: brightness, scale: scale, size: size);
      await shot(tester, '$label-01-home');
      await scrollDown(tester);
      await shot(tester, '$label-02-home2');
      for (final (i, t) in ['Wealth', 'Plan', 'Insights'].indexed) {
        await tab(tester, t.tr());
        await shot(tester, '$label-1$i-$t');
        await scrollDown(tester);
        await shot(tester, '$label-1$i-${t}2');
        Future<void> view(String name) async {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
          await tester.pumpAndSettle();
          await tester.tap(find.descendant(of: find.byType(PillTabs<int>).first, matching: find.text(name.tr())));
          await tester.pumpAndSettle();
          await shot(tester, '$label-4$i-$name');
        }

        // The rest of the page, sheets included.
        Future<void> open(String english, String name, {bool page = false}) async {
          // The other names are the user's own.
          final text = english == 'Zakat so far' ? english.tr() : english;
          for (var i = 0; i < 40 && find.text(text).evaluate().isEmpty; i++) {
            await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
            await tester.pumpAndSettle();
          }
          // Clear of the bar at the bottom.
          await Scrollable.ensureVisible(tester.element(find.text(text).last), alignment: 0.4);
          await tester.pumpAndSettle();
          await shot(tester, '$label-3$i-$name-row');
          await tester.tap(find.text(text).last);
          // Reads the receipt photo outside the fake clock.
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await shot(tester, '$label-3$i-$name');
          page ? await tester.tap(find.byType(BackButton)) : await tester.tap(find.byTooltip('Close'.tr()));
          await tester.pumpAndSettle();
        }

        switch (t) {
          case 'Wealth':
            await view('Accounts');
            await view('What you own');
            await open('Washing machine', 'warranty');
            await open('Zakat so far', 'zakat', page: true);
          case 'Plan':
            await tester.tap(find.text('Calendar'.tr()));
            await shot(tester, '$label-25-calendar');
            await tester.tap(find.textContaining('How it adds up'.tr()));
            await shot(tester, '$label-25-calendar-sum');
            await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -700));
            await shot(tester, '$label-25-calendar-list');
            await tester.tap(find.byType(BackButton));
            await tester.pumpAndSettle();
            await view('Repeats');
            await view('Debts');
            await open("Work gam'eya", 'circle');
            await view('Goals');
            await open('Ramadan', 'season');
          case 'Insights':
            await view('Budgets');
            await view('Reports');
        }
      }
      await tester.tap(find.byTooltip('Add transaction'.tr()));
      await shot(tester, '$label-20-add');
      await tester.ensureVisible(find.text('More'.tr()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'.tr()));
      await shot(tester, '$label-21-menu');
      await tester.tap(find.text('What you own'.tr()).last);
      await shot(tester, '$label-21-own');
      await tester.tap(find.text('Plan'.tr()).last);
      await shot(tester, '$label-21-plan');
      await tester.tap(find.text('Accounts'.tr()).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Credit card'.tr()).last);
      await shot(tester, '$label-22-bank');
      await tester.ensureVisible(find.text('CIB').last);
      await tester.tap(find.text('CIB').last);
      await shot(tester, '$label-22-card');
      Future<void> fill(String field, String text) async {
        final f = find.widgetWithText(TextField, field.tr());
        await tester.ensureVisible(f);
        await tester.enterText(f, text);
        await tester.pumpAndSettle();
      }

      await fill('Credit limit', '8000');
      await fill('What you owe now', '2400');
      await shot(tester, '$label-22-card-filled');
      await tester.tap(find.text('Save'.tr()).last);
      await shot(tester, '$label-22-next');
      expect(find.text('Installments on this card'.tr()), findsOneWidget);
      Future<void> plan(String item) async {
        await tester.tap(find.byTooltip('Close'.tr()).last);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add transaction'.tr()));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('More'.tr()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('More'.tr()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Plan'.tr()).last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(item.tr()).last);
        await tester.tap(find.text(item.tr()).last);
        await tester.pumpAndSettle();
      }

      await plan("Gam'eya");
      await fill('Monthly share', '5000');
      await tester.ensureVisible(find.byKey(const ValueKey('turn 6')));
      await tester.tap(find.byKey(const ValueKey('turn 6')));
      await shot(tester, '$label-24-gameya');
      await plan('Installments or loan');
      await fill('Total amount', '24000');
      await tester.ensureVisible(find.text('Phone'.tr()));
      await tester.tap(find.text('Phone'.tr()));
      await tester.tap(find.text('valU'));
      await shot(tester, '$label-24-installments');
      await plan('Debt');
      await tester.ensureVisible(find.text('Do not change any balance'.tr()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Do not change any balance'.tr()));
      await shot(tester, '$label-24-accounts');
      await tester.ensureVisible(find.textContaining('CIB').last);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('CIB').last);
      await shot(tester, '$label-24-debt');
      await plan('Bill that repeats');
      await fill('Amount', '650');
      await shot(tester, '$label-24-bill');
      await tester.tap(find.byTooltip('Close'.tr()).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add transaction'.tr()));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Category'.tr()));
      await tester.tap(find.text('Category'.tr()));
      await shot(tester, '$label-20-category');
      await tester.tap(find.byTooltip('Close'.tr()).last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('More options'.tr()));
      await tester.tap(find.text('More options'.tr()));
      await shot(tester, '$label-20-more');
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tab(tester, 'Home'.tr());
      await tester.tap(find.byTooltip('Search transactions'.tr()));
      await shot(tester, '$label-23-activity');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      unawaited(showSheet<void>(tester.element(find.byType(Scaffold).first), const SubscriptionSheet()));
      await shot(tester, '$label-27-subscriptions');
      final sheet = find.byType(SubscriptionSheet);
      for (final (i, group) in ['Phone & internet', 'Work & storage', 'Health & fitness'].indexed) {
        // Built only as they come near.
        await tester.dragUntilVisible(find.descendant(of: sheet, matching: find.text(group.tr())),
            find.descendant(of: sheet, matching: find.byType(ListView)), const Offset(0, -300));
        await shot(tester, '$label-27-subscriptions-${i + 1}');
      }
      await tester.tap(find.byTooltip('Close'.tr()).last);
      await tester.pumpAndSettle();
      unawaited(showSheet<void>(tester.element(find.byType(Scaffold).first), const AssetSheet(kind: AssetKind.certificate)));
      await shot(tester, '$label-24-certificate');
      await tester.tap(find.text('Choose the bank'.tr()));
      await shot(tester, '$label-25-certificate-bank');
      await tester.tap(find.text('CIB').last);
      await shot(tester, '$label-26-certificate-chosen');
      await tester.tap(find.byTooltip('Close'.tr()).last);
      await tester.pumpAndSettle();
      final noBackup = find.text('You have no backup. If you lose this phone, your data is gone.'.tr());
      expect(noBackup, findsNothing, reason: 'Home only has a dot');
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await shot(tester, '$label-21-settings');
      expect(noBackup, findsOneWidget);
      expect(find.byIcon(Icons.sms_outlined), findsOneWidget);
      for (final p in SettingsPart.values) {
        await tester.tap(find.text(p.label));
        await shot(tester, '$label-22-settings-${p.name}');
        if (p == SettingsPart.backup) {
          await tester.ensureVisible(find.text('Delete everything and start again'.tr()));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete everything and start again'.tr()));
          await shot(tester, '$label-21-start-over');
          await tester.tap(find.byTooltip('Close'.tr()).last);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('empty app renders and a typed note becomes a transaction', (tester) async {
    await start(tester);
    await shot(tester, 'empty-home');
    await tester.tap(find.byTooltip('Add transaction'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More options'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextField, 'Type it: coffee 85'));
    await tester.enterText(find.widgetWithText(TextField, 'Type it: coffee 85'), 'coffee 85');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    // Database futures never complete in the test's fake clock.
    await tester.runAsync(() async {
      final ws = await db.ws();
      final t = (await db.ledgerDao.watchTransactions(ws).first).single;
      final coffee = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.icon == 'coffee');
      expect((t.title, t.amount, t.categoryId), ('coffee', 8500, coffee.id));
    });
    expect(find.text('−EGP 85'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('form errors stay in the sheet', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('Add transaction'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid amount.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving the app locks it, except while our own picker is open', (tester) async {
    final container = ProviderContainer(overrides: [
      lockProvider.overrideWith(() => _FakeLock(const AppLock(LockStatus.unlocked, hasPin: true))),
    ]);
    addTearDown(container.dispose);
    final lock = container.read(lockProvider.notifier);
    await lock.whileAway(() async => lock.onBackground());
    expect(container.read(lockProvider).status, LockStatus.unlocked);
    lock.onBackground();
    expect(container.read(lockProvider).status, LockStatus.locked);
  });

  testWidgets('lock screen renders', (tester) async {
    await start(tester, home: const LockScreen(), lock: const AppLock(LockStatus.locked, hasPin: true));
    await shot(tester, 'lock');
    expect(find.text('Unlock'), findsOneWidget);
  });
}
