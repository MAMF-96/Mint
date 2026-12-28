import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/glance_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/budgets_screen.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

final _day = DateTime(2027, 3, 10);

class _Today extends TodayNotifier {
  @override
  DateTime build() => _day;
}

Budget _budget({int id = 1, int amount = 1000, int? category, DateTime? month, DateTime? from, int carried = 0, DateTime? start, DateTime? lastDay, Frequency? every}) =>
    Budget(id: id, workspaceId: 1, amount: amount, alertPercent: 80, categoryId: category, month: month, rolloverFrom: from,
        carried: carried, start: start, lastDay: lastDay, every: every, name: start == null ? null : 'Trip');

void main() {
  late MintDatabase db;
  late LedgerRepository ledger;
  late int ws;
  late Account cash;
  late Map<String, int> cats;

  setUpAll(() async {
    final font = FontLoader('Readex Pro');
    for (final w in ['400Regular', '600SemiBold', '700Bold']) {
      font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
    }
    await font.load();
  });
  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    ws = await db.ws();
    cash = await db.cash(ws);
    cats = {for (final c in await db.ledgerDao.watchCategories(ws).first) if (!c.isIncome) c.icon: c.id};
  });
  tearDown(() async {
    useArabic = false;
    await db.close();
  });

  Future<int> add(int amount, DateTime date, {String? category, Set<int>? tags, List<({int? categoryId, int amount})>? parts, String currency = 'EGP'}) =>
      ledger.saveTxn(
          workspaceId: ws, type: TxType.expense, amount: amount, currency: currency, account: cash, title: 'x', date: date,
          categoryId: cats[category], rates: egp, tags: tags, parts: parts);
  Future<List<Budget>> stored() => db.planningDao.watchBudgets(ws).first;

  group('what is left moves on', () {
    final march = Period.containing(_day, 1);
    int carry(Budget b, Map<int, int> spent, {List<Budget> all = const [], Period? into}) =>
        carryInto(b, into ?? march, startDay: 1, all: all, spent: (m) => spent[m.start.month] ?? 0);

    test('adds up month by month, and spending too much takes nothing', () {
      final b = _budget(from: DateTime(2026, 12, 15), carried: 50);
      // December leaves 350, January goes over, February leaves 100.
      expect(carry(b, {12: 700, 1: 5000, 2: 900}), 100);
      expect(carry(b, {12: 700, 1: 1000, 2: 900}), 450);
      expect(carry(b, {12: 700}, into: march.shift(-3)), 50);
      expect(carry(b, {12: 700}, into: march.shift(-4)), 0);
      expect(carry(_budget(carried: 50), {}), 0);
    });

    test('a month with a limit of its own passes on what is left of that', () {
      final b = _budget(from: DateTime(2027, 1));
      final all = [b, _budget(id: 2, amount: 400, month: DateTime(2027, 2)), _budget(id: 3, amount: 9000, category: 7, month: DateTime(2027, 2))];
      expect(carry(b, {1: 200, 2: 300}, all: all), 100);
      expect(carry(b, {1: 200, 2: 900}, all: all), 0);
      expect([for (final x in budgetsFor(all, march.shift(-1))) x.id], [2, 3]);
    });

    test('and is part of the limit everywhere', () {
      final s = BudgetStatus(_budget(), 1100, carry: 300);
      expect((s.limit, s.remaining, s.state), (1300, 200, BudgetState.near));
      expect(allocated([BudgetStatus(_budget(category: 4), 0, carry: 300)], const {}), 1300);
      expect(safeToSpend(overall: s, upcoming: const [], rates: egp, today: _day, end: DateTime(2027, 3, 20)), 20);
    });
  });

  test('the dates of a budget', () {
    Period? on(DateTime day, {DateTime? lastDay, Frequency? every, DateTime? start}) =>
        budgetWindow(_budget(start: start ?? DateTime(2027, 3, 3, 15), lastDay: lastDay, every: every), day);
    expect(on(_day, lastDay: DateTime(2027, 3, 5)), Period(DateTime(2027, 3, 3), DateTime(2027, 3, 6)));
    expect(on(DateTime(2027, 3, 9), every: Frequency.weekly), Period(DateTime(2027, 3, 3), DateTime(2027, 3, 10)));
    expect(on(_day, every: Frequency.weekly), Period(DateTime(2027, 3, 10), DateTime(2027, 3, 17)));
    expect(on(DateTime(2027, 1, 1), every: Frequency.biweekly), Period(DateTime(2027, 3, 3), DateTime(2027, 3, 17)));
    expect(on(_day, every: Frequency.monthly, start: DateTime(2027, 1, 31)), Period(DateTime(2027, 2, 28), DateTime(2027, 3, 31)));
    expect(budgetWindow(_budget(), _day), isNull);
  });

  Future<ProviderContainer> open() async {
    final c = ProviderContainer(overrides: [dbProvider.overrideWithValue(db), todayProvider.overrideWith(_Today.new)]);
    addTearDown(c.dispose);
    c.listen(alertBudgetsProvider, (_, _) {});
    c.listen(dateBudgetsProvider, (_, _) {});
    c.listen(loadedProvider, (_, _) {});
    for (var i = 0; i < 100 && !c.read(loadedProvider); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return c;
  }

  test('other dates count their own spending, and never as the month', () async {
    final trip = await ledger.tag(ws, 'Trip');
    await add(100, DateTime(2027, 3, 8, 23, 59), category: 'food', tags: {trip});
    await add(1000, DateTime(2027, 3, 9), category: 'food', tags: {trip},
        parts: [(categoryId: cats['coffee'], amount: 300)]);
    await add(5000, DateTime(2027, 3, 11, 23), category: 'food');
    await add(70, DateTime(2027, 3, 12), category: 'food', tags: {trip});
    await add(900, DateTime(2024, 5, 5));
    await db.planningDao.setBudget(ws, cats['food'], 4000, 80);
    Future<void> save(String name, DateTime start, DateTime? last, {Set<String> of = const {}, int? tag, Frequency? every}) =>
        db.planningDao.saveBudgetGroup(ws, name, {for (final c in of) cats[c]!}, 10000, 80, start: start, lastDay: last, tagId: tag, every: every);
    final from = DateTime(2027, 3, 9), to = DateTime(2027, 3, 11);
    await save('all', from, to);
    await save('tag', from, to, tag: trip);
    await save('food', from, to, of: {'food'});
    await save('both', from, to, of: {'coffee'}, tag: trip);
    await save('old', DateTime(2024, 5), DateTime(2024, 5, 5));
    await save('week', DateTime(2027, 3, 1), null, every: Frequency.weekly);
    final c = await open();
    expect({for (final b in c.read(dateBudgetsProvider)) b.budget.name: b.spent},
        {'old': 900, 'all': 6000, 'tag': 1000, 'food': 5700, 'both': 300, 'week': 6170});
    final month = c.read(budgetStatusProvider(c.read(currentPeriodProvider)));
    expect([for (final b in month) (b.budget.categoryId, b.isOverall)], [(cats['food'], false)]);
    expect([for (final b in c.read(alertBudgetsProvider)) b.budget.name], unorderedEquals([null, 'all', 'tag', 'food', 'both', 'week']));

    // Setting a monthly limit leaves them alone, and so does a category of several going away.
    await db.planningDao.setBudget(ws, null, 1, 80);
    await db.planningDao.deleteCategory(cats['coffee']!);
    expect([for (final b in await stored()) b.name], unorderedEquals([null, null, 'all', 'tag', 'food', 'old', 'week']));
  });

  test('what is left reaches further back than the charts', () async {
    await add(400, DateTime(2025, 6, 5));
    await db.planningDao.setBudget(ws, null, 1000, 80, rolloverFrom: DateTime(2025, 6), carried: 5);
    final c = await open();
    // 21 months at 1000, less the 400.
    expect(c.read(budgetStatusProvider(c.read(currentPeriodProvider))).single.carry, 20605);
  });

  test('alerts come once for each round of its dates', () {
    final period = Period.containing(_day, 1);
    BudgetStatus week(DateTime start) =>
        BudgetStatus(_budget(id: 9, start: start), 850, window: Period(start, DateTime(start.year, start.month, start.day + 7)));
    List<String> due(BudgetStatus b, Set<String> sent) => [
          for (final a in dueAlerts(
              settings: AppSettings(const {'budgetAlerts': 'true'}), period: period, budgets: [b], line: null, accounts: const [],
              balances: const {}, sent: sent))
            a.key,
        ];
    expect(due(week(DateTime(2027, 2, 27)), {}), ['budget:9:near:2027-2-27']);
    expect(due(week(DateTime(2027, 2, 27)), {'budget:9:near:2027-2-27'}), isEmpty);
    expect(due(week(DateTime(2027, 3, 6)), {'budget:9:near:2027-2-27'}), ['budget:9:near:2027-3-6']);
  });

  test('changing the main currency converts what was left over', () async {
    await db.planningDao.setBudget(ws, null, 100000, 80, rolloverFrom: _day, carried: 5000);
    await db.settingsDao.setRate('USD', 50);
    await SettingsRepository(db).changeBaseCurrency(egp, 'USD');
    expect([for (final b in await stored()) (b.amount, b.carried)], [(2000, 100)]);
  });

  Future<void> start(WidgetTester tester, {double scale = 1, Size size = const Size(400, 2400)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), todayProvider.overrideWith(_Today.new)],
      child: MaterialApp(
          theme: mintTheme(Brightness.light),
          locale: Locale(useArabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: BudgetsScreen())),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tap(tester, find.text('Save'));
    // A new tag is read back from a stream first.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byType(FormSheet), findsNothing);
  }

  testWidgets('a new limit starts from what is left now', (tester) async {
    await tester.runAsync(() async {
      await add(20000, DateTime(2027, 2, 5));
      await db.planningDao.setBudget(ws, null, 50000, 80);
    });
    await start(tester);
    await tap(tester, find.text('Budgets'));
    Future<void> becomes(int amount, DateTime? from, int carried) => tester.runAsync(() async {
          final b = (await stored()).single;
          expect((b.amount, b.rolloverFrom, b.carried), (amount, from, carried));
        });
    await tap(tester, find.text('Whole month'));
    await tap(tester, find.byType(Switch));
    await save(tester);
    await becomes(50000, DateTime(2027, 3), 0);

    await tester.runAsync(() => db.planningDao.setBudget(ws, null, 50000, 80, rolloverFrom: DateTime(2027, 2)));
    await tester.pumpAndSettle();
    expect(find.textContaining('EGP 800 left of EGP 800, 0% used · EGP 300 moved from last month'), findsOneWidget);
    await tap(tester, find.text('Whole month'));
    await save(tester); // Nothing changed, so nothing moves.
    await becomes(50000, DateTime(2027, 2), 0);
    await tap(tester, find.text('Whole month'));
    await tester.enterText(find.widgetWithText(TextField, 'Monthly limit'), '100');
    await save(tester);
    await becomes(10000, DateTime(2027, 3), 30000);
    expect(find.textContaining('EGP 400 left of EGP 400'), findsOneWidget);

    await tap(tester, find.text('Whole month'));
    await tap(tester, find.byType(Switch));
    await save(tester);
    await becomes(10000, null, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a trip is added, shown and changed', (tester) async {
    await tester.runAsync(() async {
      await add(10000, DateTime(2027, 3, 10), category: 'food');
      await db.planningDao.saveBudgetGroup(ws, 'Wedding', {}, 100, 80, start: DateTime(2027, 1, 2), lastDay: DateTime(2027, 1, 3));
      await db.planningDao.saveBudgetGroup(ws, 'Feast', {}, 100, 80, start: DateTime(2027, 5, 2), lastDay: DateTime(2027, 5, 3));
    });
    await start(tester);
    await tap(tester, find.text('Budgets'));
    expect(find.textContaining('Starts'), findsOneWidget);
    expect(find.text('Wedding'), findsNothing);
    await tap(tester, find.text('Finished'));
    expect(find.text('Wedding'), findsOneWidget);

    await tap(tester, find.text('Add').last);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Aswan');
    await tester.enterText(find.widgetWithText(TextField, 'Limit'), '800');
    await tap(tester, find.text('With any tag or none'));
    await tap(tester, find.text('A new tag').last);
    await tester.enterText(find.widgetWithText(TextField, 'Name of the tag'), 'Trip');
    await save(tester);
    await tester.runAsync(() async {
      final b = (await stored()).last;
      expect((b.name, b.amount, b.start, b.lastDay, b.every, b.categoryId, b.month), ('Aswan', 80000, _day, DateTime(2027, 3, 16), null, null, null));
      expect(b.tagId, (await db.ledgerDao.watchTags(ws).first).single.id);
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('0% used · 7 days left · EGP 114.28 a day'), findsOneWidget);

    await tap(tester, find.text('Aswan'));
    expect(find.text('Monthly'), findsNothing);
    await tap(tester, find.text('Trip'));
    await tap(tester, find.text('With any tag or none').last);
    await tap(tester, find.text('Does not repeat'));
    await tap(tester, find.text('Weekly').last);
    await tap(tester, find.text('All spending'));
    await tap(tester, find.text('Some categories').last);
    await tap(tester, find.text('Save'));
    expect(find.text('Choose the categories this budget covers.'), findsOneWidget);
    await tap(tester, find.widgetWithText(FilterChip, 'Eating out'));
    await save(tester);
    expect(find.textContaining('EGP 700 left of EGP 800, 13% used · 7 days left · EGP 100 a day'), findsOneWidget);
    await tester.runAsync(() async => expect((await stored()).last.lastDay, isNull));
    await tester.pumpWidget(const SizedBox());
  });

  for (final arabic in [false, true]) {
    testWidgets('fits a small phone with large text${arabic ? ' in Arabic' : ''}', (tester) async {
      useArabic = arabic;
      await tester.runAsync(() async {
        await db.settingsDao.put('language', arabic ? 'ar' : 'en');
        await db.planningDao.setBudget(ws, null, 123456789, 80, rolloverFrom: DateTime(2027, 1));
        await db.planningDao.saveBudgetGroup(ws, 'A long trip to the south', {}, 123456789, 80, start: _day, lastDay: DateTime(2027, 4, 3));
      });
      await start(tester, scale: 2, size: const Size(320, 640));
      await tap(tester, find.text('Budgets'.tr()).first);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('A long trip to the south'), 200, scrollable: list);
      await tap(tester, find.text('A long trip to the south'));
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -900));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'.tr()));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Add'.tr()).last);
      await tap(tester, find.text('Monthly'.tr()).first);
      await tester.ensureVisible(find.byType(Switch));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
