import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/insights.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/screens/accounts_screen.dart';
import 'package:mint/screens/asset_sheets.dart';
import 'package:mint/screens/bills_calendar.dart';
import 'package:mint/screens/budgets_screen.dart';
import 'package:mint/screens/circle_sheets.dart';
import 'package:mint/screens/export_sheet.dart';
import 'package:mint/screens/import_screen.dart';
import 'package:mint/screens/plan_screen.dart';
import 'package:mint/screens/plan_sheets.dart';
import 'package:mint/screens/price_sheets.dart';
import 'package:mint/screens/range_report_screen.dart';
import 'package:mint/screens/transactions_screen.dart';
import 'package:mint/screens/warranty_sheet.dart';
import 'package:mint/screens/week_screen.dart';
import 'package:mint/screens/year_screen.dart';
import 'package:mint/screens/zakat_page.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

class _Unlocked extends LockNotifier {
  @override
  AppLock build() => const AppLock(LockStatus.unlocked);
}

void main() {
  final now = DateTime.now(), today = dayOf(DateTime.now());
  late MintDatabase db;
  late Account cash, card;
  late RecurringRule rule;
  late Debt debt;
  late Circle circle;
  late Goal goal;
  late Asset gold;
  late Budget budget;
  late PriceItem price;

  /// Everything typed by the user is in Arabic, so what is left in English is ours.
  Future<void> seed() async {
    final ws = await db.ws();
    final ledger = LedgerRepository(db), planning = PlanningRepository(db, ledger);
    cash = await db.cash(ws);
    card = await db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'فيزا البنك', type: AccountType.card, currency: 'EGP', openingBalance: const Value(-1234567),
        creditLimit: const Value(5000000), statementDay: Value(plusDays(today, -9).day), dueDay: Value(plusDays(today, 12).day),
        minPercent: const Value(5), cardDigits: const Value('1234,5678'))));
    await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'حساب قديم', type: AccountType.bank, currency: 'EGP', archived: const Value(true)));
    final categories = await db.ledgerDao.watchCategories(ws).first;
    int category(String icon, {bool income = false}) =>
        categories.firstWhere((c) => c.icon == icon && c.isIncome == income).id;
    Future<void> add(int amount, int daysAgo,
            {String title = '', TxType type = TxType.expense, int? category, Account? to}) =>
        ledger.saveTxn(
            workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: cash, toAccount: to, title: title,
            categoryId: category, date: plusDays(today, -daysAgo), rates: egp);
    await add(99999999, 40, type: TxType.income, category: category('salary', income: true));
    for (var i = 0; i < 6; i++) {
      await add(12345678 ~/ (i + 1), i * 2,
          category: category(['groceries', 'food', 'home', 'bills', 'phone', 'family'][i]));
    }
    await add(5000, 3, category: category('other'));
    await add(5000, 1, type: TxType.transfer, to: card);
    for (var i = 1; i < 4; i++) {
      await add(9900, i * 30, title: 'نادي', category: category('fun'));
    }

    RecurringRulesCompanion repeat(String title, {bool active = true, bool auto = false, TxType type = TxType.expense}) =>
        RecurringRulesCompanion.insert(
            workspaceId: ws, title: title, type: type, amount: 25000, currency: 'EGP', accountId: cash.id,
            frequency: Frequency.quarterly, startDate: plusDays(today, 10), autoPost: Value(auto), active: Value(active),
            isSubscription: const Value(true));
    await planning.saveRule(repeat('الإنترنت'));
    await planning.saveRule(repeat('الراتب', type: TxType.income, auto: true));
    await planning.saveRule(repeat('مجلة', active: false));
    rule = (await db.planningDao.watchRules(ws).first).first;

    for (final d in DebtDirection.values) {
      await planning.addDebt(
          DebtsCompanion.insert(workspaceId: ws, title: 'لابتوب', direction: d, principal: 1200000, currency: 'EGP',
              isInstallment: Value(d == DebtDirection.owedByMe), installments: const Value(12), fees: const Value(200000),
              firstDue: Value(plusDays(today, 10))),
          date: now, rates: egp);
    }
    debt = (await db.planningDao.watchDebts(ws).first).firstWhere((d) => d.isInstallment);
    await planning.payDebt(debt, 100000, account: cash, date: now, rates: egp);

    await planning.addCircle(
        CirclesCompanion.insert(workspaceId: ws, name: 'جمعية العائلة', share: 100000, currency: 'EGP', members: 10,
            myTurn: 3, extraTurns: const Value('7'), startDate: plusDays(today, 10)),
        rates: egp);
    circle = (await db.planningDao.watchCircles(ws).first).single;
    await planning.moveCircle(circle, TxType.circleOut, 50000, account: cash, date: now, rates: egp);

    for (final (name, deadline) in [('سيارة', null), ('رمضان', plusDays(today, 90)), ('سفر', plusDays(today, -9))]) {
      await db.into(db.goals).insert(GoalsCompanion.insert(workspaceId: ws, name: name, target: 9000000, currency: 'EGP',
          deadline: Value(deadline), season: Value(name == 'رمضان' ? Season.ramadan : null)));
    }
    goal = (await db.select(db.goals).get()).last;
    await db.into(db.goalContributions).insert(GoalContributionsCompanion.insert(goalId: goal.id, amount: 5000, date: now));

    for (final kind in AssetKind.values) {
      await planning.saveAsset(
          AssetsCompanion.insert(workspaceId: ws, name: 'أصل', kind: kind, quantity: 2.5, unitPrice: 700000,
              cost: const Value(1000000), currency: 'EGP',
              maturity: Value(kind == AssetKind.certificate ? plusDays(today, 20) : null)),
          now: DateTime(2020));
    }
    gold = (await db.planningDao.watchAssets(ws).first).firstWhere((a) => a.kind == AssetKind.gold);

    for (final (name, ends) in [('غسالة', 14), ('خلاط', -14)]) {
      await db.planningDao.saveWarranty(
          WarrantiesCompanion.insert(workspaceId: ws, name: name, bought: plusDays(today, -400), expires: plusDays(today, ends)),
          null);
    }
    await db.planningDao.setBudget(ws, null, 9000000, 80);
    await db.planningDao.setBudget(ws, category('groceries'), 90000000, 80);
    budget = (await db.select(db.budgets).get()).first;
    price = await db.into(db.priceItems).insertReturning(
        PriceItemsCompanion.insert(workspaceId: ws, name: 'زيت', currency: 'EGP'));
    for (final (days, amount) in [(100, 5000), (1, 7000)]) {
      await db.into(db.pricePoints).insert(
          PricePointsCompanion.insert(itemId: price.id, amount: amount, date: plusDays(today, -days)));
    }
    await db.settingsDao.put('goldPrice', '100000');
    await db.settingsDao.put('zakatDue', plusDays(today, 15).toIso8601String());
    await planning.payZakat(ws, 10000, 'EGP', cash, date: now, yearDone: false, due: null, rates: egp);
    // The breakdown names spending without a category itself.
    await (db.update(db.transactions)..where((t) => t.type.equalsValue(TxType.expense) & t.categoryId.isNull()))
        .write(TransactionsCompanion(categoryId: Value(category('family'))));
  }

  setUpAll(() async {
    final font = FontLoader('Readex Pro');
    for (final w in ['400Regular', '600SemiBold', '700Bold']) {
      font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
    }
    await font.load();
  });
  setUp(() async {
    useArabic = true;
    db = await openTestDb();
    await seed();
  });
  tearDown(() async {
    useArabic = false;
    await db.close();
  });

  Future<void> start(WidgetTester tester, Widget Function() page, {bool sheet = false}) async {
    tester.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(_Unlocked.new)],
      child: MaterialApp(
        theme: mintTheme(Brightness.light),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Consumer(builder: (context, ref, _) {
          // What the sheets read when they open.
          for (final p in [
            accountsProvider, balancesProvider, assetsProvider, categoriesProvider, historyProvider, rulesProvider, //
            goalsProvider, contributionsProvider, warrantiesProvider, budgetGroupsProvider,
          ]) {
            ref.watch(p);
          }
          ref.watch(debtsProvider);
          ref.watch(circlesProvider);
          ref.watch(pricesProvider);
          if (!ref.watch(settingsReadyProvider).hasValue) return const SizedBox();
          return Scaffold(
            body: TextButton(
                onPressed: () => sheet
                    ? showModalBottomSheet<void>(
                        context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => page())
                    : Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page())),
                child: const Text('open')),
          );
        }),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Every text on the way to the end of the page.
  Future<Set<String>> read(WidgetTester tester) async {
    final seen = <String>{};
    for (var i = 0; i < 25; i++) {
      for (final e in find.byType(RichText).evaluate()) {
        seen.add((e.widget as RichText).text.toPlainText());
      }
      final scrollables = find.byType(Scrollable).evaluate().where((e) => (e.widget as Scrollable).axis == Axis.vertical);
      if (scrollables.isEmpty) break;
      final target = find.byWidget(scrollables.first.widget);
      await tester.drag(target, const Offset(0, -300), warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    return seen;
  }

  void allArabic(Set<String> texts) {
    expect(texts.length, greaterThan(3));
    // MB is a unit, EGP a code.
    final english = RegExp(r"[A-Za-z']{2,}[ ,.:&-]+[A-Za-z']{2,}");
    expect([for (final t in texts) if (english.hasMatch(t)) t], isEmpty);
    expect([for (final t in texts) if (t.contains(RegExp(r'\{\w+\}|\|'))) t], isEmpty, reason: 'unfilled');
  }

  final pages = <String, Widget Function()>{
    'plan': () => const Scaffold(body: PlanScreen()),
    'calendar': () => const BillsCalendarPage(),
    'wealth': () => const Scaffold(body: AccountsScreen()),
    'card': () => AccountPage(card.id),
    'zakat': () => const ZakatPage(),
    'insights': () => const Scaffold(body: BudgetsScreen()),
    'week': () => const WeekScreen(),
    'year': () => const YearScreen(),
    'range': () => const RangeReportScreen(),
    'transactions': () => const ActivityPage(),
    'import': () => const ImportScreen('تاريخ,مبلغ\n2026-01-25,120\n2026-01-26,x', {}),
  };
  final sheets = <String, Widget Function()>{
    'bill': () => RuleSheet(rule),
    'new debt': () => const DebtSheet(),
    'debt edit': () => DebtSheet(edit: debt),
    'debt': () => DebtDetailSheet(debt.id),
    'link': () => LinkTxnSheet(debt: debt),
    "new gam'eya": () => const CircleSheet(),
    "gam'eya": () => CircleDetailSheet(circle.id),
    'new goal': () => const GoalSheet(),
    'goal': () => GoalDetailSheet(goal.id),
    'new asset': () => const AssetSheet(),
    for (final k in AssetKind.values) 'new ${k.name}': () => AssetSheet(kind: k),
    'asset': () => AssetSheet(edit: gold),
    'trade': () => TradeSheet(gold),
    'gold prices': () => const PricesSheet(),
    'new account': () => const AccountSheet(),
    'card edit': () => AccountSheet(edit: card),
    'pay card': () => PayCardSheet(CardStatus(card, -1234567, const [], today)),
    'budget': () => BudgetSheet(edit: budget),
    'new price': () => const PriceSheet(),
    'price': () => PriceSheet(id: price.id),
    'warranty': () => const WarrantySheet(),
    'export': () => ExportSheet((_) {}),
  };

  for (final (group, sheet) in [(pages, false), (sheets, true)]) {
    for (final MapEntry(key: name, value: page) in group.entries) {
      testWidgets('$name ${sheet ? 'sheet' : 'page'}', (tester) async {
        await start(tester, page, sheet: sheet);
        final texts = await read(tester);
        // First, or a failure leaves the database open and stops the next test.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        allArabic(texts);
      });
    }
  }

  testWidgets('the filters', (tester) async {
    await start(tester, () => const ActivityPage());
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    final texts = await read(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    allArabic(texts);
  });

  test('every kind has an Arabic name', () {
    for (final name in [for (final k in AssetKind.values) k.label, for (final p in WorthPart.values) p.label, for (final p in ZakatPart.values) p.label]) {
      expect(name, isNot(matches('[A-Za-z]')));
    }
  });

  test('stored English names are shown in Arabic and still recognised', () {
    expect((shownTitle(zakatTitle), shownTitle('Zakat al-Fitr')), ('الزكاة', 'Zakat al-Fitr'));
    expect((Season.ramadan.isNameOf('Ramadan'), Season.ramadan.isNameOf('رمضان'), Season.ramadan.isNameOf('Car')),
        (true, true, false));
    final bill = Upcoming(UpcomingKind.card, 1, 'CIB', today, 1, 'EGP', title: '{name} bill');
    expect(bill.title, 'فاتورة CIB');
    useArabic = false;
    expect((bill.title, monthYear(DateTime(2027, 5)), Frequency.weekly.label), ('CIB bill', 'May 2027', 'Weekly'));
  });
}
