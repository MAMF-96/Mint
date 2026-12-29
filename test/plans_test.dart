import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/ar.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/brands.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/plans.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/screens/bills_calendar.dart';
import 'package:mint/screens/circle_sheets.dart';
import 'package:mint/screens/income_page.dart';
import 'package:mint/screens/plan_screen.dart';
import 'package:mint/screens/plan_sheets.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/screens/subscription_sheet.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

void main() {
  test('a transfer between own accounts is not a bill', () {
    final move = Upcoming(UpcomingKind.recurring, 1, 'To savings', DateTime(2026), 100, 'EGP');
    final rent = Upcoming(UpcomingKind.recurring, 2, 'Rent', DateTime(2026), 100, 'EGP', isSpending: true);
    expect((BillFilter.isMove(move), BillFilter.of(move)), (true, BillFilter.other));
    expect((BillFilter.isMove(rent), BillFilter.of(rent)), (false, BillFilter.bills));
  });

  late MintDatabase db;
  late PlanningRepository planning;
  late int ws;
  late Account cash;
  final now = DateTime.now(), today = dayOf(now), nextMonth = DateTime(now.year, now.month + 1, 10);

  setUpAll(() async {
    final font = FontLoader('Readex Pro');
    for (final w in ['400Regular', '600SemiBold', '700Bold']) {
      font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
    }
    await font.load();
  });
  setUp(() async {
    db = await openTestDb();
    planning = PlanningRepository(db, LedgerRepository(db));
    ws = await db.ws();
    cash = await db.cash(ws);
  });
  tearDown(() async {
    useArabic = false;
    await db.close();
  });

  Future<DebtStatus> debt() async =>
      DebtStatus((await db.planningDao.watchDebts(ws).first).single, await db.planningDao.watchDebtTransactions(ws).first);
  Future<CircleStatus> circle() async => CircleStatus(
      (await db.planningDao.watchCircles(ws).first).single, await db.planningDao.watchCircleTransactions(ws).first);

  Future<void> addPlan(List<PlannedPayment> plan, {Frequency every = Frequency.monthly, bool same = false, int? cardId, bool inBalance = false}) =>
      planning.addDebt(
          DebtsCompanion.insert(
              workspaceId: ws, title: 'Flat', direction: DebtDirection.owedByMe, principal: planTotal(plan), currency: 'EGP',
              isInstallment: const Value(true), installments: Value(plan.length), firstDue: Value(plan.first.due),
              frequency: Value(every), schedule: Value(same ? '' : writeSchedule(plan)), cardId: Value(cardId)),
          inBalance: inBalance, date: now, rates: egp);

  Future<Account> addCard(int opening) async => db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
      workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', openingBalance: Value(opening),
      creditLimit: const Value(800000), statementDay: const Value(25), dueDay: const Value(15))));

  Future<void> addRule(String title, int amount, {TxType type = TxType.expense, DateTime? start, String currency = 'EGP'}) =>
      planning.saveRule(RecurringRulesCompanion.insert(
          workspaceId: ws, title: title, type: type, amount: amount, currency: currency, accountId: cash.id,
          frequency: Frequency.monthly, startDate: start ?? nextMonth, autoPost: const Value(false)));

  Future<void> addCircle(DateTime start, {int paid = 0, int pots = 0, int turn = 2}) => planning.addCircle(
      CirclesCompanion.insert(workspaceId: ws, name: 'Work', share: 100000, currency: 'EGP', members: 10, myTurn: turn, startDate: start),
      sharesPaid: paid, potsReceived: pots, rates: egp);

  group('plans', () {
    test('every period has its dates, and a partial payment stays on the next one', () async {
      final start = DateTime(2027, 1, 31);
      expect([for (final p in equalPayments(100, 3, start, Frequency.bimonthly)) (p.due, p.amount)],
          [(start, 34), (DateTime(2027, 3, 31), 34), (DateTime(2027, 5, 31), 32)]);
      expect(nextPaymentDate([start, DateTime(2027, 2, 28)], Frequency.monthly), DateTime(2027, 3, 31));
      expect(nextPaymentDate([start, DateTime(2027, 2, 10)], Frequency.quarterly), DateTime(2027, 5, 10));

      await addPlan(steppedPayments(40000, 10000, 4, DateTime(2027, 1, 15), Frequency.quarterly), every: Frequency.quarterly);
      final d = (await debt()).debt;
      expect((d.principal, planKind(d)), (100000, PlanKind.smaller));
      await planning.payDebt(d, 45000, account: cash, date: now, rates: egp);
      final s = await debt();
      expect((s.paidInstallments, s.nextAmount, s.nextDue), (1, 25000, DateTime(2027, 4, 15)));
      final ahead = upcomingItems(
          now: DateTime(2027, 2), until: DateTime(2028), rules: [], debts: [s], accounts: [], balances: {}, txns: [], assets: []);
      expect([for (final u in ahead) (u.date.month, u.amount)], [(4, 25000), (7, 20000), (10, 10000)]);
    });

    test('the kind is read back from the payments', () async {
      final day = DateTime(2027, 1, 15);
      Future<PlanKind> kind(List<PlannedPayment> plan, {bool same = false}) async {
        await addPlan(plan, same: same);
        final d = (await debt()).debt;
        await db.delete(db.debts).go();
        return planKind(d);
      }

      expect(await kind(equalPayments(1000, 3, day, Frequency.monthly), same: true), PlanKind.same);
      expect(await kind(steppedPayments(1000, 333, 4, day, Frequency.monthly)), PlanKind.smaller);
      expect(await kind([(due: day, amount: 500000), (due: DateTime(2027, 4), amount: 100), (due: DateTime(2027, 5), amount: 300)]),
          PlanKind.different);
    });

    test('a purchase already in the card balance counts once', () async {
      final card = await addCard(-240000);
      await addPlan(equalPayments(240000, 12, nextMonth, Frequency.monthly), same: true, cardId: card.id, inBalance: true);
      final a = await db.ledgerDao.account(card.id), balance = await db.balance(card);
      final s = CardStatus(a, balance, const [], today, held: heldOn(a, [await debt()], egp));
      expect((s.owed, s.statement, s.available), (0, 0, 560000));
      await planning.postDue(nextMonth, egp);
      expect(await db.balance(card), -20000);
    });
  });

  group('what a card pays for', () {
    final at = DateTime(2027, 1, 10);
    Future<List<Upcoming>> ahead(int balance, {String currency = 'EGP', Rates? rates}) async {
      final card = await addCard(balance);
      await planning.saveRule(RecurringRulesCompanion.insert(
          workspaceId: ws, title: 'Netflix', type: TxType.expense, amount: 24000, currency: currency, accountId: card.id,
          frequency: Frequency.monthly, startDate: DateTime(2027, 1, 20), isSubscription: const Value(true)));
      return upcomingItems(
          now: at, until: DateTime(2027, 4), rules: await db.planningDao.watchRules(ws).first, debts: [], assets: [], txns: [],
          accounts: await db.ledgerDao.watchAccounts(ws).first, balances: {card.id: balance}, rates: rates);
    }

    List<int> months(List<Upcoming> items, [Rates? rates]) =>
        [for (final m in [1, 2, 3]) leftToPay(items, DateTime(2027, m), rates ?? egp).total];
    List<(int, int, int)> bills(List<Upcoming> items) =>
        [for (final u in items) if (u.kind == UpcomingKind.card) (u.date.month, u.date.day, u.amount)];

    test('counts once, in the bill it falls in', () async {
      final items = await ahead(-100000);
      expect([for (final u in items) if (u.kind == UpcomingKind.recurring) (u.date.month, u.card)], [(1, 'Visa'), (2, 'Visa'), (3, 'Visa')]);
      // Bought on 20 January, closed on the 25th, due on 15 February.
      expect(bills(items), [(1, 15, 100000), (2, 15, 24000), (3, 15, 24000)]);
      expect(months(items), [100000, 24000, 24000]);
      final netflix = items.firstWhere((u) => u.kind == UpcomingKind.recurring);
      expect((BillFilter.all.counts(netflix), BillFilter.bills.counts(netflix)), (false, true));
    });

    test('uses up money the bank owes the card first', () async {
      expect(bills(await ahead(30000)), [(3, 15, 18000)]);
    });

    test('in another currency is turned into the money of the card, or counts by itself', () async {
      final rates = Rates('EGP', const {'USD': 50});
      expect(months(await ahead(0, currency: 'USD', rates: rates), rates), [0, 1200000, 1200000]);
      await db.delete(db.recurringRules).go();
      final alone = await ahead(0, currency: 'USD');
      expect(bills(alone), isEmpty);
      expect(alone.first.card, isNull);
      expect(months(alone, rates), [1200000, 1200000, 1200000]);
    });
  });

  test("a gam'eya's turns can change, but not what is already settled", () async {
    await addCircle(DateTime(2027), paid: 2, pots: 1);
    final c = (await circle()).circle;
    CirclesCompanion row({int members = 10, int turn = 2, String more = ''}) => CirclesCompanion.insert(
        workspaceId: ws, name: 'New', share: 100000, currency: 'EGP', members: members, myTurn: turn, extraTurns: Value(more),
        startDate: DateTime(2027));
    await planning.saveCircle(c, row(turn: 5));
    expect((await circle()).turns, [5]);
    expect((await circle()).circle.name, 'New');
    for (final bad in [row(more: '7'), row(members: 12), row(turn: 11)]) {
      await expectLater(planning.saveCircle(c, bad), throwsA(isA<RuleException>()));
    }
  });

  test("a goal counts its assets and what a gam'eya holds", () async {
    Future<int> asset(String name, int price, String currency) => planning.saveAsset(
        AssetsCompanion.insert(workspaceId: ws, name: name, kind: AssetKind.gold, quantity: 1, unitPrice: price, currency: currency),
        now: now);
    final gold = await asset('Gold', 100000, 'EGP'), dollars = await asset('Dollars', 1000, 'USD');
    await addCircle(DateTime(2027), paid: 3);
    final id = await db.into(db.goals).insert(GoalsCompanion.insert(
        workspaceId: ws, name: 'Car', target: 9000000, currency: 'EGP', assetId: Value(gold)));
    await db.into(db.goalContributions).insert(GoalContributionsCompanion.insert(goalId: id, amount: 500, date: now));
    Future<({int total, Set<String> missing})> saved({Rates rates = egp}) async => goalSaved(
        (await db.select(db.goals).get()).single,
        contributions: await db.select(db.goalContributions).get(), sources: await db.select(db.goalSources).get(),
        assets: await db.select(db.assets).get(), circles: [await circle()], rates: rates);
    expect((await saved()).total, 100500, reason: 'the one asset of an older goal');

    // The old column and the new table together do not count it twice.
    await db.into(db.goalSources).insert(GoalSourcesCompanion.insert(goalId: id, assetId: Value(gold)));
    expect((await saved()).total, 100500);
    await planning.saveGoal(GoalsCompanion(id: Value(id)), assets: {gold, dollars}, circles: {(await circle()).circle.id});
    expect((await saved()).total, 500 + 100000 + 50000 + 300000);
    final unknown = await saved(rates: const Rates('EGP', {}));
    expect(unknown.total, 400500);
    expect(unknown.missing, {'USD'});

    await planning.moveCircle((await circle()).circle, TxType.circleIn, 1000000, date: now, rates: egp);
    expect((await saved()).total, 150500, reason: 'the pot is taken');
  });

  test('income sources tell what is still to come', () async {
    final until = DateTime(2027, 2);
    await addRule('Salary', 1000000, type: TxType.income, start: DateTime(2027, 1, 25));
    await addRule('Rent', 5000);
    await planning.saveAsset(
        AssetsCompanion.insert(
            workspaceId: ws, name: 'Certificate', kind: AssetKind.certificate, quantity: 1, unitPrice: 12000000, currency: 'EGP',
            rate: const Value(10), payout: const Value(Frequency.quarterly), start: Value(DateTime(2027, 1, 10)), accountId: Value(cash.id)),
        now: DateTime(2027, 1, 12));
    final all = incomeSources(await db.planningDao.watchRules(ws).first, await db.planningDao.watchAssets(ws).first, until);
    expect([for (final s in all) (s.name, s.amount, s.next, s.times)],
        [('Salary', 1000000, DateTime(2027, 1, 25), 1), ('Certificate', 300000, DateTime(2027, 4, 10), 0)]);
  });

  test('every listed service has a logo, and names chosen by an enum have Arabic', () {
    expect(subscriptionNames.toSet(), hasLength(subscriptionNames.length));
    addTearDown(() => useArabic = false);
    for (final n in subscriptionNames.where((n) => !const ['Gym', 'IPTV'].contains(n))) {
      useArabic = false;
      expect(brandOf(n), isNotNull, reason: n);
      useArabic = true;
      expect(brandOf(n.tr()), brandOf(n), reason: n);
    }
    useArabic = false;
    // Each has its own logo, but for what Apple sells under its own.
    expect({for (final n in subscriptionNames) ?brandOf(n)}, hasLength(subscriptionNames.length - 3));
    expect(findSubscriptions('فودافون'), ['Vodafone']);
    expect(findSubscriptions('نتفليكس'), ['Netflix']);
    expect(findSubscriptions('zzz'), isEmpty);
    useArabic = true;
    for (final label in [for (final k in PlanKind.values) k.label, for (final f in BillFilter.values) f.label]) {
      expect(ar.values, contains(label));
    }
  });

  group('screens', () {
    Future<void> open(WidgetTester tester, Widget child, {bool page = false, double scale = 1}) async {
      tester.view
        ..physicalSize = const Size(360, 740)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: mintTheme(Brightness.light),
          locale: Locale(useArabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Consumer(builder: (context, ref, _) {
            for (final p in [accountsProvider, balancesProvider, assetsProvider, categoriesProvider, historyProvider, rulesProvider, goalsProvider]) {
              ref.watch(p);
            }
            ref.watch(debtsProvider);
            ref.watch(circlesProvider);
            if (!ref.watch(settingsReadyProvider).hasValue) return const SizedBox();
            return Scaffold(
              body: TextButton(
                  onPressed: () => page
                      ? Navigator.push(context, MaterialPageRoute<void>(builder: (_) => child))
                      : showSheet<void>(context, child),
                  child: const Text('open')),
            );
          }),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Finder field(String label) => find.widgetWithText(TextField, label.tr());
    Future<void> type(WidgetTester tester, String label, String text) async {
      await tester.enterText(field(label), text);
      await tester.pumpAndSettle();
    }

    Future<void> chooseToday(WidgetTester tester, Finder f) async {
      await tap(tester, f);
      await tester.tap(find.text(MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel));
      await tester.pumpAndSettle();
    }

    testWidgets('equal installments of any period are added and edited', (tester) async {
      await open(tester, const DebtSheet());
      await type(tester, 'Who or what for', 'Flat');
      await tap(tester, find.text('Paid in installments'));
      await tap(tester, find.text('Monthly'));
      await tap(tester, find.text('Every 3 months').last);
      await type(tester, 'Every 3 months', '1000');
      await type(tester, 'Number of installments', '8');
      await chooseToday(tester, find.widgetWithText(InputDecorator, 'First due date'));
      await tap(tester, find.text('Save'));
      late Debt d;
      await tester.runAsync(() async => d = (await debt()).debt);
      expect((d.principal, d.installments, d.frequency, d.schedule), (800000, 8, Frequency.quarterly, ''));
      await close(tester);

      await open(tester, DebtSheet(edit: d));
      await type(tester, 'Total amount', '9000');
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async => d = (await debt()).debt);
      expect((d.principal, d.installments, d.frequency, d.schedule), (900000, 8, Frequency.quarterly, ''));
      await close(tester);
    });

    testWidgets('payments that get smaller are added and edited', (tester) async {
      await open(tester, const DebtSheet());
      await type(tester, 'Who or what for', 'Flat');
      await tap(tester, find.text('Paid in installments'));
      await tap(tester, find.text('Gets smaller'));
      await type(tester, 'Number of installments', '4');
      await type(tester, 'First payment', '100');
      await type(tester, 'Last payment', '400');
      await chooseToday(tester, find.widgetWithText(InputDecorator, 'First due date'));
      await tap(tester, find.text('Save'));
      expect(find.text('The last payment must be less than the first.'), findsOneWidget);
      await type(tester, 'Last payment', '40');
      expect(find.text('Total: EGP 280'), findsOneWidget);
      await tap(tester, find.text('Save'));
      late DebtStatus s;
      await tester.runAsync(() async => s = await debt());
      expect([for (final p in s.plan) p.amount], [10000, 8000, 6000, 4000]);
      expect(s.debt.principal, 28000);
      await close(tester);

      await open(tester, DebtSheet(edit: s.debt));
      expect(find.widgetWithText(TextField, '100'), findsOneWidget);
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async => expect((await debt()).debt, s.debt));
      await close(tester);
    });

    testWidgets('different payments are added, edited and shown', (tester) async {
      await open(tester, const DebtSheet());
      await type(tester, 'Who or what for', 'Flat');
      await tap(tester, find.text('Paid in installments'));
      await tap(tester, find.text('Different amounts'));
      await type(tester, 'Payment 1', '50000');
      await tap(tester, find.text('Add payment'));
      expect(find.text('Total: EGP 100,000'), findsOneWidget);
      await type(tester, 'Payment 2', '3000');
      for (var i = 0; i < 6; i++) {
        await tap(tester, find.text('Add payment'));
      }
      await tap(tester, find.byTooltip('Remove payment 8'));
      expect(find.text('Total: EGP 68,000'), findsOneWidget);
      await tap(tester, find.text('Save'));
      late DebtStatus s;
      await tester.runAsync(() async => s = await debt());
      expect((s.debt.installments, s.debt.principal, s.debt.firstDue), (7, 6800000, today));
      expect(s.plan[6].due, addMonths(today, 6));
      await close(tester);

      await open(tester, DebtSheet(edit: s.debt));
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async => expect((await debt()).debt, s.debt));
      await close(tester);

      await open(tester, DebtDetailSheet(s.debt.id));
      expect(find.text('Next one'), findsOneWidget);
      expect(find.textContaining('7. '), findsNothing);
      await tap(tester, find.text('Show all 7'));
      expect(find.textContaining('7. '), findsOneWidget);
      await close(tester);
    });

    testWidgets('a kind goes on from the one before', (tester) async {
      await open(tester, const DebtSheet());
      await tap(tester, find.text('Paid in installments'));
      await type(tester, 'Number of installments', '3');
      await type(tester, 'Total amount', '300');
      await tap(tester, find.text('Different amounts'));
      expect(find.widgetWithText(TextField, '100'), findsNWidgets(3));
      expect(find.text('Choose a date'), findsNWidgets(3));
      await type(tester, 'Payment 1', '200');
      await tap(tester, find.text('Same every time'));
      expect(find.widgetWithText(TextField, '400'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a purchase in the card balance is offered and taken out', (tester) async {
      late Account card;
      await tester.runAsync(() async => card = await addCard(-240000));
      await open(tester, const DebtSheet());
      await type(tester, 'Who or what for', 'Phone');
      await tap(tester, find.text('Paid in installments'));
      await type(tester, 'Total amount', '2400');
      await chooseToday(tester, find.widgetWithText(InputDecorator, 'First due date'));
      await tap(tester, find.text('No card, I pay them myself'));
      await tap(tester, find.text('Visa (EGP)').last);
      const label = "What is left is already in the card's balance";
      expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, label)).value, isTrue);
      await type(tester, 'Total amount', '3600');
      expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, label)).value, isFalse);
      await type(tester, 'Total amount', '2400');
      await tap(tester, find.text('Save'));
      // Today's installment is charged at once.
      await tester.runAsync(() async => expect(await db.balance(card), -20000));
      await close(tester);
    });

    testWidgets("a gam'eya is edited, and fewer shares drop their turns", (tester) async {
      late int id;
      await tester.runAsync(() async {
        await planning.addCircle(
            CirclesCompanion.insert(workspaceId: ws, name: 'Work', share: 100000, currency: 'EGP', members: 10, myTurn: 3,
                extraTurns: const Value('9'), startDate: DateTime(2027)),
            rates: egp);
        id = (await circle()).circle.id;
      });
      await open(tester, CircleDetailSheet(id));
      await tap(tester, find.text('Edit'));
      expect(find.text('Months you already paid'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Turn 9, September 2027' && w.properties.selected == true),
          findsOneWidget);
      await type(tester, 'Number of shares', '6');
      expect(find.byKey(const ValueKey('turn 9')), findsNothing);
      await tap(tester, find.text('Save'));
      expect(find.textContaining('past the last share'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('turn 5')));
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async => expect((await circle()).turns, [3, 5]));
      await close(tester);
    });

    testWidgets("a goal takes assets and a gam'eya, and keeps an older asset", (tester) async {
      late Goal goal;
      late int gold, silver;
      await tester.runAsync(() async {
        Future<int> asset(String name) => planning.saveAsset(
            AssetsCompanion.insert(workspaceId: ws, name: name, kind: AssetKind.gold, quantity: 1, unitPrice: 5, currency: 'EGP'), now: now);
        gold = await asset('Ring');
        silver = await asset('Coin');
        await addCircle(DateTime(2027));
        goal = await db.into(db.goals).insertReturning(
            GoalsCompanion.insert(workspaceId: ws, name: 'Car', target: 100, currency: 'EGP', assetId: Value(gold)));
      });
      await open(tester, GoalSheet(edit: goal));
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Ring')).selected, isTrue);
      await tap(tester, find.widgetWithText(ChoiceChip, 'Coin'));
      await tap(tester, find.widgetWithText(ChoiceChip, 'Work'));
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async {
        final sources = await db.select(db.goalSources).get();
        expect({for (final s in sources) ?s.assetId}, {gold, silver});
        expect([for (final s in sources) ?s.circleId], hasLength(1));
      });
      await close(tester);
    });

    testWidgets('a subscription is chosen from the Plan screen', (tester) async {
      await open(tester, const Scaffold(body: PlanScreen()), page: true);
      await tap(tester, find.text('Repeats'));
      await tester.scrollUntilVisible(find.text('Add subscription'), 200, scrollable: find.byType(Scrollable).hitTestable().first);
      await tap(tester, find.text('Add subscription'));
      final list = find.descendant(of: find.byType(SubscriptionSheet), matching: find.byType(Scrollable)).first;
      expect(tester.widgetList(find.byType(Mark, skipOffstage: false)).length, lessThan(subscriptionNames.length ~/ 2),
          reason: 'pictures further down load when they come near');
      await tester.scrollUntilVisible(find.text('Radarbot'), 300, scrollable: list);
      await tester.scrollUntilVisible(find.text('Search for a service'), -300, scrollable: list);
      await type(tester, 'Search for a service', 'spot');
      expect(find.text('Netflix'), findsNothing);
      await tap(tester, find.text('Spotify'));
      final sheet = tester.widget<QuickEntrySheet>(find.byType(QuickEntrySheet));
      expect((sheet.title, sheet.subscription, sheet.repeat), ('Spotify', true, Frequency.monthly));
      await close(tester);
    });

    testWidgets('the calendar totals and filters the month shown', (tester) async {
      await tester.runAsync(() async {
        await addRule('Rent', 500000);
        await addRule('Hosting', 1000, currency: 'JPY');
        await addRule('Salary', 2000000, type: TxType.income);
        await addPlan(equalPayments(300000, 3, nextMonth, Frequency.monthly), same: true);
      });
      await open(tester, const BillsCalendarPage(), page: true);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Left to pay in '), findsOneWidget);
      expect(find.text('EGP 6,000'), findsWidgets);
      await tap(tester, find.textContaining('How it adds up'));
      for (final amount in ['EGP 5,000', 'EGP 1,000', 'EGP 20,000']) {
        expect(find.text(amount), findsWidgets, reason: amount);
      }
      expect(find.textContaining('JPY not included'), findsOneWidget);
      await tap(tester, find.widgetWithText(ChoiceChip, 'Installments & loans'));
      expect(find.text('EGP 6,000'), findsNothing);
      expect(find.text('EGP 20,000'), findsNothing);
      expect(find.textContaining('JPY not included'), findsNothing);
      await close(tester);
    });

    testWidgets("the calendar lists a gam'eya payout after a month that has its share", (tester) async {
      await tester.runAsync(() => addCircle(DateTime(now.year, now.month, 28), turn: 2));
      await open(tester, const BillsCalendarPage(), page: true);
      expect(find.textContaining('1 payment · '), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('payout'), 100, scrollable: find.byType(Scrollable).first);
      await close(tester);
    });

    testWidgets('the income page adds up the month', (tester) async {
      await tester.runAsync(() async {
        await addRule('Salary', 2000000, type: TxType.income, start: today);
        for (final (type, amount) in [(TxType.income, 100000), (TxType.expense, 40000)]) {
          await LedgerRepository(db).saveTxn(
              workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: cash, date: now, title: 'x', rates: egp);
        }
      });
      await open(tester, const IncomePage(), page: true);
      for (final amount in ['EGP 21,000', 'EGP 1,000', 'EGP 600']) {
        expect(find.text(amount), findsOneWidget, reason: amount);
      }
      expect(find.text('EGP 20,000'), findsNWidgets(2));
      await tap(tester, find.widgetWithText(ListTile, 'Salary'));
      expect(find.byType(RuleSheet), findsOneWidget);
      await close(tester);
      await tester.runAsync(() => db.delete(db.recurringRules).go());
      await open(tester, const IncomePage(), page: true);
      expect(find.textContaining('Add your salary'), findsOneWidget);
      await close(tester);
    });

    testWidgets('everything fits in Arabic at twice the text size', (tester) async {
      useArabic = true;
      late DebtStatus d;
      late Circle c;
      await tester.runAsync(() async {
        await addPlan([(due: today, amount: 50000000), for (var i = 1; i < 9; i++) (due: addMonths(today, i * i), amount: 1234567)]);
        d = await debt();
        await planning.payDebt(d.debt, 50100000, account: cash, date: now, rates: egp);
        await addCircle(today, turn: 1);
        c = (await circle()).circle;
        await addRule('الراتب', 200000000, type: TxType.income, start: today);
        await planning.saveAsset(
            AssetsCompanion.insert(workspaceId: ws, name: 'خاتم ذهب', kind: AssetKind.gold, quantity: 1, unitPrice: 5, currency: 'EGP'), now: now);
      });
      for (final (child, page) in [
        (DebtSheet(edit: d.debt), false), (DebtDetailSheet(d.debt.id), false), (CircleSheet(edit: c), false),
        (CircleDetailSheet(c.id), false), (const GoalSheet(), false), (const SubscriptionSheet(), false),
        (const BillsCalendarPage(), true), (const IncomePage(), true), (const Scaffold(body: PlanScreen()), true), //
      ]) {
        await open(tester, child, page: page, scale: 2);
        final english = RegExp(r"[A-Za-z']{2,}[ ,.:&-]+[A-Za-z']{2,}");
        for (var i = 0; i < 12; i++) {
          final texts = [for (final e in find.byType(RichText).evaluate()) (e.widget as RichText).text.toPlainText()];
          expect([for (final t in texts) if (english.hasMatch(t) && !subscriptionNames.contains(t)) t], isEmpty, reason: '$child');
          await tester.drag(
              find.byWidget(find.byType(Scrollable).evaluate().map((e) => e.widget as Scrollable).firstWhere((s) => s.axis == Axis.vertical)),
              const Offset(0, -400), warnIfMissed: false);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$child');
        }
        await close(tester);
      }
      await open(tester, const DebtSheet(), scale: 2);
      await tap(tester, find.text('يُسدد على أقساط'));
      for (final k in PlanKind.values) {
        await tap(tester, find.text(k.label));
        expect(tester.takeException(), isNull);
      }
      await close(tester);
    });
  });
}
