import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/screens/transactions_screen.dart';
import 'package:mint/widgets/charts.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/home_card.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/accounts_screen.dart';
import 'package:mint/screens/budgets_screen.dart';
import 'package:mint/screens/home_cards.dart';
import 'package:mint/screens/home_shell.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/screens/settings_screen.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/fields.dart';
import 'package:mint/widgets/theme.dart';
import 'package:mint/widgets/txn_tile.dart';

import 'helpers.dart';

class _Unlocked extends LockNotifier {
  @override
  AppLock build() => const AppLock(LockStatus.unlocked);
}

class _Today extends TodayNotifier {
  @override
  DateTime build() => _day;
}

final _day = DateTime(2027, 3, 10);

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

  Future<int> add(int amount, {TxType type = TxType.expense, String title = 'x', String? category, Account? account, Account? to, String currency = 'EGP', DateTime? date}) =>
      ledger.saveTxn(
          workspaceId: ws, type: type, amount: amount, currency: currency, account: account ?? cash, toAccount: to, title: title,
          date: date ?? DateTime(2027, 3, 5), categoryId: cats[category], rates: egp);
  Future<Account> bank({String currency = 'EGP', bool excluded = false, int opening = 0}) async =>
      db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: 'CIB', type: AccountType.bank, currency: currency, openingBalance: Value(opening),
          excluded: Value(excluded))));
  Future<List<Budget>> budgets() => db.planningDao.watchBudgets(ws).first;

  Future<void> start(WidgetTester tester, {Widget home = const HomeShell(), double scale = 1, Size size = const Size(400, 2400)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        lockProvider.overrideWith(_Unlocked.new),
        todayProvider.overrideWith(_Today.new),
      ],
      child: MaterialApp(
          theme: mintTheme(Brightness.light),
          locale: Locale(useArabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: home),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> end(WidgetTester tester) => tester.pumpWidget(const SizedBox());
  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, String name) =>
      tap(tester, find.descendant(of: find.byType(MintNavBar), matching: find.text(name.tr())));
  List<String> sections(WidgetTester tester) => [for (final s in tester.widgetList<Section>(find.byType(Section))) s.title];
  Finder inSection(String title, Finder f) =>
      find.descendant(of: find.byWidgetPredicate((w) => w is Section && w.title == title), matching: f);

  testWidgets('zakat and a warranty near their dates are told at the top', (tester) async {
    Future<void> warranty(String name, int days) => db.planningDao.saveWarranty(
        WarrantiesCompanion.insert(workspaceId: ws, name: name, bought: DateTime(2026, 3, 1), expires: DateUtils.addDaysToDate(_day, days)), null);
    Finder told(String text) => find.descendant(of: find.byType(Notice), matching: find.textContaining(text));
    await tester.runAsync(() async {
      await add(1000000, type: TxType.income, title: 'Pay');
      await warranty('Fridge', 5);
      await warranty('Oven', 20);
      await db.settingsDao.put('goldPrice', '10000');
      await db.settingsDao.put('zakatDue', DateUtils.addDaysToDate(_day, 31).toIso8601String());
    });
    await start(tester);
    expect(told('Fridge warranty ends · In 5 days'), findsOneWidget);
    expect(told('Oven'), findsNothing);
    expect(told('Zakat'), findsNothing);

    await tester.runAsync(() => db.settingsDao.put('zakatDue', DateUtils.addDaysToDate(_day, -2).toIso8601String()));
    await tester.pumpAndSettle();
    expect(told('Zakat · EGP 250 · 2 days late'), findsOneWidget);
    await tap(tester, told('Zakat'));
    expect(find.text('Record a payment'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.runAsync(() => db.settingsDao.put('goldPrice', '600000'));
    await tester.pumpAndSettle();
    expect(told('Zakat'), findsNothing, reason: 'below nisab');
    await end(tester);
  });

  group('dial', () {
    testWidgets('is there without a budget, changes with a swipe, and stays as it was left', (tester) async {
      await tester.runAsync(() async {
        await add(100000, type: TxType.income, title: 'Pay', date: DateTime(2027, 3, 1));
        await add(25000, category: 'food');
      });
      await start(tester);
      expect(find.text('Left from your income'), findsOneWidget);
      expect(find.text('EGP 750'), findsWidgets);
      expect(find.text('25% spent'), findsOneWidget);
      await tap(tester, find.byTooltip('Next view'));
      expect(find.textContaining('After one whole month'), findsOneWidget);
      await tester.fling(find.byType(MintDial), const Offset(-200, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.textContaining('After two weeks'), findsOneWidget);
      await tester.fling(find.byType(MintDial), const Offset(-200, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text('Eating out 100%'), findsOneWidget);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));

      // The colour itself opens what it stands for.
      await tester.tapAt(tester.getTopLeft(find.byType(MintDial)) + Offset((tester.getSize(find.byType(MintDial)).width) / 2, 18));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionsScreen), findsOneWidget);
      await tap(tester, find.byType(BackButton));
      await end(tester);
      await start(tester);
      expect(find.text('Eating out 100%'), findsOneWidget);
      await end(tester);
    });

    testWidgets('fits large text, in Arabic', (tester) async {
      useArabic = true;
      await tester.runAsync(() => add(25000, category: 'food', date: DateTime(2027, 1, 2)));
      await start(tester, scale: 2, size: const Size(320, 2400));
      for (var i = 0; i < 3; i++) {
        await tap(tester, find.byTooltip('العرض التالي'));
        expect(tester.takeException(), isNull);
      }
      await end(tester);
    });
  });

  group('cards', () {
    test('are read in order, once each, without names Mint does not know', () {
      List<HomeCard> cards(String s) => AppSettings({'homeCards': s}).homeCards;
      expect(AppSettings(const {}).homeCards, HomeCard.usual);
      expect(cards('goals,nope,accounts,goals'), [HomeCard.goals, HomeCard.accounts]);
      expect(cards(''), isEmpty);
    });

    testWidgets('Home is as it was until it is changed', (tester) async {
      await tester.runAsync(() => db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
          workspaceId: ws, title: 'Rent', type: TxType.expense, amount: 100, currency: 'EGP', accountId: cash.id,
          frequency: Frequency.monthly, startDate: DateTime(2027, 3, 20))));
      await start(tester);
      expect(sections(tester), ['Accounts', 'Recent transactions', 'Coming up', 'Spending in March']);
      expect(find.text('All accounts'), findsNothing);
      await tap(tester, find.text('Cash').first);
      expect(find.byType(AccountPage), findsOneWidget);
      await end(tester);
    });

    for (final add in [true, false]) {
      testWidgets('suggest a payment that repeats: ${add ? 'added' : 'turned down'}', (tester) async {
        await tester.runAsync(() => LedgerRepository(db).saveTxn(
            workspaceId: ws, type: TxType.expense, amount: 42900, currency: 'EGP', account: cash, title: 'Orange Egypt',
            date: DateTime(2027, 3, 2), rates: egp));
        await start(tester);
        expect(inSection('Coming up', find.text('Orange Egypt')), findsOneWidget);
        await tap(tester, add ? find.text('Add to subscriptions') : find.byTooltip('Do not suggest Orange Egypt'));
        expect(find.text('Add to subscriptions'), findsNothing);
        final rules = (await tester.runAsync(() => db.select(db.recurringRules).get()))!;
        expect([for (final r in rules) (r.title, r.isSubscription, r.autoPost)], [if (add) ('Orange Egypt', true, false)]);
        expect(sections(tester).contains('Coming up'), add);
        await end(tester);
      });
    }

    testWidgets('link a repeat to a bill with another name', (tester) async {
      Future<int> bill(String title, String currency) => db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
          workspaceId: ws, title: title, type: TxType.expense, amount: 42900, currency: currency, accountId: cash.id,
          frequency: Frequency.monthly, startDate: DateTime(2027, 4, 2)));
      final mobile = (await tester.runAsync(() async {
        await add(42900, title: 'Orange Egypt', date: DateTime(2027, 3, 2));
        await bill('Dollars', 'USD');
        return bill('My mobile', 'EGP');
      }))!;
      await start(tester);
      await tab(tester, 'Plan');
      await tap(tester, find.text('Repeats'));
      await tap(tester, find.text('Link to one I already have'));
      expect(find.text('Dollars').hitTestable(), findsNothing);
      await tap(tester, find.text('My mobile').last);
      expect(find.text('Which one is Orange Egypt?'), findsNothing);
      expect(sections(tester), isNot(contains('Looks recurring')));
      expect((await tester.runAsync(() => db.select(db.transactions).get()))!.single.recurringId, mobile);
      await end(tester);
    });

    testWidgets('show accounts in the order the user gives them', (tester) async {
      await tester.runAsync(bank);
      await start(tester);
      double left(String name) => tester.getTopLeft(inSection('Accounts', find.text(name)).first).dx;
      expect(left('Cash'), lessThan(left('CIB')));
      await tap(tester, find.text('Arrange'));
      await tap(tester, find.byTooltip('Move CIB up'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(left('CIB'), lessThan(left('Cash')));
      await end(tester);
    });

    testWidgets('of what is coming up are chosen by type in Plan', (tester) async {
      await tester.runAsync(() async {
        for (final (title, type, subscription) in [
          ('Salary', TxType.income, false), ('Netflix', TxType.expense, true), ('Rent', TxType.expense, false), //
        ]) {
          await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
              workspaceId: ws, title: title, type: type, amount: 10000, currency: 'EGP', accountId: cash.id,
              frequency: Frequency.yearly, startDate: DateTime(2027, 3, 20), isSubscription: Value(subscription)));
        }
      });
      await start(tester);
      await tab(tester, 'Plan');
      List<String> shown() => [for (final t in ['Salary', 'Netflix', 'Rent']) if (inSection('Coming up', find.text(t)).evaluate().isNotEmpty) t];
      expect(shown(), hasLength(3));
      expect(find.widgetWithText(ChoiceChip, 'Cards'), findsNothing, reason: 'there is none');
      for (final (chip, wanted) in [('Income', 'Salary'), ('Subscriptions', 'Netflix'), ('Bills', 'Rent')]) {
        await tap(tester, find.widgetWithText(ChoiceChip, chip));
        expect(shown(), [wanted]);
      }
      await tap(tester, find.widgetWithText(ChoiceChip, 'Everything'));
      expect(shown(), hasLength(3));
      await end(tester);
    });

    for (final arabic in [false, true]) {
      testWidgets('Wealth tells what is had and what is owed${arabic ? ' in Arabic, large, on a small phone' : ''}', (tester) async {
        useArabic = arabic;
        await tester.runAsync(() async {
          if (arabic) await db.settingsDao.put('language', 'ar');
          await bank(opening: 100000);
          final visa = await db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
              workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', creditLimit: const Value(500000))));
          await add(30000, account: visa);
          for (final (direction, amount) in [(DebtDirection.owedByMe, 20000), (DebtDirection.owedToMe, 5000)]) {
            await db.into(db.debts).insert(DebtsCompanion.insert(
                workspaceId: ws, title: direction.name, direction: direction, principal: amount, currency: 'EGP'));
          }
        });
        await start(tester, scale: arabic ? 2 : 1, size: arabic ? const Size(320, 2400) : const Size(400, 2400));
        await tab(tester, 'Wealth');
        final worth = ProviderScope.containerOf(tester.element(find.byType(HomeShell))).read(netWorthProvider);
        int sum(Map<WorthLine, int> m) => m.values.fold(0, (a, b) => a + b);
        expect((sum(worth.has), sum(worth.owes), worth.total), (105000, 50000, 55000));
        expect(find.text('Assets'.tr()), findsOneWidget);
        expect(inSection('What you owe'.tr(), find.text('Credit cards'.tr())), findsOneWidget);
        await tap(tester, find.text('Choose what counts'.tr()));
        await tap(tester, find.widgetWithText(SwitchListTile, 'Loans & debts'.tr()));
        final less = ProviderScope.containerOf(tester.element(find.byType(HomeShell))).read(netWorthProvider);
        expect((sum(less.has), sum(less.owes), less.total), (100000, 30000, 70000));
        await end(tester);
      });
    }

    testWidgets('are hidden, moved and put back', (tester) async {
      await start(tester);
      Future<void> saved(List<HomeCard> cards) => tester.runAsync(
          () async => expect(AppSettings(await db.settingsDao.readSettings()).homeCards, cards));
      await tap(tester, find.text('Edit Home'));
      final semantics = tester.ensureSemantics();
      expect(tester.getSemantics(find.byType(Switch).first), isSemantics(label: 'Accounts', isToggled: true, hasTapAction: true));
      semantics.dispose();
      await tap(tester, find.byType(Switch).first);
      await tap(tester, find.byTooltip('Move Spending this month up'));
      await saved([HomeCard.recent, HomeCard.spending, HomeCard.upcoming]);
      await tap(tester, find.byType(Switch).at(4)); // Budgets, first of those that were off.
      final drag = await tester.startGesture(tester.getCenter(find.text('Budgets')));
      await tester.pump(const Duration(seconds: 1));
      await drag.moveBy(const Offset(0, -500));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      await saved([HomeCard.budgets, HomeCard.recent, HomeCard.spending, HomeCard.upcoming]);
      await tap(tester, find.byType(BackButton));
      expect(sections(tester), ['Budgets', 'Recent transactions', 'Spending in March']);
      await tap(tester, find.text('Edit Home'));
      await tap(tester, find.text('Back to the usual'));
      await saved(HomeCard.usual);
      await end(tester);
    });

    Future<void> showExtras() =>
        db.settingsDao.put('homeCards', [for (final c in HomeCard.values) if (!HomeCard.usual.contains(c)) c.name].join(','));

    testWidgets('that are new say what to do when empty, and open their tab', (tester) async {
      await tester.runAsync(showExtras);
      await start(tester);
      expect(find.byType(ExtraCard), findsNWidgets(6));
      expect(find.byType(EmptyHint), findsNWidgets(7)); // The shortcuts too.
      await tap(tester, inSection('What you own', find.text('Wealth')));
      expect(find.byType(AccountsScreen), findsOneWidget);
      await end(tester);
    });

    testWidgets('that are new add things up', (tester) async {
      await tester.runAsync(() async {
        await showExtras();
        await add(100000, type: TxType.income);
        await add(40000, category: 'food');
        await db.planningDao.setBudget(ws, cats['food'], 50000, 80);
        await db.into(db.templates).insert(TemplatesCompanion.insert(workspaceId: ws, title: 'Coffee', type: TxType.expense, amount: 100, currency: 'EGP'));
        await db.into(db.goals).insert(GoalsCompanion.insert(workspaceId: ws, name: 'Trip', target: 1000, currency: 'EGP'));
        for (final (title, type, amount, frequency, sub, start) in [
          ('Netflix', TxType.expense, 10000, Frequency.yearly, true, DateTime(2027, 9)),
          ('Pay', TxType.income, 90000, Frequency.monthly, false, DateTime(2027, 3, 25)),
        ]) {
          await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
              workspaceId: ws, title: title, type: type, amount: amount, currency: 'EGP', accountId: cash.id,
              frequency: frequency, startDate: start, isSubscription: Value(sub)));
        }
        // Money that comes sooner, but is not income.
        await db.into(db.debts).insert(DebtsCompanion.insert(
            workspaceId: ws, title: 'Ahmed', direction: DebtDirection.owedToMe, principal: 500, currency: 'EGP',
            firstDue: Value(DateTime(2027, 3, 12))));
        await db.into(db.assets).insert(AssetsCompanion.insert(
            workspaceId: ws, name: 'Flat', kind: AssetKind.property, quantity: 1, unitPrice: 7000000, currency: 'EGP'));
      });
      await start(tester);
      expect(find.byType(EmptyHint), findsNothing);
      void has(String section, List<String> texts) {
        for (final t in texts) {
          expect(inSection(section, find.text(t)), findsOneWidget, reason: '$section: $t');
        }
      }

      has('Budgets', ['Eating out', 'EGP 100 left of EGP 500, 80% used']);
      has('Goals', ['Trip', '0%']);
      has('Subscriptions', ['EGP 8.33', 'EGP 100']);
      has('This month at a glance', ['EGP 40', 'EGP 600', 'You saved 60% of your income.']);
      has('Next income', ['Pay', '${shortDate(DateTime(2027, 3, 25))} · 15 days left', 'EGP 900']);
      has('What you own', ['EGP 0', 'EGP 70,000']);
      await tap(tester, inSection('Next income', find.text('Pay')));
      expect(find.text('Your income'), findsOneWidget);
      await end(tester);
    });
  });

  group('one account', () {
    testWidgets('fills the header, the list and the spending', (tester) async {
      late Account cib;
      await tester.runAsync(() async {
        cib = await bank(excluded: true, opening: 100000);
        await add(30000, title: 'Shoes', category: 'shopping', account: cib);
        final back = await add(10000, type: TxType.income, title: 'Money back', account: cib);
        final shoes = (await db.ledgerDao.watchTransactions(ws).first).firstWhere((t) => t.title == 'Shoes');
        await db.into(db.refunds).insert(RefundsCompanion.insert(refundId: back, expenseId: shoes.id, amount: 10000));
        await add(5000, title: 'Lunch', category: 'food');
        await add(1000, type: TxType.transfer, to: cib);
        await add(7000, title: 'Old', account: cib, date: DateTime(2027, 2, 5));
      });
      await start(tester);
      expect(find.text('Not in totals'), findsOneWidget);
      expect(inSection('Recent transactions', find.byType(TxnTile)), findsNWidgets(5));
      final semantics = tester.ensureSemantics();
      await tap(tester, inSection('Accounts', find.text('CIB')));
      expect(tester.getSemantics(inSection('Accounts', find.text('CIB'))), isSemantics(isSelected: true, isButton: true));
      expect(tester.getSemantics(inSection('Accounts', find.text('All accounts'))), isSemantics(isSelected: false));
      semantics.dispose();
      expect(find.text('Open account'), findsOneWidget);
      expect(find.text('EGP 740'), findsNWidgets(2)); // 1000 - 300 + 100 + 10 - 70, in the header and the strip.
      expect(find.text('EGP 0'), findsOneWidget); // The money back is not income.
      expect(find.text('EGP 200'), findsNWidgets(2)); // Header and card.
      expect(inSection('Recent transactions', find.byType(TxnTile)), findsNWidgets(4));
      expect(inSection('Recent transactions', find.text('Lunch')), findsNothing);
      expect(inSection('Spending in March', find.text('Shopping')), findsOneWidget);
      expect(inSection('Spending in March', find.text('Eating out')), findsNothing);
      await tap(tester, inSection('Accounts', find.text('CIB')));
      expect(find.byType(AccountPage), findsOneWidget);
      await tap(tester, find.byType(BackButton));

      // Archived somewhere else.
      await tester.runAsync(() => (db.update(db.accounts)..where((a) => a.id.equals(cib.id)))
          .write(const AccountsCompanion(archived: Value(true))));
      await tester.pumpAndSettle();
      expect(find.text('Open account'), findsNothing);
      expect(find.text('Money you can use'), findsOneWidget);
      await end(tester);
    });

    testWidgets('counts in its own currency, or in the main one when mixed', (tester) async {
      await tester.runAsync(() async {
        await db.settingsDao.setRate('USD', 50);
        await add(200, account: await bank(currency: 'USD'), currency: 'USD');
      });
      await start(tester);
      await tap(tester, inSection('Accounts', find.text('CIB')));
      expect(find.text('USD 2'), findsNWidgets(2));
      await tester.runAsync(() async {
        final cib = (await db.ledgerDao.watchAccounts(ws).first).firstWhere((a) => a.name == 'CIB');
        await add(5000, account: cib);
      });
      await tester.pumpAndSettle();
      expect(find.text('EGP 150'), findsNWidgets(2));
      await tap(tester, find.text('All accounts'));
      expect(find.text('Open account'), findsNothing);
      await end(tester);
    });
  });

  group('budgets', () {
    testWidgets('for one month stand in for the usual one, both ways, when months start on the 25th', (tester) async {
      await tester.runAsync(() async {
        await db.settingsDao.put('monthStartDay', '25');
        await db.planningDao.setBudget(ws, null, 100000, 80);
      });
      await start(tester, home: const Scaffold(body: BudgetsScreen()));
      await tap(tester, find.text('Budgets'));
      Future<void> save(String amount, {String? scope}) async {
        await tap(tester, find.text('Whole month').first);
        await tester.enterText(find.widgetWithText(TextField, 'Monthly limit'), amount);
        if (scope != null) await tap(tester, find.text(scope));
        await tap(tester, find.text('Save'));
        expect(find.byType(FormSheet), findsNothing);
      }

      Future<void> stored(List<(int, DateTime?)> all) => tester.runAsync(
          () async => expect({for (final b in await budgets()) (b.amount, b.month)}, all.toSet()));

      final month = DateTime(2027, 2, 25);
      await save('2000', scope: 'Only February');
      await stored([(100000, null), (200000, month)]);
      expect(find.textContaining('Only this month · EGP 2,000 left'), findsOneWidget);
      await save('3000'); // Edits the one for this month.
      await stored([(100000, null), (300000, month)]);
      await tap(tester, find.byTooltip('Previous month'));
      expect(find.textContaining('EGP 1,000 left'), findsOneWidget);
      await tap(tester, find.byTooltip('Next month'));

      await tap(tester, find.text('Whole month').first);
      await tap(tester, find.byTooltip('Delete'));
      expect(find.text('The usual limit, if there is one, is back for this month.'), findsOneWidget);
      await tap(tester, find.text('Delete'));
      await stored([(100000, null)]);
      expect(find.textContaining('EGP 1,000 left'), findsOneWidget);

      // Saved on another day of the month, before its start moved.
      await tester.runAsync(() => db.planningDao.setBudget(ws, null, 5000, 80, month: DateTime(2027, 3)));
      await tester.pumpAndSettle();
      await save('4000', scope: 'Every month');
      await stored([(400000, null)]);
      await end(tester);
    });

    testWidgets('warn when they do not fit, and show what has none', (tester) async {
      await tester.runAsync(() async {
        await db.planningDao.setBudget(ws, null, 100000, 80);
        await db.planningDao.setBudget(ws, cats['food'], 70000, 80);
        await db.planningDao.saveBudgetGroup(ws, 'Eating', {cats['food']!, cats['coffee']!}, 60000, 80);
        await db.planningDao.setBudget(ws, cats['fun'], 50000, 80);
        await add(1200, category: 'transport');
      });
      await start(tester, home: const Scaffold(body: BudgetsScreen()));
      await tap(tester, find.text('Budgets'));
      expect(find.text('The other budgets add up to EGP 200 more than the whole month allows.'), findsOneWidget);
      final row = find.text('Show categories without a budget');
      final semantics = tester.ensureSemantics();
      expect(tester.getSemantics(row), isSemantics(isExpanded: false, hasTapAction: true));
      semantics.dispose();
      expect(find.text('Set'), findsNothing);
      await tap(tester, row);
      expect(find.text('Set'), findsNWidgets(cats.length - 3)); // Not food, coffee and fun.
      expect(find.text('EGP 12 spent'), findsOneWidget);
      await tap(tester, find.text('Set').first); // The most spent comes first.
      await tester.enterText(find.widgetWithText(TextField, 'Monthly limit'), '100');
      await tap(tester, find.text('Save'));
      await tester.runAsync(() async => expect((await budgets()).last.categoryId, cats['transport']));
      await end(tester);
    });

    test('add up without counting a category twice', () async {
      expect(allocated(const [], const {}), 0);
      await db.planningDao.setBudget(ws, null, 1, 80);
      await db.planningDao.setBudget(ws, cats['food'], 300, 80);
      await db.planningDao.setBudget(ws, cats['fun'], 50, 80);
      await db.planningDao.saveBudgetGroup(ws, 'A', {cats['food']!, cats['coffee']!}, 400, 80);
      await db.planningDao.saveBudgetGroup(ws, 'B', {cats['food']!}, 100, 80);
      final period = Period.containing(_day, 1);
      expect(allocated(budgetStatuses(budgetsFor(await budgets(), period), Summary(const [], egp)), await db.planningDao.watchBudgetGroups().first), 550);
    });
  });

  group('category groups', () {
    testWidgets('add up their categories and open', (tester) async {
      await tester.runAsync(() async {
        await add(3000, category: 'food');
        await add(1000, category: 'coffee');
        await add(4000, category: 'transport');
        await add(2000);
      });
      await start(tester);
      expect(inSection('Spending in March', find.text('40.0%')), findsOneWidget);
      await tap(tester, find.text('Groups'));
      expect(find.text('Food & drinks'), findsNWidgets(2));
      expect(inSection('Spending in March', find.text('40.0%')), findsNWidgets(4)); // Two groups, ring and row.
      expect(inSection('Spending in March', find.text('Eating out')), findsNothing);
      await tap(tester, find.widgetWithText(ListTile, 'Food & drinks'));
      expect(inSection('Spending in March', find.text('Eating out')), findsOneWidget);
      expect(inSection('Spending in March', find.text('30.0%')), findsOneWidget);
      await tap(tester, find.widgetWithText(ListTile, 'Other'));
      expect(find.text('No category'), findsOneWidget);
      await tab(tester, 'Insights');
      await tap(tester, find.text('Groups'));
      expect(find.widgetWithText(ListTile, 'Food & drinks'), findsOneWidget);
      await end(tester);
    });

    testWidgets('are chosen or typed in Settings, and order the chips', (tester) async {
      await start(tester, home: const CategoriesScreen());
      Future<void> choose(String category, String from, String group, {String? typed}) async {
        await tap(tester, find.text(category));
        await tap(tester, find.text(from));
        await tap(tester, find.text(group).last);
        if (typed != null) await tester.enterText(find.widgetWithText(TextField, 'Name of the group'), typed);
        await tap(tester, find.text('Save'));
        expect(find.byType(FormSheet), findsNothing);
      }

      await choose('Coffee', 'Food & drinks', 'New group', typed: 'Small things');
      await choose('Eating out', 'Food & drinks', 'Small things');
      await choose('Groceries', 'Food & drinks', 'New group', typed: 'home & bills');
      await tester.runAsync(() async {
        final group = {for (final c in await db.ledgerDao.watchCategories(ws).first) (c.icon, c.isIncome): c.groupName};
        expect((group[('coffee', false)], group[('food', false)], group[('groceries', false)], group[('home', false)]),
            ('Small things', 'Small things', 'Home & bills', null));
      });
      await tap(tester, find.text('Salary'));
      expect(find.text('Group'), findsNothing);
      await end(tester);

      await start(tester, home: const Scaffold(body: SingleChildScrollView(child: QuickEntrySheet())));
      await tap(tester, find.text('Category'));
      double y(String text) => tester.getTopLeft(find.text(text).last).dy;
      expect(y('Small things'), greaterThan(y('Shopping & fun')));
      expect(y('Coffee'), greaterThan(y('Small things')));
      await tap(tester, find.text('Coffee').last);
      expect(find.byType(CategorySheet), findsNothing);
      expect(find.text('Coffee'), findsOneWidget);
      await tap(tester, find.byTooltip('Clear'));
      expect(find.text('Coffee'), findsNothing);
      await end(tester);
    });

    testWidgets('are searched, and a new one is made and chosen at once', (tester) async {
      await start(tester, home: const Scaffold(body: SingleChildScrollView(child: QuickEntrySheet())));
      await tap(tester, find.text('Category'));
      await tester.enterText(find.widgetWithText(TextField, 'Search categories'), 'coff');
      await tester.pumpAndSettle();
      expect(find.text('Coffee'), findsOneWidget);
      expect(find.text('Transport'), findsNothing);
      await tap(tester, find.text('New category'));
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Padel');
      await tap(tester, find.text('Save').last);
      expect(find.byType(CategorySheet), findsNothing);
      expect(find.text('Padel'), findsOneWidget);
      await end(tester);
    });

    testWidgets('have no names when there are few categories', (tester) async {
      late List<Category> all;
      await tester.runAsync(() async => all = await db.ledgerDao.watchCategories(ws).first);
      await start(tester,
          home: Scaffold(body: CategorySheet(all.reversed.take(9).toList())));
      expect(find.byType(Text), findsNWidgets(19)); // The title, then a picture and a name each.
      await end(tester);
    });
  });

  for (final arabic in [false, true]) {
    testWidgets('fits a small phone at twice the text size${arabic ? ' in Arabic' : ''}', (tester) async {
      useArabic = arabic;
      await tester.runAsync(() async {
        await db.settingsDao.put('language', arabic ? 'ar' : 'en');
        await db.settingsDao.put('homeCards', HomeCard.values.map((c) => c.name).join(','));
        await bank(excluded: true, opening: 123456789);
        await add(98765432, type: TxType.income);
        await db.into(db.templates).insert(TemplatesCompanion.insert(workspaceId: ws, title: '', type: TxType.expense, amount: 98765432, currency: 'EGP'));
        await add(12345678, category: 'food');
        await db.planningDao.setBudget(ws, null, 10000000, 80);
        await db.planningDao.setBudget(ws, cats['food'], 12000000, 80, month: DateTime(2027, 3));
        await db.into(db.goals).insert(GoalsCompanion.insert(workspaceId: ws, name: 'Trip', target: 10000000, currency: 'EGP'));
        await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
            workspaceId: ws, title: 'Pay', type: TxType.income, amount: 98765432, currency: 'EGP', accountId: cash.id,
            frequency: Frequency.monthly, startDate: DateTime(2027, 3, 25)));
      });
      await start(tester, scale: 2, size: const Size(360, 640));

      Future<void> scrollThrough() async {
        final position = tester.state<ScrollableState>(find.byType(Scrollable).hitTestable().first).position;
        position.jumpTo(0);
        await tester.pumpAndSettle();
        while (position.pixels < position.maxScrollExtent) {
          position.jumpTo((position.pixels + 300).clamp(0, position.maxScrollExtent));
          await tester.pumpAndSettle();
          if (!arabic) continue;
          for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
            final text = t.text.toPlainText().replaceAll(RegExp('EGP|CIB|Trip|Pay|Mint|x|\\d[KM]'), '');
            expect(text, isNot(contains(RegExp('[A-Za-z]{2}'))));
          }
        }
      }

      await scrollThrough();
      await tap(tester, find.text('Groups'.tr()));
      await tap(tester, find.widgetWithText(ListTile, 'Food & drinks'.tr()));
      await scrollThrough();
      await tap(tester, find.text('CIB').first);
      await scrollThrough();
      await tap(tester, find.text('Edit Home'.tr()));
      await scrollThrough();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tab(tester, 'Insights');
      await tap(tester, find.text('Budgets'.tr()).hitTestable().last);
      await tester.scrollUntilVisible(find.text('Show categories without a budget'.tr()), 200, scrollable: find.byType(Scrollable).first);
      await tap(tester, find.text('Show categories without a budget'.tr()));
      await scrollThrough();
      await end(tester);
    });
  }
}
