import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/ar.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/accounts_screen.dart';
import 'package:mint/screens/bills_calendar.dart';
import 'package:mint/screens/circle_sheets.dart';
import 'package:mint/screens/asset_sheets.dart';
import 'package:mint/screens/plan_sheets.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

Matcher breaksRule(String text) =>
    throwsA(isA<RuleException>().having((e) => e.message, 'message', contains(text)));

void main() {
  late MintDatabase db;
  late LedgerRepository ledger;
  late PlanningRepository planning;
  late int ws;
  late Account cash;

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    planning = PlanningRepository(db, ledger);
    ws = await db.ws();
    cash = await db.cash(ws);
  });
  tearDown(() => db.close());

  Future<Account> addCard({int? statement = 25, int? due = 15, int? min = 5, String currency = 'EGP', int opening = 0}) async =>
      db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: 'Visa', type: AccountType.card, currency: currency, openingBalance: Value(opening),
          creditLimit: const Value(1000000), dueDay: Value(due), statementDay: Value(statement), minPercent: Value(min))));

  Future<int> add(TxType type, int amount, DateTime date, {Account? account, Account? to, String currency = 'EGP', String title = 'x', int? category}) =>
      ledger.saveTxn(workspaceId: ws, type: type, amount: amount, currency: currency, account: account ?? cash,
          toAccount: to, title: title, date: date, categoryId: category, rates: egp);

  Future<List<Txn>> txns() => db.ledgerDao.watchTransactions(ws).first;
  Future<Txn> txn(int id) async => (await txns()).firstWhere((t) => t.id == id);
  Future<CardStatus> status(Account card, DateTime today) async =>
      CardStatus(card, await db.balance(card), await txns(), today);
  Future<DebtStatus> debt() async =>
      DebtStatus((await db.planningDao.watchDebts(ws).first).single, await db.planningDao.watchDebtTransactions(ws).first);
  Future<CircleStatus> circle() async => CircleStatus(
      (await db.planningDao.watchCircles(ws).first).single, await db.planningDao.watchCircleTransactions(ws).first);

  group('credit card', () {
    test('payments and refunds reduce the closed statement first', () async {
      final card = await addCard();
      await add(TxType.expense, 100000, DateTime(2026, 11, 25, 23), account: card); // on the closing day
      await add(TxType.expense, 30000, DateTime(2026, 11, 26, 8), account: card);
      final today = DateTime(2026, 12, 2);
      var c = await status(card, today);
      expect((c.closed, c.dueDate, c.nextDueDate), (DateTime(2026, 11, 25), DateTime(2026, 12, 15), DateTime(2027, 1, 15)));
      expect((c.statement, c.statementLeft, c.minimumLeft, c.nextStatement), (100000, 100000, 5000, 30000));
      expect((c.available, c.used), (870000, 0.13));
      List<(DateTime, int)> bills(List<Upcoming> all) => [for (final u in all) (u.date, u.amount)];
      expect(bills(await planning.upcoming(today)), [(DateTime(2026, 12, 15), 100000), (DateTime(2027, 1, 15), 30000)]);

      await add(TxType.income, 4000, DateTime(2026, 11, 28), account: card); // refund
      await add(TxType.transfer, 50000, DateTime(2026, 11, 30), to: card);
      c = await status(card, today);
      expect((c.statementLeft, c.minimumLeft, c.nextStatement), (46000, 0, 30000));

      await add(TxType.transfer, 56000, today, to: card); // 10000 too much
      c = await status(card, today);
      expect((c.statement, c.statementLeft, c.nextStatement), (100000, 0, 20000));
      expect(bills(await planning.upcoming(today)), [(DateTime(2027, 1, 15), 20000)]);
    });

    test('an unpaid statement is late until the next one takes it in', () async {
      final card = await addCard();
      await add(TxType.expense, 1000, DateTime(2026, 11, 20), account: card);
      expect((await planning.upcoming(DateTime(2026, 12, 20))).single.date, DateTime(2026, 12, 15));
      final c = await status(card, DateTime(2026, 12, 26));
      expect((c.closed, c.statementLeft, c.dueDate, c.nextStatement), (DateTime(2026, 12, 25), 1000, DateTime(2027, 1, 15), 0));
    });

    test('statement and due days at month ends', () async {
      Future<(DateTime?, DateTime?, DateTime?)> dates(int statement, int due, DateTime today) async {
        final c = await status(await addCard(statement: statement, due: due), today);
        return (c.closed, c.dueDate, c.nextDueDate);
      }

      // Due later in the same month.
      expect(await dates(5, 28, DateTime(2027, 2, 6)), (DateTime(2027, 2, 5), DateTime(2027, 2, 28), DateTime(2027, 3, 28)));
      // Still open on its own day.
      expect(await dates(5, 28, DateTime(2027, 2, 5)), (DateTime(2027, 1, 5), DateTime(2027, 1, 28), DateTime(2027, 2, 28)));
      expect(await dates(31, 20, DateTime(2027, 3, 1)), (DateTime(2027, 2, 28), DateTime(2027, 3, 20), DateTime(2027, 4, 20)));
      expect(await dates(31, 20, DateTime(2027, 2, 28)), (DateTime(2027, 1, 31), DateTime(2027, 2, 20), DateTime(2027, 3, 20)));
      expect(await dates(20, 31, DateTime(2027, 4, 21)), (DateTime(2027, 4, 20), DateTime(2027, 4, 30), DateTime(2027, 5, 31)));
    });

    test('a credit balance, no statement day and no due day', () async {
      final today = DateTime(2026, 12, 1);
      var card = await addCard();
      await add(TxType.income, 50000, DateTime(2026, 11, 20), account: card);
      await add(TxType.expense, 20000, DateTime(2026, 11, 28), account: card);
      var c = await status(card, today);
      expect((c.statement, c.statementLeft, c.minimumLeft, c.nextStatement, c.owed), (0, 0, 0, 0, 0));
      await add(TxType.expense, 40000, DateTime(2026, 11, 29), account: card);
      expect((await status(card, today)).nextStatement, 10000);

      card = await addCard(statement: null);
      await add(TxType.expense, 700, DateTime(2026, 11, 28), account: card);
      c = await status(card, today);
      expect((c.closed, c.owed), (null, 700));
      expect((await planning.upcoming(today)).where((u) => u.id == card.id).single.amount, 700);

      card = await addCard(due: null);
      await add(TxType.expense, 700, DateTime(2026, 11, 28), account: card);
      expect((await status(card, today)).nextStatement, 700);
      expect((await planning.upcoming(today)).where((u) => u.id == card.id), isEmpty);
    });

    test('a foreign card counts in its own currency, installments included', () async {
      final card = await addCard(currency: 'USD');
      await planning.addDebt(
          DebtsCompanion.insert(workspaceId: ws, title: 'Phone', direction: DebtDirection.owedByMe, principal: 1000000,
              currency: 'EGP', isInstallment: const Value(true), installments: const Value(10), firstDue: Value(DateTime(2026, 11, 20))),
          date: DateTime(2026, 11, 1), rates: egp);
      await planning.payDebt((await debt()).debt, 100000, account: card, date: DateTime(2026, 11, 20), rates: egp);
      await add(TxType.transfer, 50000, DateTime(2026, 11, 28), to: card); // 10 USD
      final c = await status(card, DateTime(2026, 12, 1));
      expect((c.statement, c.statementLeft, c.minimumLeft), (2000, 1000, 0));
      expect((await planning.upcoming(DateTime(2026, 12, 1))).firstWhere((u) => u.kind == UpcomingKind.card).currency, 'USD');
    });
  });

  group('installment plan', () {
    Future<void> plan({int fees = 240000}) => planning.addDebt(
        DebtsCompanion.insert(workspaceId: ws, title: 'Laptop', direction: DebtDirection.owedByMe, principal: 1200000,
            currency: 'EGP', isInstallment: const Value(true), installments: const Value(12), fees: Value(fees),
            firstDue: Value(DateTime(2027, 1, 1))),
        date: DateTime(2027, 1, 1), rates: egp);

    test('fees stay between zero and the total', () async {
      await expectLater(plan(fees: -1), breaksRule('cash price'));
      await expectLater(plan(fees: 1200001), breaksRule('cash price'));
      await plan();
      expect((await debt()).extraCost, 240000);
      expect(extraCostText(240000, 2000000, 'EGP'), 'Costs EGP 2,400 more than cash (12%)');
      expect(extraCostText(0, 2000000, 'EGP'), isNull);
    });

    test('editing keeps payments and refuses a total below them', () async {
      await plan();
      final before = (await debt()).debt;
      await planning.payDebt(before, 200000, account: cash, date: DateTime(2027, 2, 1), rates: egp);
      Future<void> save(int principal, {int fees = 0}) => planning.saveDebt(before,
          title: 'Mac', principal: principal, installments: 12, firstDue: before.firstDue, fees: fees, note: '');
      await expectLater(save(100000), breaksRule('already paid'));
      await expectLater(save(1300000, fees: 1300001), breaksRule('cash price'));
      await save(1200000, fees: 100000);
      final d = await debt();
      expect((d.debt.title, d.paid, d.paidInstallments, d.remaining, d.extraCost), ('Mac', 200000, 2, 1000000, 100000));
    });

    test('a loan that moved money keeps its amount', () async {
      await planning.addDebt(
          DebtsCompanion.insert(workspaceId: ws, title: 'Ali', direction: DebtDirection.owedToMe, principal: 500, currency: 'EGP'),
          account: cash, date: DateTime(2027), rates: egp);
      final d = (await debt()).debt;
      Future<void> save(int principal) =>
          planning.saveDebt(d, title: 'Omar', principal: principal, installments: 1, firstDue: null, fees: 0, note: '');
      await expectLater(save(600), breaksRule('moved money'));
      await save(500);
      expect((await debt()).debt.title, 'Omar');
    });

    test('paying off early closes it without inventing spending', () async {
      await plan();
      await planning.payDebt((await debt()).debt, 100000, account: cash, date: DateTime(2027, 1, 1), rates: egp);
      final d = (await debt()).debt;
      await expectLater(planning.payOffDebt(d, 1100001, account: cash, date: DateTime(2027, 2, 1), rates: egp), breaksRule('left'));
      await planning.payOffDebt(d, 950000, account: cash, date: DateTime(2027, 2, 1), rates: egp);
      final done = await debt();
      expect((done.isSettled, done.discount, done.extraCost, done.nextDue), (true, 150000, 90000, null));
      expect(await db.balance(cash), -1050000);
      expect(Summary(await txns(), egp).expense, 1050000);
      expect(await planning.upcoming(DateTime(2027, 2, 1)), isEmpty);

      Txn last(DebtStatus s) => s.payments.firstWhere((t) => t.amount == 950000);
      await ledger.deleteTxn(done.payments.firstWhere((t) => t.amount == 100000));
      expect((await debt()).discount, 150000, reason: 'an earlier payment did not bring the discount');
      await planning.unlinkTxn(last(await debt()));
      expect(((await debt()).paid, await db.balance(cash)), (0, -950000));
      await planning.payOffDebt(d, 950000, account: cash, date: DateTime(2027, 2, 1), rates: egp);
      await ledger.deleteTxns([last(await debt()).id]);
      expect((await debt()).payments, isEmpty);
    });
  });

  test('every repeat is found from three charges', () async {
    for (final (f, i) in [for (final (i, f) in Frequency.values.indexed) (f, i)]) {
      for (var n = 0; n < 3; n++) {
        await add(TxType.expense, 1000, occurrenceDate(DateTime(2024, 1, 10), f, n), title: f.name);
      }
      final last = occurrenceDate(DateTime(2024, 1, 10), f, 2);
      final found = detectRecurring([for (final t in await txns()) if (t.title == f.name) t], const [], last);
      expect((i, found.single.frequency), (i, f));
    }
  });

  test('a bill can cost something else this time only', () async {
    await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ws, title: 'Electricity', type: TxType.expense, amount: 500, currency: 'EGP', accountId: cash.id,
        frequency: Frequency.monthly, startDate: DateTime(2027, 1, 5), autoPost: const Value(false)));
    final r = (await db.planningDao.watchRules(ws).first).single;
    await planning.payOccurrence(r, 0, egp, amount: 730);
    await planning.payOccurrence((await db.planningDao.watchRules(ws).first).single, 1, egp);
    expect([for (final t in await txns()) t.amount], [500, 730]);
    await expectLater(planning.payOccurrence((await db.planningDao.watchRules(ws).first).single, 2, egp, amount: 0), breaksRule('above zero'));
  });

  group("gam'eya", () {
    CirclesCompanion two({String extra = '4'}) => CirclesCompanion.insert(
        workspaceId: ws, name: 'Work', share: 1000, currency: 'EGP', members: 5, myTurn: 2,
        extraTurns: Value(extra), startDate: DateTime(2027, 1, 1));

    test('two shares pay double and take two pots', () async {
      for (final bad in ['2', '6', '0', 'x', '4,4']) {
        await expectLater(planning.addCircle(two(extra: bad), rates: egp), breaksRule('other turns'));
      }
      await planning.addCircle(two(), sharesPaid: 2, potsReceived: 1, rates: egp);
      var c = await circle();
      expect((c.monthly, c.pot, c.total, c.sharesPaid, c.potsReceived), (2000, 5000, 10000, 2, 1));
      expect((c.balance, c.nextTurn, c.payoutDate), (-1000, 4, DateTime(2027, 4, 1)));
      Future<List<(DateTime, int, bool)>> due() async =>
          [for (final u in await planning.upcoming(DateTime(2027, 3, 1))) (u.date, u.amount, u.incoming)];
      expect((await due()).toSet(),
          {(DateTime(2027, 3, 1), 2000, false), (DateTime(2027, 4, 1), 2000, false), (DateTime(2027, 4, 1), 5000, true)});

      // A pot in two parts, and a month overpaid.
      await planning.moveCircle(c.circle, TxType.circleIn, 1500, account: cash, date: DateTime(2027, 3, 1), rates: egp);
      await planning.moveCircle(c.circle, TxType.circleOut, 2700, account: cash, date: DateTime(2027, 3, 1), rates: egp);
      c = await circle();
      expect((c.potLeft, c.nextAmount, c.isReceived), (3500, 1300, false));
      expect((await due()).toSet(), {(DateTime(2027, 4, 1), 1300, false), (DateTime(2027, 4, 1), 3500, true)});
      await planning.moveCircle(c.circle, TxType.circleIn, 3500, date: DateTime(2027, 4, 1), rates: egp);
      expect(((await circle()).isReceived, (await circle()).potLeft), (true, 0));
    });

    test('a transaction becomes a share and goes back as it was', () async {
      await planning.addCircle(two(), rates: egp);
      final c = (await circle()).circle;
      final food = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.icon == 'food').id;
      final spent = await txn(await add(TxType.expense, 2000, DateTime(2027, 1, 1), category: food));
      final got = await txn(await add(TxType.income, 5000, DateTime(2027, 2, 1)));
      final before = await db.balance(cash);
      await planning.linkTxn(spent, circle: c);
      await planning.linkTxn(got, circle: c);
      expect(((await circle()).paid, (await circle()).received, await db.balance(cash)), (2000, 5000, before));
      expect((Summary(await txns(), egp).expense, Summary(await txns(), egp).income), (0, 0));
      await expectLater(planning.linkTxn(spent, circle: c), breaksRule('cannot be used'));
      await planning.unlinkTxn(await txn(spent.id));
      await planning.unlinkTxn(await txn(got.id));
      expect((await txn(spent.id), await txn(got.id)), (spent, got));

      final big = await txn(await add(TxType.expense, 10001, DateTime(2027, 1, 1)));
      await expectLater(planning.linkTxn(big, circle: c), breaksRule('left'));
      final dollars = await txn(await add(TxType.expense, 1, DateTime(2027, 1, 1), currency: 'USD'));
      await expectLater(planning.linkTxn(dollars, circle: c), breaksRule('cannot be used'));
    });
  });

  test('a transaction becomes a debt payment, in the right direction only', () async {
    await planning.addDebt(
        DebtsCompanion.insert(workspaceId: ws, title: 'Ali', direction: DebtDirection.owedByMe, principal: 500, currency: 'EGP'),
        date: DateTime(2027), rates: egp);
    final d = (await debt()).debt;
    final spent = await txn(await add(TxType.expense, 200, DateTime(2027, 1, 2)));
    final got = await txn(await add(TxType.income, 200, DateTime(2027, 1, 2)));
    await expectLater(planning.linkTxn(got, debt: d), breaksRule('cannot be used'));
    await planning.linkTxn(spent, debt: d);
    expect(((await debt()).remaining, (await txn(spent.id)).type), (300, TxType.debtOut));
    await planning.unlinkTxn(await txn(spent.id));
    expect(await txn(spent.id), spent);
    await planning.payDebt(d, 100, date: DateTime(2027), rates: egp);
    await expectLater(planning.unlinkTxn((await debt()).payments.single), breaksRule('did not use an account'));
  });

  group('assets', () {
    Future<Asset> asset({double quantity = 10, int cost = 10000, String currency = 'EGP', AssetKind kind = AssetKind.investment, String name = 'Fund'}) async {
      final id = await planning.saveAsset(
          AssetsCompanion.insert(workspaceId: ws, name: name, kind: kind, quantity: quantity, unitPrice: 1200, cost: Value(cost), currency: currency),
          now: DateTime(2027));
      return (await db.planningDao.watchAssets(ws).first).firstWhere((a) => a.id == id);
    }

    Future<Asset> now(Asset a) async => (await db.planningDao.watchAssets(ws).first).firstWhere((x) => x.id == a.id);
    Future<void> trade(Asset a, bool buying, double units, int total, [Account? account]) =>
        planning.tradeAsset(a, buying: buying, units: units, total: total, account: account, date: DateTime(2027), rates: egp);

    test('buying averages the cost, selling keeps it, and money moves without spending', () async {
      final a = await asset();
      expect(gainText(a), '+EGP 20 (+20%) since bought');
      await trade(a, true, 5, 8000, cash);
      expect(((await now(a)).quantity, (await now(a)).cost, await db.balance(cash)), (15.0, 18000, -8000));
      await trade(a, false, 5, 9000, cash);
      expect(((await now(a)).quantity, (await now(a)).cost, await db.balance(cash)), (10.0, 12000, 1000));
      final all = Summary(await txns(), egp);
      expect((all.income, all.expense), (0, 0));
      await expectLater(trade(a, false, 11, 1), breaksRule('own that many'));
      await expectLater(trade(a, true, 0, 1), breaksRule('how many'));
      await trade(a, false, 10, 1);
      expect(((await now(a)).quantity, (await now(a)).cost), (0.0, 0));
      await trade(a, true, 2, 500);
      expect((await now(a)).cost, 500, reason: 'known again after selling everything');
    });

    test('an unknown cost stays unknown and a missing rate is said', () async {
      final a = await asset(cost: 0, quantity: 0.1);
      await trade(a, true, 0.2, 100);
      expect(((await now(a)).quantity, (await now(a)).cost), (0.3, 0));
      final euro = await asset(currency: 'EUR');
      await expectLater(trade(euro, true, 1, 100, cash), breaksRule('EUR'));
      expect((await now(euro)).quantity, 10);
    });

    test('one gold price sets the others and zakat', () async {
      expect((goldPriceFor(21, 800000), goldPriceFor(18, 800000)), (700000, 600000));
      expect([for (final n in ['21k bracelet', 'سلسلة عيار ٢١', '18 grams', 'ring 18K', '21ق']) karatIn(n)], [21, 21, null, 18, 21]);
      final a = await asset(kind: AssetKind.gold, name: 'Ring');
      await planning.updatePrices({a.id: 700000}, karats: {a.id: 21}, gold24: 800000, now: DateTime(2027, 2, 1));
      final s = AppSettings(await db.settingsDao.readSettings());
      expect(((await now(a)).unitPrice, s.goldPrice, karatOf(a, s), s.pricedAt(a.id)), (700000, 800000, 21, DateTime(2027, 2, 1)));
      // Renaming it does not make the price new.
      await planning.saveAsset((await now(a)).toCompanion(false).copyWith(name: const Value('Band')), karat: 21, now: DateTime(2027, 3, 1));
      expect(AppSettings(await db.settingsDao.readSettings()).pricedAt(a.id), DateTime(2027, 2, 1));
    });
  });

  test('every planning text has an Arabic one', () {
    final call = RegExp(r"'((?:[^'\\]|\\.)*)'\s*\.tr\(");
    for (final f in ['accounts_screen', 'plan_screen', 'plan_sheets', 'circle_sheets', 'bills_calendar']) {
      for (final m in call.allMatches(File('lib/screens/$f.dart').readAsStringSync())) {
        expect(ar, contains(m[1]), reason: f);
      }
    }
    for (final m in call.allMatches(File('lib/repositories/planning_repository.dart').readAsStringSync())) {
      expect(ar, contains(m[1]));
    }
  });

  group('screens', () {
    setUpAll(() async {
      final font = FontLoader('Readex Pro');
      for (final w in ['400Regular', '600SemiBold', '700Bold']) {
        font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
      }
      await font.load();
    });
    tearDown(() => useArabic = false);

    Future<void> open(WidgetTester tester, Widget child, {bool page = false}) async {
      tester.view
        ..physicalSize = const Size(360, 700)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: mintTheme(Brightness.light),
          home: Consumer(builder: (context, ref, _) {
            // What the sheets read when they open.
            for (final p in [
              accountsProvider, balancesProvider, assetsProvider, categoriesProvider, historyProvider, rulesProvider, //
            ]) {
              ref.watch(p);
            }
            ref.watch(debtsProvider);
            ref.watch(circlesProvider);
            ref.watch(settingsProvider);
            return Directionality(
              textDirection: useArabic ? TextDirection.rtl : TextDirection.ltr,
              child: Scaffold(
                body: TextButton(
                    onPressed: () => page
                        ? Navigator.push(context, MaterialPageRoute<void>(builder: (_) => child))
                        : showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => child),
                    child: const Text('open')),
              ),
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

    testWidgets('the card page shows the bill and pays it', (tester) async {
      late Account card;
      final today = dayOf(DateTime.now());
      await tester.runAsync(() async {
        // Closed yesterday.
        card = await addCard(statement: DateTime(today.year, today.month, today.day - 1).day, due: 15, opening: -100000);
        await add(TxType.expense, 25000, DateTime.now(), account: card);
      });
      await open(tester, AccountPage(card.id), page: true);
      expect(find.text('EGP 1,000'), findsWidgets);
      expect(find.text('EGP 250'), findsWidgets);
      expect(find.text('EGP 8,750 available, 13% of the limit used'), findsOneWidget);
      await tap(tester, find.text('Pay the bill'));
      await tap(tester, find.text('Minimum'));
      await tap(tester, find.text('Statement'));
      await tap(tester, find.text('Record payment'));
      await tester.runAsync(() async => expect(await db.balance(card), -25000));
      await tester.pumpAndSettle();
      expect(find.text('Paid in full', skipOffstage: false), findsOneWidget);
      await close(tester);
    });

    testWidgets('the account sheet asks for the statement day', (tester) async {
      late Account card;
      await tester.runAsync(() async => card = await addCard(due: null, statement: null, min: null));
      await open(tester, AccountSheet(edit: card));
      await tester.enterText(find.widgetWithText(TextField, 'Statement day'), '٢٥');
      await tap(tester, find.text('Save'));
      expect(find.text('Enter the due day too.'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Due day'), '15');
      await tester.enterText(find.widgetWithText(TextField, 'Minimum %'), '5');
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async {
        final a = await db.ledgerDao.account(card.id);
        expect((a.statementDay, a.dueDay, a.minPercent), (25, 15, 5));
      });
      await close(tester);
    });

    testWidgets('a new plan works out what it costs above cash', (tester) async {
      await open(tester, const DebtSheet());
      await tap(tester, find.text('Paid in installments'));
      await tester.enterText(find.widgetWithText(TextField, 'Every month'), '1000');
      await tester.enterText(find.widgetWithText(TextField, 'Number of installments'), '10');
      await tap(tester, find.text('More options'));
      await tester.enterText(find.widgetWithText(TextField, 'Cash price (optional)'), '8000');
      await tester.pumpAndSettle();
      expect(find.text('10000'), findsOneWidget);
      expect(find.text('Costs EGP 2,000 more than cash (25%)'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Total amount'), '12000');
      await tester.pumpAndSettle();
      expect(find.text('1200'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a debt opens, links a transaction, edits and pays off early', (tester) async {
      late int id;
      await tester.runAsync(() async {
        await planning.addDebt(
            DebtsCompanion.insert(workspaceId: ws, title: 'Laptop', direction: DebtDirection.owedByMe, principal: 120000,
                currency: 'EGP', isInstallment: const Value(true), installments: const Value(12), fees: const Value(20000),
                firstDue: Value(DateTime.now())),
            date: DateTime.now(), rates: egp);
        id = (await debt()).debt.id;
        await add(TxType.expense, 10000, DateTime.now(), title: 'Shop');
      });
      await open(tester, DebtDetailSheet(id));
      expect(find.text('Costs EGP 200 more than cash (20%)'), findsOneWidget);
      await tap(tester, find.text('Use a transaction you already added'));
      await tap(tester, find.text('Shop'));
      await tester.runAsync(() async => expect((await debt()).paid, 10000));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Unlink payment'), findsOneWidget);
      await tap(tester, find.text('Pay it off early'));
      expect(find.widgetWithText(TextField, '1100'), findsOneWidget);
      await tap(tester, find.text('Edit'));
      expect(find.text('Edit Laptop'), findsOneWidget);
      expect(find.widgetWithText(TextField, '1000'), findsOneWidget, reason: 'the cash price');
      await close(tester);
    });

    testWidgets("a gam'eya with two shares opens in Arabic", (tester) async {
      useArabic = true;
      late int id;
      await tester.runAsync(() async {
        await planning.addCircle(
            CirclesCompanion.insert(workspaceId: ws, name: 'Work', share: 100000, currency: 'EGP', members: 10, myTurn: 3,
                extraTurns: const Value('7'), startDate: DateTime.now()),
            rates: egp);
        final c = (await circle()).circle;
        id = c.id;
        await planning.moveCircle(c, TxType.circleIn, 400000, account: cash, date: DateTime.now(), rates: egp);
      });
      await open(tester, CircleDetailSheet(id));
      expect(find.text('استلمت \u2067\u20664,000\u2069 ج.م\u2069 من القبض، وباقي \u2067\u20666,000\u2069 ج.م\u2069'), findsOneWidget);
      expect(find.text('عدد أدوارك 2، وهي 3, 7: \u2067\u20662,000\u2069 ج.م\u2069 في الشهر'), findsOneWidget);
      await close(tester);
    });

    testWidgets("a new gam'eya takes more turns", (tester) async {
      await open(tester, const CircleSheet());
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Family');
      await tester.enterText(find.widgetWithText(TextField, 'Monthly share'), '500');
      for (final turn in [9, 3, 7]) {
        await tester.ensureVisible(find.byKey(ValueKey('turn $turn')));
        await tester.pumpAndSettle();
        await tap(tester, find.byKey(ValueKey('turn $turn')));
      }
      expect(find.textContaining('You pay EGP 1,500 a month for 10 months, until '), findsOneWidget);
      expect(find.textContaining('You take EGP 5,000 in '), findsNWidgets(3));
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async => expect((await circle()).turns, [3, 7, 9]));
      await close(tester);
    });

    testWidgets('prices, trades and the asset sheet', (tester) async {
      late Asset ring;
      await tester.runAsync(() async {
        await planning.saveAsset(
            AssetsCompanion.insert(workspaceId: ws, name: '21k ring', kind: AssetKind.gold, quantity: 3, unitPrice: 500000,
                cost: const Value(1000000), currency: 'EGP'),
            now: DateTime(2020));
        ring = (await db.planningDao.watchAssets(ws).first).single;
      });
      await open(tester, const PricesSheet());
      await tester.enterText(find.widgetWithText(TextField, 'Gold, one gram, 24k'), '8000');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '7000'), findsOneWidget);
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async {
        expect((await db.planningDao.watchAssets(ws).first).single.unitPrice, 700000);
        expect(AppSettings(await db.settingsDao.readSettings()).goldPrice, 800000);
      });
      await close(tester);

      await open(tester, AssetSheet(edit: ring));
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '21k')).selected, isTrue);
      await tap(tester, find.text('Record more bought or sold'));
      await tester.enterText(find.widgetWithText(TextField, 'Quantity (grams)'), '2');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '10000'), findsOneWidget);
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async => expect((await db.planningDao.watchAssets(ws).first).single.quantity, 5));
      await close(tester);
    });

    testWidgets('Wealth adds a certificate and turns an account into a flat', (tester) async {
      late Account flat;
      await tester.runAsync(() async => flat = await db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: 'Flat', type: AccountType.bank, currency: 'EGP', openingBalance: const Value(500000000)))));
      await open(tester, const Scaffold(body: AccountsScreen()), page: true);
      await tap(tester, find.text('Add'));
      await tap(tester, find.text('What you own').last);
      await tap(tester, find.text('Bank certificate'));
      await tap(tester, find.text('Choose the bank'));
      await tap(tester, find.text('CIB'));
      expect(find.widgetWithText(TextField, 'CIB certificate'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'CIB 3 years');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Bank'));
      await tap(tester, find.text('NBE'));
      expect(find.widgetWithText(TextField, 'NBE 3 years'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '100000');
      await tester.enterText(find.widgetWithText(TextField, 'Interest % a year'), '18');
      await tester.pumpAndSettle();
      expect(find.textContaining('EGP 1,500 every month'), findsOneWidget);
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async {
        final a = (await db.planningDao.watchAssets(ws).first).single;
        expect((a.name, a.kind, assetValue(a), a.rate, a.payout), ('NBE 3 years', AssetKind.certificate, 10000000, 18, Frequency.monthly));
      });
      await close(tester);

      await open(tester, AccountPage(flat.id), page: true);
      await tap(tester, find.byTooltip('Edit account'));
      await tap(tester, find.text('More options'));
      await tap(tester, find.text('This is something I own, not an account'));
      await tap(tester, find.text('Move'));
      expect(find.byType(AccountPage), findsNothing);
      expect(find.text('open'), findsOneWidget, reason: 'the page below is still there');
      await tester.runAsync(() async {
        expect([for (final a in await db.ledgerDao.watchAccounts(ws).first) a.name], isNot(contains('Flat')));
        expect([for (final a in await db.planningDao.watchAssets(ws).first) (a.name, assetValue(a))], contains(('Flat', 500000000)));
      });
      await close(tester);
    });

    testWidgets('a bill is paid with another amount', (tester) async {
      late RecurringRule r;
      await tester.runAsync(() async {
        await planning.saveRule(RecurringRulesCompanion.insert(
            workspaceId: ws, title: 'Water', type: TxType.expense, amount: 5000, currency: 'EGP', accountId: cash.id,
            frequency: Frequency.quarterly, startDate: DateTime.now(), autoPost: const Value(false)));
        r = (await db.planningDao.watchRules(ws).first).single;
      });
      await open(tester, RuleSheet(r));
      await tester.enterText(find.widgetWithText(TextField, 'Amount this time'), '80');
      await tap(tester, find.text('Paid now'));
      await tester.runAsync(() async => expect((await txns()).single.amount, 8000));
      await close(tester);
    });

    testWidgets('the calendar marks days and lists the one tapped', (tester) async {
      final semantics = tester.ensureSemantics();
      final now = DateTime.now();
      await tester.runAsync(() => planning.saveRule(RecurringRulesCompanion.insert(
          workspaceId: ws, title: 'Rent', type: TxType.expense, amount: 5000, currency: 'EGP', accountId: cash.id,
          frequency: Frequency.monthly, startDate: DateTime(now.year, now.month + 1, 12), autoPost: const Value(false))));
      await open(tester, const BillsCalendarPage(), page: true);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      final day = find.bySemanticsLabel(RegExp(r' 12, To pay$'));
      expect(day, findsOneWidget);
      expect(tester.getSize(day).width, greaterThanOrEqualTo(48));
      await tester.tap(day);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Whole month'), 100, scrollable: find.byType(Scrollable).first);
      expect(find.text('Rent'), findsOneWidget);
      // Another day has nothing. A tap on it again brings the month back.
      final other = find.bySemanticsLabel(RegExp(r' 13$'));
      for (final (hint, rent) in [(findsOneWidget, findsNothing), (findsNothing, findsOneWidget)]) {
        await tester.ensureVisible(other);
        await tester.pumpAndSettle();
        await tester.tap(other);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(find.text('Nothing on this day.'), hint);
        expect(find.text('Rent'), rent);
      }
      semantics.dispose();
      await close(tester);
    });

    testWidgets('a bill that is paid leaves the total and is listed as paid', (tester) async {
      final now = DateTime.now();
      await tester.runAsync(() => planning.saveRule(RecurringRulesCompanion.insert(
          workspaceId: ws, title: 'Rent', type: TxType.expense, amount: 5000, currency: 'EGP', accountId: cash.id,
          frequency: Frequency.monthly, startDate: DateTime(now.year, now.month, now.day), autoPost: const Value(false))));
      await open(tester, const BillsCalendarPage(), page: true);
      expect(find.textContaining('1 payment · '), findsOneWidget);
      await tester.runAsync(() async {
        await planning.payOccurrence((await db.select(db.recurringRules).get()).single, 0, egp, date: now);
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('1 payment · '), findsNothing);
      await tester.scrollUntilVisible(find.text('Paid and received'), 100, scrollable: find.byType(Scrollable).first);
      expect(find.text('Rent'), findsWidgets);
      await close(tester);
    });
  });
}
