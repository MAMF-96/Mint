import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/ar.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/payoff.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/accounts_screen.dart';
import 'package:mint/screens/payoff_screen.dart';
import 'package:mint/screens/plan_screen.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

void main() {
  PayoffDebt plan(String name, int each, int count) => PayoffDebt(
      name: name, owed: each * count, asks: {for (var i = 0; i < count; i++) i: each}, freed: each);

  // Any account will do: it only says that this is a card.
  PayoffDebt cardOf(Account a, int owed, {double rate = 0, int min = 10}) =>
      PayoffDebt(name: 'Visa', owed: owed, rate: rate, minPercent: min, floor: 100, card: a);

  late MintDatabase db;
  late PlanningRepository planning;
  late int ws;
  late Account cash;
  final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);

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

  Future<Account> addCard(int opening, {double? rate, int? min, String currency = 'EGP'}) async =>
      db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: 'Visa', type: AccountType.card, currency: currency, openingBalance: Value(opening),
          creditLimit: const Value(1000000), rate: Value(rate), minPercent: Value(min))));
  Future<void> addDebt(String title, int principal, int count, DateTime? first,
          {String currency = 'EGP', String schedule = '', int? cardId, bool inBalance = false,
          DebtDirection direction = DebtDirection.owedByMe}) =>
      planning.addDebt(
          DebtsCompanion.insert(
              workspaceId: ws, title: title, direction: direction, principal: principal, currency: currency,
              isInstallment: Value(count > 1), installments: Value(count), firstDue: Value(first),
              schedule: Value(schedule), cardId: Value(cardId)),
          inBalance: inBalance, date: now, rates: egp);
  Future<({List<PayoffDebt> debts, Set<String> missing})> owed([DateTime? day]) async {
    final linked = await db.planningDao.watchDebtTransactions(ws).first;
    return payoffDebts(
        debts: [for (final d in await db.planningDao.watchDebts(ws).first) DebtStatus(d, linked)],
        accounts: await db.ledgerDao.watchAccounts(ws).first,
        balances: await db.ledgerDao.watchBalances(ws).first,
        rates: egp,
        today: day ?? today);
  }

  group('the plan', () {
    Map<String, int> byName(Map<PayoffDebt, int> m) => {for (final e in m.entries) e.key.name: e.value};

    test('without extra each plan follows its own dates', () {
      final p = Payoff([plan('A', 1000, 3), plan('B', 2000, 6)]);
      expect(byName(p.ends), {'A': 2, 'B': 5});
      expect(byName(p.now), {'A': 1000, 'B': 2000});
      expect((p.end, p.interest), (5, 0));
    });

    test('two plans and a card, smallest first, worked out by hand', () {
      // Extra 1000. Left after paying, with 1% interest on the card:
      // month 0: A 1000, card 4500 + 45, B 10000
      // month 1: A 0, card 4545 - 455 - 1000 = 3090 + 31, B 8000
      // month 2: A frees 1000: card 3121 - 313 - 2000 = 808 + 8, B 6000
      // month 3: card 816 - 100 - 716 = 0, B 4000 - 1284 = 2716
      // month 4: B 2716 - 2000 - 716 = 0
      final debts = [plan('B', 2000, 6), cardOf(cash, 5000, rate: 12), plan('A', 1000, 3)];
      final p = Payoff(debts, extra: 1000);
      expect([for (final d in p.debts) d.name], ['A', 'Visa', 'B']);
      expect(byName(p.now), {'A': 2000, 'Visa': 500, 'B': 2000});
      expect(byName(p.ends), {'A': 1, 'Visa': 3, 'B': 4});
      expect((p.end, p.interest), (4, 45 + 31 + 8));

      final byRate = Payoff(debts, extra: 1000, order: PayoffOrder.interest);
      expect([for (final d in byRate.debts) d.name], ['Visa', 'A', 'B']);
      expect(byName(byRate.now), {'A': 1000, 'Visa': 1500, 'B': 2000});
      expect(byRate.interest, lessThan(p.interest));
      expect(Payoff(debts).interest, greaterThan(p.interest));
    });

    test('a finished debt leaves its payment to the next', () {
      // A ends in month 0 and leaves 1000 from month 1 on: B pays 2001, then up to 3001 a month.
      final p = Payoff([plan('A', 1000, 1), plan('B', 2000, 3)], extra: 1);
      expect(byName(p.now), {'A': 1000, 'B': 2001});
      expect(p.end, 2);
      expect(Payoff([plan('A', 1000, 1), plan('B', 2000, 5)], extra: 1).end, 3, reason: '2001 + 3 x 3001 is past 10000');
    });

    test('a card whose interest is above its minimum never ends without extra', () {
      final never = Payoff([cardOf(cash, 10000, rate: 100, min: 5)]);
      expect(never.end, isNull);
      expect(never.ends, isEmpty);
      expect(Payoff([cardOf(cash, 10000, rate: 100, min: 5)], extra: 500).end, isNotNull);
    });

    test('nothing owed', () => expect(Payoff(const []).end, 0));
  });

  group('what is owed', () {
    test('late payments are due now, and no dates means no payment', () async {
      await addDebt('Phone', 30000, 3, DateTime(2027, 1, 20));
      await addDebt('Friend', 5000, 1, null);
      await addDebt('Lent', 7000, 1, null, direction: DebtDirection.owedToMe);
      final d = (await db.planningDao.watchDebts(ws).first).firstWhere((d) => d.title == 'Phone');
      await planning.payDebt(d, 4000, account: cash, date: DateTime(2027, 1, 20), rates: egp);
      final (:debts, :missing) = await owed(DateTime(2027, 2, 10));
      expect(missing, isEmpty);
      final phone = debts.firstWhere((d) => d.name == 'Phone'), friend = debts.firstWhere((d) => d.name == 'Friend');
      expect(phone.asks, {0: 16000, 1: 10000});
      expect((debts.length, phone.owed, phone.freed), (2, 26000, 10000));
      expect((friend.isUndated, friend.freed), (true, 0));
      expect(Payoff(debts).end, isNull);
      expect(Payoff(debts, extra: 2500).ends[friend], 1);
    });

    test('a plan that gets smaller leaves no more than its last payment', () async {
      await addDebt('Flat', 100000, 4, DateTime(2027, 1, 5),
          schedule: '2027-01-05:40000,2027-02-05:30000,2027-03-05:20000,2027-04-05:10000');
      expect((await owed(DateTime(2027, 1, 1))).debts.single.freed, 10000);
    });

    test('currencies are converted, and one without a rate is left out', () async {
      await addDebt('Laptop', 10000, 3, today, currency: 'USD');
      await addCard(-1000, currency: 'SAR');
      final (:debts, :missing) = await owed();
      expect(missing, {'SAR'});
      expect((debts.single.owed, debts.single.asks.values.fold(0, (s, v) => s + v)), (500000, 500000));
    });

    test('installments on a card count once, before and after they are charged', () async {
      final card = await addCard(-300000, rate: 24);
      final first = DateTime(today.year, today.month, today.day + 3);
      await addDebt('TV', 300000, 3, first, cardId: card.id, inBalance: true);
      expect([for (final d in (await owed()).debts) (d.name, d.owed)], [('TV', 300000)]);
      await planning.postDue(first, egp);
      expect({for (final d in (await owed(first)).debts) (d.name, d.owed)}, {('TV', 200000), ('Visa', 100000)});
    });

    test('a card has a usual minimum, a floor, and is left out when archived or not owing', () async {
      final a = await addCard(-100000);
      final d = (await owed()).debts.single;
      expect((d.askedIn(0, 400000), d.askedIn(0, 50000), d.rate), (20000, 10000, 0));
      await (db.update(db.accounts)..where((x) => x.id.equals(a.id))).write(const AccountsCompanion(archived: Value(true)));
      await addCard(5000);
      expect((await owed()).debts, isEmpty);
    });
  });

  test('the extra follows the base currency', () async {
    await db.settingsDao.setRate('USD', 50);
    await db.settingsDao.put('payoffExtra', '100000');
    await SettingsRepository(db).changeBaseCurrency(egp, 'USD');
    final s = AppSettings(await db.settingsDao.readSettings());
    expect((s.payoffExtra, s.payoffOrder), (2000, PayoffOrder.smallest));
  });

  group('screen', () {
    Future<void> open(WidgetTester tester, Widget child, {double width = 360, double scale = 1, Brightness look = Brightness.light, bool sheet = false}) async {
      tester.view
        ..physicalSize = Size(width, 2600)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: mintTheme(look),
          locale: Locale(useArabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Consumer(builder: (context, ref, _) {
            for (final p in [accountsProvider, balancesProvider, categoriesProvider, historyProvider]) {
              ref.watch(p);
            }
            ref.watch(debtsProvider);
            if (!ref.watch(settingsReadyProvider).hasValue) return const SizedBox();
            return Scaffold(
                body: TextButton(
                    onPressed: () => sheet
                        ? showSheet<void>(context, child)
                        : Navigator.push(context, MaterialPageRoute<void>(builder: (_) => Scaffold(body: child))),
                    child: const Text('open')));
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

    testWidgets('opens from Plan, and extra money brings the end closer and stays saved', (tester) async {
      await tester.runAsync(() async {
        await addDebt('Phone', 600000, 6, today);
        await addCard(-100000);
      });
      await open(tester, const PlanScreen());
      await tester.tap(find.text('Debts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pay debts sooner'));
      await tester.pumpAndSettle();
      expect(find.text('Free of debt in'), findsOneWidget);
      expect(find.textContaining('5% is used'), findsOneWidget);
      expect(find.textContaining('The interest of Visa is not set'), findsOneWidget);
      expect(find.textContaining('sooner'), findsNWidgets(2), reason: 'the title and the note');
      expect(find.text('EGP 1,100'), findsOneWidget, reason: '1,000 for the phone and 1% of the limit');

      await tester.enterText(find.byType(TextField), '1000');
      await tester.pumpAndSettle();
      expect(find.textContaining('months sooner'), findsOneWidget);
      expect(find.text('EGP 2,100'), findsOneWidget);
      await tester.tap(find.text('Highest interest first'));
      await tester.pumpAndSettle();
      late AppSettings s;
      await tester.runAsync(() async => s = AppSettings(await db.settingsDao.readSettings()));
      expect((s.payoffExtra, s.payoffOrder), (100000, PayoffOrder.interest));

      await tester.tap(find.text('Phone'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await close(tester);
    });

    testWidgets('says plainly that a card never ends, in Arabic on a small dark phone with large text', (tester) async {
      useArabic = true;
      await tester.runAsync(() async {
        await addCard(-900000, rate: 100, min: 5);
        await addDebt('أحمد', 5000, 1, null);
        await db.settingsDao.put('language', 'ar');
      });
      await open(tester, const PayoffScreen(), width: 320, scale: 2, look: Brightness.dark);
      expect(tester.takeException(), isNull);
      expect(find.text(ar['No end in sight yet']!), findsOneWidget);
      expect(find.textContaining('لن ينتهي دين Visa'), findsOneWidget);
      expect(find.textContaining('لا توجد مواعيد سداد لـ أحمد'), findsOneWidget);
      expect(find.text('الأصغر أولًا'), findsOneWidget, reason: 'names chosen by an enum have Arabic');
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await close(tester);
    });

    testWidgets('nothing owed', (tester) async {
      await open(tester, const PayoffScreen());
      expect(find.text('You owe nothing.'), findsOneWidget);
      await close(tester);
    });

    testWidgets('the interest of a card is saved with its account', (tester) async {
      late Account card;
      await tester.runAsync(() async => card = await addCard(-1000));
      await open(tester, AccountSheet(edit: card), sheet: true);
      final field = find.widgetWithText(TextField, 'Yearly interest %');
      await tester.enterText(field, '150');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('The interest is between 0 and 100 percent a year.'), findsOneWidget);
      await tester.enterText(field, '٣٦٫٥');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async => card = await db.ledgerDao.account(card.id));
      expect(card.rate, 36.5);
      await close(tester);
    });
  });
}
