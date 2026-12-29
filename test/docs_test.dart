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
import 'package:mint/screens/home_shell.dart';
import 'package:mint/screens/lock_screen.dart';
import 'package:mint/screens/refund_sheets.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/services/update_service.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

/// Draws the pictures in docs/images, with made-up data:
///   DOC_SHOTS=docs/images flutter test test/docs_test.dart
/// Without DOC_SHOTS it only checks that the documentation has all its pictures.
final _out = Platform.environment['DOC_SHOTS'];

class _FakeLock extends LockNotifier {
  _FakeLock(this._initial);
  final AppLock _initial;
  @override
  AppLock build() => _initial;
}

Future<void> _loadFonts() async {
  Future<ByteData> read(String f) async => ByteData.sublistView(await File(f).readAsBytes());
  final font = FontLoader('Readex Pro');
  for (final w in ['400Regular', '600SemiBold', '700Bold']) {
    font.addFont(read('assets/fonts/ReadexPro_$w.ttf'));
  }
  await font.load();
  await (FontLoader('Noto Color Emoji')..addFont(read('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf'))).load();
  await (FontLoader('MaterialIcons')
        ..addFont(read('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')))
      .load();
}

Future<void> _seed(MintDatabase db, bool ar) async {
  String t(String en, String arabic) => ar ? arabic : en;
  final ledger = LedgerRepository(db);
  final planning = PlanningRepository(db, ledger);
  final now = DateTime.now(), ws = await db.ws();
  final month = DateTime(now.year, now.month);
  final cash = await db.cash(ws);
  await db.settingsDao.setRate('USD', 50);
  await db.settingsDao.put('language', ar ? 'ar' : 'en');
  await db.settingsDao.put('lastBackupAt', now.toIso8601String());
  await (db.update(db.accounts)..where((a) => a.id.equals(cash.id))).write(const AccountsCompanion(openingBalance: Value(950000)));
  Future<Account> account(String name, AccountType type, {String currency = 'EGP', int opening = 0, int? limit}) async =>
      db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: name, type: type, currency: currency, openingBalance: Value(opening),
          creditLimit: Value(limit), dueDay: Value(limit == null ? null : 25))));
  final bank = await account('CIB', AccountType.bank, opening: 14200000);
  final card = await account(t('NBE card', 'بطاقة البنك الأهلي'), AccountType.card, limit: 3000000);
  await account('Telda', AccountType.wallet, opening: 185000);
  await account(t('Dollar savings', 'مدخرات دولار'), AccountType.bank, currency: 'USD', opening: 60000);
  final cats = {for (final c in await db.ledgerDao.watchCategories(ws).first) (c.icon, c.isIncome): c.id};
  for (var m = 0; m < 6; m++) {
    final start = addMonths(month, -m);
    Future<void> add(TxType type, int amount, String title, String? icon, Account a, int day, {Account? to}) async {
      final date = DateTime(start.year, start.month, day, 12);
      if (date.isAfter(now)) return;
      await ledger.saveTxn(workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: a, toAccount: to, title: title,
          categoryId: icon == null ? null : cats[(icon, type.isIncome)], date: date, rates: egp);
    }

    await add(TxType.income, 2800000, t('Salary', 'الراتب'), 'salary', bank, 1);
    await add(TxType.expense, 700000, t('Rent', 'الإيجار'), 'home', bank, 1);
    await add(TxType.expense, 185000 + m * 21000, t('Carrefour', 'كارفور'), 'groceries', card, 26);
    await add(TxType.expense, 92000 + m % 3 * 26000, t('Talabat', 'طلبات'), 'food', card, 24);
    await add(TxType.expense, 65000, t('Vodafone', 'فودافون'), 'phone', bank, 22);
    await add(TxType.expense, 38000 + m * 7000, t('Pharmacy', 'الصيدلية'), 'health', cash, 20);
    await add(TxType.expense, 54000, t('Uber', 'أوبر'), 'transport', cash, 18);
    await add(TxType.expense, 8500, t('Coffee', 'قهوة'), 'coffee', cash, 25);
    await add(TxType.expense, 120000 + m % 2 * 90000, t('Clothes', 'ملابس'), 'shopping', card, 9);
    await add(TxType.expense, 100000, 'ChatGPT', 'subscription', card, 12);
    if (m > 0) await add(TxType.transfer, 460000, t('Card payment', 'سداد البطاقة'), null, bank, 25, to: card);
  }
  await db.planningDao.setBudget(ws, null, 2000000, 90);
  await db.planningDao.setBudget(ws, cats[('groceries', false)], 400000, 90);
  await db.planningDao.setBudget(ws, cats[('food', false)], 250000, 90);
  for (final (title, amount, days, icon, sub) in [
    (t('Electricity', 'الكهرباء'), 48000, 3, 'bills', false), ('Netflix', 24000, 5, 'subscription', true),
    (t('Gym', 'الجيم'), 65000, 6, 'health', true), //
  ]) {
    await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ws, title: title, type: TxType.expense, amount: amount, currency: 'EGP', accountId: cash.id,
        categoryId: Value(cats[(icon, false)]), frequency: Frequency.monthly,
        startDate: DateTime(now.year, now.month, now.day + days), isSubscription: Value(sub)));
  }
  await planning.addDebt(
      DebtsCompanion.insert(
          workspaceId: ws, title: t('Laptop, 12 months', 'لابتوب، 12 شهرًا'), direction: DebtDirection.owedByMe, principal: 3000000,
          currency: 'EGP', isInstallment: const Value(true), installments: const Value(12),
          firstDue: Value(DateTime(now.year, now.month, now.day + 9))),
      date: now, rates: egp);
  final gold = await db.into(db.assets).insert(AssetsCompanion.insert(
      workspaceId: ws, name: t('21k gold bracelet', 'أسورة ذهب عيار 21'), kind: AssetKind.gold, quantity: 12.5, unitPrice: 520000,
      cost: const Value(5100000), currency: 'EGP'));
  await db.into(db.assets).insert(AssetsCompanion.insert(
      workspaceId: ws, name: t('Savings certificate', 'شهادة ادخار'), kind: AssetKind.certificate, quantity: 1, unitPrice: 35000000,
      cost: const Value(35000000), currency: 'EGP', rate: const Value(18), payout: const Value(Frequency.monthly),
      start: Value(DateTime(now.year, now.month - 5, 20)), payouts: const Value(5), accountId: Value(bank.id),
      maturity: Value(DateTime(now.year + 3, now.month - 5, 20))));
  for (final (name, kind, price) in [
    (t('Apartment', 'شقة'), AssetKind.property, 280000000), (t('Car', 'سيارة'), AssetKind.vehicle, 65000000), //
  ]) {
    await db.into(db.assets).insert(
        AssetsCompanion.insert(workspaceId: ws, name: name, kind: kind, quantity: 1, unitPrice: price, currency: 'EGP'));
  }
  await db.into(db.goals).insert(GoalsCompanion.insert(
      workspaceId: ws, name: t('New car', 'سيارة جديدة'), target: 15000000, currency: 'EGP', assetId: Value(gold),
      deadline: Value(DateTime(now.year + 2))));
  await planning.addCircle(
      CirclesCompanion.insert(
          workspaceId: ws, name: t("Work gam'eya", 'جمعية الشغل'), share: 100000, currency: 'EGP', members: 10, myTurn: 6,
          startDate: DateTime(now.year, now.month - 3, now.day + 2)),
      sharesPaid: 3, rates: egp);
  await db.planningDao.saveWarranty(
      WarrantiesCompanion.insert(
          workspaceId: ws, name: t('Washing machine', 'غسالة'), bought: DateTime(now.year - 1, now.month, now.day),
          expires: DateTime(now.year + 1, now.month, now.day)),
      null);
  await db.settingsDao.put('goldPrice', '600000');
  await db.settingsDao.put('zakatDue', DateTime(now.year, now.month + 4, 10).toIso8601String());
}

void main() {
  test('the documentation has its pictures and is for this version', () {
    for (final page in ['README.md', 'README.ar.md']) {
      final pictures = RegExp(r'docs/images/[\w-]+\.png').allMatches(File(page).readAsStringSync()).map((m) => m[0]!);
      expect(pictures, isNotEmpty);
      for (final p in pictures) {
        expect(File(p).existsSync(), isTrue, reason: '$page: $p');
      }
      expect(File(page).readAsStringSync(), contains('Mint ${UpdateService.version}.'),
          reason: 'Read $page against the app, then raise its version. See docs/DEVELOPING.md');
    }
  });

  group('pictures', skip: _out == null ? 'DOC_SHOTS is not set' : null, () {
    late MintDatabase db;
    setUpAll(_loadFonts);
    setUp(() async => db = await openTestDb());
    tearDown(() => db.close());

    final boundary = GlobalKey();
    for (final (lang, dark) in [('en', false), ('ar', false), ('en', true), ('ar', true)]) {
      testWidgets('$lang${dark ? ' dark' : ''}', (tester) async {
        useArabic = lang == 'ar';
        addTearDown(() => useArabic = false);
        await tester.runAsync(() => _seed(db, useArabic));
        const size = Size(400, 860);
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        Future<void> start(Widget home, AppLock lock) async {
          final theme = mintTheme(dark ? Brightness.dark : Brightness.light);
          await tester.pumpWidget(ProviderScope(
            overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(() => _FakeLock(lock))],
            child: RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                // Phones fall back to their own emoji font. Tests have to name one.
                theme: theme.copyWith(
                    textTheme: theme.textTheme.apply(fontFamilyFallback: ['Noto Color Emoji']),
                    listTileTheme: theme.listTileTheme.copyWith(
                        leadingAndTrailingTextStyle:
                            theme.textTheme.bodyMedium!.copyWith(fontFamilyFallback: ['Noto Color Emoji']))),
                locale: Locale(lang),
                supportedLocales: const [Locale('en'), Locale('ar')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: home,
              ),
            ),
          ));
          await tester.pumpAndSettle();
        }

        Future<void> shot(String name) async {
          await tester.pumpAndSettle();
          // Logos are decoded outside the fake clock.
          await tester.runAsync(() async {
            for (final e in find.byType(Image).evaluate()) {
              await precacheImage((e.widget as Image).image, e);
            }
          });
          await tester.pumpAndSettle();
          debugDisableShadows = false;
          void repaint(RenderObject o) => o
            ..markNeedsPaint()
            ..visitChildren(repaint);
          repaint(boundary.currentContext!.findRenderObject()!);
          await tester.pump();
          debugDisableShadows = true;
          await tester.runAsync(() async {
            final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File('$_out/$lang-$name.png').writeAsBytes(png!.buffer.asUint8List());
          });
        }

        Future<void> tab(String name) async {
          await tester.tap(find.descendant(of: find.byType(MintNavBar), matching: find.text(name.tr())));
          await tester.pumpAndSettle();
        }

        Future<void> scrollTo(String text, {double alignment = 0.05}) async {
          for (var i = 0; i < 40 && find.text(text).evaluate().isEmpty; i++) {
            await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
            await tester.pumpAndSettle();
          }
          await Scrollable.ensureVisible(tester.element(find.text(text).last), alignment: alignment);
          await tester.pumpAndSettle();
        }

        Future<void> view(String name) async {
          await tester.tap(find.descendant(of: find.byType(PillTabs<int>).first, matching: find.text(name.tr())));
          await tester.pumpAndSettle();
        }

        await start(const HomeShell(), const AppLock(LockStatus.unlocked));
        if (dark) {
          await shot('dark');
          await tester.pumpWidget(const SizedBox());
          return;
        }
        await shot('home');
        await tab('Plan');
        await shot('plan');
        await tester.tap(find.text('Calendar'.tr()));
        await tester.pumpAndSettle();
        // A whole month: the current one may be almost over.
        await tester.tap(find.byTooltip('Next month'.tr()));
        await shot('calendar');
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await view('Goals');
        await shot('goals');
        await tab('Insights');
        await shot('insights');
        await view('Budgets');
        await shot('budgets');
        await tab('Wealth');
        await shot('wealth');
        await view('What you own');
        await scrollTo(useArabic ? 'شهادة ادخار' : 'Savings certificate', alignment: 0.4);
        await tester.tap(find.text(useArabic ? 'شهادة ادخار' : 'Savings certificate').last);
        await shot('certificate');
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await scrollTo('Zakat so far'.tr(), alignment: 0.4);
        await tester.tap(find.text('Zakat so far'.tr()).last);
        await shot('zakat');
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
        await tester.pumpAndSettle();
        await view('Accounts');
        await tester.tap(find.text('Add'.tr()).first);
        await shot('menu');
        await tester.tap(find.text('Bank account or debit card'.tr()));
        await shot('banks');
        await tester.tap(find.byTooltip('Close'.tr()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add'.tr()).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Plan'.tr()).last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text("Gam'eya".tr()));
        await tester.pumpAndSettle();
        await tester.tap(find.text("Gam'eya".tr()));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Name'.tr()), useArabic ? 'جمعية العيلة' : "Family gam'eya");
        await tester.enterText(find.widgetWithText(TextField, 'Monthly share'.tr()), '5000');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('turn 6')));
        await shot('gameya');
        await tester.tap(find.byTooltip('Close'.tr()));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add transaction'.tr()));
        await shot('add');
        // Half of a dinner paid back by a friend.
        await tester.enterText(find.widgetWithText(TextField, 'Amount'.tr()), '460');
        await tester.tap(find.text('Category'.tr()));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Refund'.tr()).first);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save'.tr()));
        await tester.tap(find.text('Save'.tr()));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pumpAndSettle();
        await tester.tap(
            find.descendant(of: find.byType(RefundLinkSheet), matching: find.text(useArabic ? 'طلبات' : 'Talabat')).first);
        await shot('refund');
        await tester.tap(find.text('Save'.tr()));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pumpAndSettle();
        await tab('Home');
        await tester.tap(find.byTooltip('Search transactions'.tr()));
        await shot('transactions');
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await shot('settings');
        // Started again, because screens that listen hold up what is saved outside the fake clock.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final ws = await db.ws();
          final bank = (await db.select(db.accounts).get()).firstWhere((a) => a.name == 'CIB');
          final id = await LedgerRepository(db).saveTxn(
              workspaceId: ws, type: TxType.expense, amount: 50000, currency: 'EGP', account: bank, date: DateTime.now(),
              title: useArabic ? 'عمر حسن' : 'Omar Hassan', rates: egp);
          await db.settingsDao.changeAskTransfers((ids) => ids..add(id));
        });
        await start(const HomeShell(), const AppLock(LockStatus.unlocked));
        await scrollTo('Was this between your accounts?'.tr(), alignment: 0.3);
        await shot('transfer');
        await tester.pumpWidget(const SizedBox());
        await start(const LockScreen(), const AppLock(LockStatus.locked, hasPin: true));
        await shot('lock');
        await tester.pumpWidget(const SizedBox());
      });
    }
  });
}
