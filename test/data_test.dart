import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/daos/ledger_dao.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/services/backup/backup_service.dart';

import 'helpers.dart';

final day = DateTime(2027, 1, 10);
Matcher breaksRule(String text) =>
    throwsA(isA<RuleException>().having((e) => e.message, 'message', contains(text)));

void main() {
  late MintDatabase db;
  late LedgerRepository ledger;
  late PlanningRepository planning;
  late BackupService backup;
  late int ws;
  late Account cash;

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    planning = PlanningRepository(db, ledger);
    backup = BackupService(db);
    ws = await db.ws();
    cash = await db.cash(ws);
  });
  tearDown(() => db.close());

  Future<int> add(TxType type, int amount,
          {String currency = 'EGP', Account? account, Account? to, String title = '', DateTime? date, int? category}) =>
      ledger.saveTxn(
          workspaceId: (account ?? cash).workspaceId, type: type, amount: amount, currency: currency,
          account: account ?? cash, toAccount: to, title: title, date: date ?? day, categoryId: category, rates: egp);

  test('starting again leaves what a new install has, and the look of the app', () async {
    await add(TxType.expense, 5000, title: 'Secret shop');
    await db.settingsDao.setRate('USD', 50);
    for (final (k, v) in [('language', 'ar'), ('themeMode', 'dark'), ('onlinePrices', 'ask'), ('smsImport', 'true'), ('autoBackup', 'true'), ('baseCurrency', 'USD')]) {
      await db.settingsDao.put(k, v);
    }
    await db.startOver();
    final fresh = await openTestDb();
    addTearDown(fresh.close);
    Map tables(String json) => jsonDecode(json)['tables'] as Map;
    final got = tables(await backup.exportJson()), want = tables(await BackupService(fresh).exportJson());
    final settings = {for (final s in got.remove('settings') as List) s['key']: s['value']};
    want.remove('settings');
    expect(got, want);
    expect(settings, {'categories16': '1', 'pictures19': '1', 'language': 'ar', 'themeMode': 'dark'});
    // And it works from here on.
    await add(TxType.income, 700, account: await db.cash(await db.ws()));
    expect(await db.ledgerDao.watchBalances(await db.ws()).first, {(await db.cash(await db.ws())).id: 700});
  });

  Future<Account> addAccount(String name, String currency) async {
    await ledger.saveAccount(AccountsCompanion.insert(
        workspaceId: ws, name: name, type: AccountType.bank, currency: currency));
    return (await db.ledgerDao.watchAccounts(ws).first).firstWhere((a) => a.name == name);
  }

  test('balance history works back from today, transfers and dates ahead included', () async {
    final usd = await addAccount('Dollars', 'USD');
    await add(TxType.income, 1000000, date: DateTime(2026, 1, 1, 9));
    await add(TxType.expense, 200000, date: DateTime(2026, 1, 3, 9));
    await add(TxType.transfer, 500000, to: usd, date: DateTime(2026, 1, 3, 10));
    await add(TxType.expense, 100000, date: DateTime(2026, 1, 9));
    List<(DateTime, int)> from(DateTime d, List<Txn> txns, List<Account> accounts, Map<int, int> balances) =>
        balanceHistory(accounts: accounts, balances: balances, txns: txns, rates: egp, from: d, today: DateTime(2026, 1, 4));
    final txns = await db.ledgerDao.watchTransactions(ws).first;
    final accounts = await db.ledgerDao.watchAccounts(ws).first;
    final balances = await db.ledgerDao.watchBalances(ws).first;
    expect(from(DateTime(2025), txns, accounts, balances), [
      (DateTime(2026, 1, 1), 1000000),
      (DateTime(2026, 1, 2), 1000000),
      (DateTime(2026, 1, 3), 800000),
      (DateTime(2026, 1, 4), 700000),
    ]);
    expect(from(DateTime(2026, 1, 3), txns, accounts, balances).length, 2);
    expect(from(DateTime(2025), const [], accounts, balances), isEmpty);
  });

  test('balances follow income, spending and cross-currency transfers', () async {
    final usd = await addAccount('Dollars', 'USD');
    await add(TxType.income, 1000000);
    await add(TxType.expense, 1000, currency: 'USD');
    await add(TxType.transfer, 500000, to: usd);
    expect(await db.balance(cash), 1000000 - 50000 - 500000);
    expect(await db.balance(usd), 10000);
    await expectLater(add(TxType.expense, 100, currency: 'EUR'), breaksRule('EUR'));
    await expectLater(add(TxType.transfer, 100, to: cash), breaksRule('different'));
    await expectLater(add(TxType.expense, 0), breaksRule('above zero'));
  });

  test('used accounts are archived, unused ones deleted', () async {
    final spare = await addAccount('Spare', 'EGP');
    await add(TxType.expense, 100);
    expect(await ledger.removeAccount(spare), isTrue);
    expect(await ledger.removeAccount(cash), isFalse);
    expect((await db.ledgerDao.account(cash.id)).archived, isTrue);
    await expectLater(
        ledger.saveAccount(AccountsCompanion(id: Value(cash.id), currency: const Value('USD'))), breaksRule('currency'));
  });

  test('search and filters', () async {
    final coffee = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.icon == 'coffee');
    await add(TxType.expense, 100, title: 'Latte', category: coffee.id);
    await add(TxType.expense, 100, title: '100% juice', date: DateTime(2027, 2, 1));
    await add(TxType.income, 100, title: 'Refund');
    Future<List<String>> find(TxFilter f) async =>
        [for (final t in await db.ledgerDao.watchTransactions(ws, f).first) t.title];
    expect(await find(const TxFilter(query: 'coff')), ['Latte']);
    expect(await find(const TxFilter(query: '100%')), ['100% juice']);
    expect(await find(const TxFilter(query: '%')), ['100% juice']);
    expect(await find(const TxFilter(types: {TxType.income})), ['Refund']);
    expect(await find(TxFilter(from: DateTime(2027, 2, 1))), ['100% juice']);
    expect(await find(TxFilter(to: DateTime(2027, 2, 1), categoryId: coffee.id)), ['Latte']);
    useArabic = true;
    addTearDown(() => useArabic = false);
    expect(await find(TxFilter(query: 'Coffee'.tr())), ['Latte'], reason: 'the stored name is English');
    expect(await find(TxFilter(query: 'Cash'.tr())), hasLength(3));
    expect(await ledger.suggestCategory(ws, 'latte', await db.ledgerDao.watchCategories(ws).first, isIncome: false), coffee.id);
  });

  test('recurring rules catch up once and do not repeat', () async {
    await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ws, title: 'Rent', type: TxType.expense, amount: 100, currency: 'EGP',
        accountId: cash.id, frequency: Frequency.monthly, startDate: DateTime(2026, 10, 31)));
    expect(await planning.postDue(day, egp), 3);
    expect(await planning.postDue(day, egp), 0);
    final dates = [for (final t in await db.ledgerDao.watchTransactions(ws).first) t.date];
    expect(dates, [DateTime(2026, 12, 31), DateTime(2026, 11, 30), DateTime(2026, 10, 31)]);
    final next = (await planning.upcoming(day)).single;
    expect((next.title, next.date), ('Rent', DateTime(2027, 1, 31)));
  });

  test('a rule with no exchange rate waits instead of failing', () async {
    await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ws, title: 'Host', type: TxType.expense, amount: 100, currency: 'EUR',
        accountId: cash.id, frequency: Frequency.monthly, startDate: day));
    expect(await planning.postDue(day, egp), 0);
    expect((await planning.upcoming(day)).first.title, 'Host');
  });

  test('detects monthly charges only', () async {
    for (final m in [10, 11, 12]) {
      await add(TxType.expense, 9999 + m, title: 'Netflix', date: DateTime(2026, m, 28));
      await add(TxType.expense, 500 * m * m, title: 'Market', date: DateTime(2026, m, 5));
    }
    final found = detectRecurring(await db.ledgerDao.watchTransactions(ws).first, const [], day);
    expect(found.single.last.title, 'Netflix');
    expect((found.single.frequency, found.single.next), (Frequency.monthly, DateTime(2027, 1, 28)));
  });

  group('a repeat is suggested', () {
    late Set<String> declined;
    setUp(() => declined = {});
    Future<List<RecurringSuggestion>> found([DateTime? now]) async => detectRecurring(
        await db.ledgerDao.watchTransactions(ws).first, await db.select(db.recurringRules).get(), now ?? DateTime(2026, 12, 29),
        icons: {for (final c in await db.ledgerDao.watchCategories(ws).first) c.id: c.icon}, declined: declined);
    Future<void> pay(String title, int month, int d, {int amount = 42900, int? category}) =>
        add(TxType.expense, amount, title: title, date: DateTime(2026, month, d), category: category);

    test('after one payment to a company that bills every month', () async {
      await pay('ORANGE EGYPT 123', 12, 20);
      for (final other in ['Vodafone Cash', 'Carrefour', 'Uber', 'orange juice', 'KFC']) {
        await pay(other, 12, 21);
      }
      final s = (await found()).single;
      expect((s.key, s.frequency, s.next), ('orange', Frequency.monthly, DateTime(2027, 1, 20)));
      expect(await found(DateTime(2027, 2, 10)), isEmpty, reason: 'not paid again');
      declined = {s.key};
      expect(await found(), isEmpty);
    });

    test('whatever the amount, but not for several payments a month', () async {
      await pay('Orange', 11, 20, amount: 20000);
      await pay('Orange Egypt', 12, 21);
      expect((await found()).single.last.amount, 42900);
      await pay('Orange', 12, 23, amount: 1000);
      expect(await found(), isEmpty);
    });

    test('bills before anything else', () async {
      for (final m in [10, 11, 12]) {
        await pay('Coffee', m, 25, amount: 8500);
      }
      await pay('Vodafone', 12, 20);
      expect([for (final s in await found()) s.key], ['vodafone', 'coffee']);
    });

    test('after two bills of another company', () async {
      final bills = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.icon == 'bills').id;
      await pay('Electricity', 11, 20, amount: 30000, category: bills);
      expect(await found(), isEmpty);
      await pay('Electricity', 12, 21, category: bills);
      expect((await found()).single.frequency, Frequency.monthly);
    });

    test('and linked to a bill with another name', () async {
      await pay('ORANGE EGYPT 123', 11, 20);
      await pay('ORANGE EGYPT 123', 12, 20);
      final account = (await db.select(db.transactions).get()).first.accountId!;
      Future<RecurringRule> bill(String title, int amount) => db.into(db.recurringRules).insertReturning(RecurringRulesCompanion.insert(
          workspaceId: ws, title: title, type: TxType.expense, amount: amount, currency: 'EGP', accountId: account,
          frequency: Frequency.monthly, startDate: DateTime(2026, 11, 22)));
      final mobile = await bill('My mobile', 10000);
      await planning.linkSuggestion((await found()).single, mobile);
      Future<RecurringRule> now() => (db.select(db.recurringRules)..where((r) => r.id.equals(mobile.id))).getSingle();
      var r = await now();
      expect((r.occurrence, r.autoPost, r.amount), (2, false, 42900));
      expect([for (final t in await db.select(db.transactions).get()) t.recurringId], [mobile.id, mobile.id]);
      final id = await add(TxType.expense, 42900, title: 'Orange', date: DateTime(2027, 1, 21));
      await planning.settleBill(id);
      expect((await now()).occurrence, 3);

      final links = AppSettings(await db.settingsDao.readSettings()).repeatLinks;
      expect(links, {'orange': mobile.id});
      final paid = [for (final t in await db.select(db.transactions).get()) t.copyWith(recurringId: const Value(null))];
      expect(detectRecurring(paid, [await now()], DateTime(2027, 1, 25), links: links), isEmpty);
      expect(detectRecurring(paid, const [], DateTime(2027, 1, 25), links: links), hasLength(1), reason: 'the bill was deleted');
    });

    test('and linked to a bill due on another day, which moves to the day it is paid', () async {
      await pay('ORANGE EGYPT 123', 12, 5);
      final account = (await db.select(db.transactions).get()).first.accountId!;
      final mobile = await db.into(db.recurringRules).insertReturning(RecurringRulesCompanion.insert(
          workspaceId: ws, title: 'My mobile', type: TxType.expense, amount: 42900, currency: 'EGP', accountId: account,
          frequency: Frequency.monthly, startDate: DateTime(2026, 11, 25)));
      await planning.linkSuggestion((await found(DateTime(2026, 12, 20))).single, mobile);
      Future<DateTime> next() async {
        final r = await db.select(db.recurringRules).getSingle();
        return occurrenceDate(r.startDate, r.frequency, r.occurrence);
      }

      expect(await next(), DateTime(2027, 1, 5));
      await planning.settleBill(await add(TxType.expense, 42900, title: 'Orange', date: DateTime(2027, 1, 6)));
      expect(await next(), DateTime(2027, 2, 5));
    });

    test('and once added, the next bank message ticks it off', () async {
      await pay('ORANGE EGYPT 123', 12, 20);
      await planning.trackSuggestion((await found()).single);
      expect(await found(), isEmpty);
      Future<int> occurrence() async => (await db.select(db.recurringRules).get()).single.occurrence;
      Future<int?> message(int amount, DateTime date) async {
        final id = await add(TxType.expense, amount, title: 'Orange', date: date);
        await planning.settleBill(id);
        return (await (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle()).recurringId;
      }

      expect(await message(1000, DateTime(2027, 1, 20)), isNull, reason: 'a small top-up');
      expect(await message(42900, DateTime(2027, 1, 5)), isNull, reason: 'too early');
      expect(await occurrence(), 0);
      expect(await message(45000, DateTime(2027, 1, 22)), isNotNull);
      expect(await occurrence(), 1);
      expect(await message(45000, DateTime(2027, 1, 23)), isNull, reason: 'paid already');
    });
  });

  test('budgets warn near the limit and pass it', () async {
    final food = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.icon == 'food');
    await db.planningDao.setBudget(ws, null, 100000, 80);
    await db.planningDao.setBudget(ws, food.id, 50000, 80);
    await db.planningDao.setBudget(ws, food.id, 60000, 80);
    await add(TxType.expense, 85000, category: food.id);
    final s = budgetStatuses(
        await db.planningDao.watchBudgets(ws).first, Summary(await db.ledgerDao.watchTransactions(ws).first, egp));
    expect([for (final b in s) (b.budget.categoryId, b.state, b.remaining)],
        [(food.id, BudgetState.over, -25000), (null, BudgetState.near, 15000)]);
  });

  test('loans move balances but are not spending; installments are', () async {
    Future<List<DebtStatus>> debts() async {
      final linked = await db.planningDao.watchDebtTransactions(ws).first;
      return [for (final d in await db.planningDao.watchDebts(ws).first) DebtStatus(d, linked)];
    }

    await planning.addDebt(
        DebtsCompanion.insert(workspaceId: ws, title: 'Ali', direction: DebtDirection.owedToMe, principal: 100000, currency: 'EGP'),
        account: cash, date: day, rates: egp);
    await planning.addDebt(
        DebtsCompanion.insert(
            workspaceId: ws, title: 'Laptop', direction: DebtDirection.owedByMe, principal: 100000, currency: 'EGP',
            isInstallment: const Value(true), installments: const Value(3), firstDue: Value(DateTime(2027, 1, 31))),
        date: day, rates: egp);
    expect(await db.balance(cash), -100000);
    var [ali, laptop] = await debts();
    expect((ali.paid, laptop.nextAmount, laptop.nextDue), (0, 33334, DateTime(2027, 1, 31)));
    await planning.payDebt(ali.debt, 40000, account: cash, date: day, rates: egp);
    await planning.payDebt(laptop.debt, 33334, account: cash, date: day, rates: egp);
    [ali, laptop] = await debts();
    expect((ali.remaining, laptop.paidInstallments, laptop.nextDue), (60000, 1, DateTime(2027, 2, 28)));
    await planning.payDebt(laptop.debt, laptop.remaining, account: cash, date: day, rates: egp);
    expect((await debts()).last.isSettled, isTrue);
    expect(await db.balance(cash), -100000 + 40000 - 100000);
    expect(Summary(await db.ledgerDao.watchTransactions(ws).first, egp).expense, 100000);
  });

  test("a gam'eya moves balances, counts in net worth and is never spending", () async {
    final planning = PlanningRepository(db, LedgerRepository(db));
    final cash = await db.cash(ws);
    final before = await db.balance(cash);
    final start = DateTime(2026, 1, 31);
    await expectLater(
        planning.addCircle(
            CirclesCompanion.insert(workspaceId: ws, name: 'Bad', share: 1, currency: 'EGP', members: 5, myTurn: 6, startDate: start),
            rates: egp),
        throwsA(isA<RuleException>()));
    await planning.addCircle(
        CirclesCompanion.insert(workspaceId: ws, name: 'Work', share: 100000, currency: 'EGP', members: 5, myTurn: 3, startDate: start),
        sharesPaid: 2, rates: egp);
    Future<CircleStatus> status() async => CircleStatus(
        (await db.planningDao.watchCircles(ws).first).single, await db.planningDao.watchCircleTransactions(ws).first);
    var c = await status();
    expect((c.sharesPaid, c.nextDue, c.payoutDate, c.balance), (2, DateTime(2026, 3, 31), DateTime(2026, 3, 31), 200000));
    expect(await db.balance(cash), before, reason: 'shares paid before Mint change no balance');

    await planning.moveCircle(c.circle, TxType.circleOut, 100000, account: cash, date: DateTime(2026, 3, 31), rates: egp);
    await planning.moveCircle(c.circle, TxType.circleIn, 500000, account: cash, date: DateTime(2026, 3, 31), rates: egp);
    c = await status();
    expect((c.balance, c.isReceived, c.isDone), (-200000, true, false));
    expect(await db.balance(cash), before + 400000);
    final upcoming = await planning.upcoming(DateTime(2026, 4, 1));
    expect([for (final u in upcoming) (u.kind, u.date, u.amount, u.incoming, u.isSpending)],
        [(UpcomingKind.circle, DateTime(2026, 4, 30), 100000, false, false)]);
    final month = Summary(await db.ledgerDao.watchTransactions(ws).first, egp);
    expect((month.income, month.expense), (0, 0));
  });

  test('zakat counts what was chosen, against 85 grams of gold', () async {
    final cash = await db.cash(ws);
    Asset asset(AssetKind kind, int price) =>
        Asset(id: 1, workspaceId: ws, name: '', kind: kind, quantity: 10, unitPrice: price, cost: 0, currency: 'EGP', payouts: 0);
    Zakat zakat({int? gold = 600000, int balance = 40000000, Set<ZakatPart> skip = const {ZakatPart.owedByMe}}) => Zakat(
        accounts: [cash], balances: {cash.id: balance}, assets: [asset(AssetKind.gold, 2000000), asset(AssetKind.item, 9000000)],
        debts: const [], circles: const [], rates: egp, goldPrice: gold, skip: skip);
    final z = zakat();
    expect((z.nisab, z.total, z.reached, z.due), (51000000, 60000000, true, 1500000));
    expect(zakat(skip: {ZakatPart.gold}).due, 0, reason: 'below nisab');
    expect((zakat(gold: null).due, zakat(gold: null).nisab), (0, null));
    final overdrawn = zakat(balance: -1000000, skip: const {});
    expect(overdrawn.total, 20000000 - 1000000);

    // Neither what a credit card owes nor what was paid too much on it. A prepaid card holds the user's own money.
    final credit = cash.copyWith(id: 2, type: AccountType.card, creditLimit: const Value(5000000));
    final prepaid = cash.copyWith(id: 3, type: AccountType.card);
    for (final balance in [-700000, 700000]) {
      final z = Zakat(accounts: [credit, prepaid], balances: {2: balance, 3: 300000}, assets: const [],
          debts: const [], circles: const [], rates: egp, goldPrice: 600000, skip: const {});
      expect(z.parts, {ZakatPart.accounts: 300000});
    }
  });

  test('paying zakat is spending and moves the date a lunar year', () async {
    final planning = PlanningRepository(db, LedgerRepository(db));
    final cash = await db.cash(ws);
    final due = DateTime(2026, 5, 1);
    await planning.payZakat(ws, 1500000, 'EGP', cash, date: DateTime(2026, 5, 3), yearDone: true, due: due, rates: egp);
    expect(AppSettings(await db.settingsDao.readSettings()).zakatDue, DateTime(2027, 4, 20));
    expect(Summary(await db.ledgerDao.watchTransactions(ws).first, egp).expense, 1500000);
    final upcoming = await planning.upcoming(DateTime(2027, 4, 1));
    expect(upcoming.single.kind, UpcomingKind.zakat);
  });

  test('forecast takes out bills and everyday spending and finds the day money runs out', () async {
    final ledger = LedgerRepository(db);
    final cash = await db.cash(ws);
    final today = DateTime(2026, 6, 30);
    for (var d = 1; d <= 30; d++) {
      await ledger.saveTxn(workspaceId: ws, type: TxType.expense, amount: 10000, currency: 'EGP', account: cash,
          date: DateTime(2026, 5, 30 + d, 12), title: 'x', rates: egp);
    }
    final txns = await db.ledgerDao.watchTransactions(ws).first;
    ({List<(DateTime, int)> line, int daily})? run(int balance, {DateTime? from}) => forecast(
        accounts: [cash.copyWith(type: AccountType.card)], balances: {cash.id: balance}, txns: txns, rates: egp, today: from ?? today,
        rules: const [],
        until: (from ?? today).add(const Duration(days: 10)),
        upcoming: [
          Upcoming(UpcomingKind.debt, 1, 'Late', DateTime(2026, 6, 1), 5000, 'EGP', isSpending: true),
          Upcoming(UpcomingKind.debt, 2, 'Owed to me', DateTime(2026, 6, 1), 99999, 'EGP', incoming: true),
          Upcoming(UpcomingKind.recurring, 3, 'Rent', DateTime(2026, 7, 3), 30000, 'EGP', isSpending: true),
          Upcoming(UpcomingKind.recurring, 4, 'To savings', DateTime(2026, 7, 3), 70000, 'EGP'),
        ]);
    final f = run(60000)!;
    expect(f.daily, 10000);
    expect([for (final (_, v) in f.line.take(4)) v], [55000, 45000, 35000, -5000]);
    expect(f.line.firstWhere((d) => d.$2 < 0).$1, DateTime(2026, 7, 3));
    expect(f.line, hasLength(10));
    expect(run(60000, from: DateTime(2026, 6, 5)), isNull, reason: 'too little history');
  });

  test('a season starts over with nothing saved', () async {
    final planning = PlanningRepository(db, LedgerRepository(db));
    final id = await db.into(db.goals).insert(GoalsCompanion.insert(
        workspaceId: ws, name: 'Ramadan', target: 100, currency: 'EGP',
        season: const Value(Season.ramadan), deadline: Value(DateTime(2026, 2, 18))));
    await db.into(db.goalContributions).insert(
        GoalContributionsCompanion.insert(goalId: id, amount: 100, date: DateTime(2026)));
    await planning.restartSeason((await db.planningDao.watchGoals(ws).first).single, DateTime(2026, 4, 1));
    expect((await db.planningDao.watchGoals(ws).first).single.deadline!.year, 2027);
    expect(await db.select(db.goalContributions).get(), isEmpty);
  });

  test('a warranty keeps, changes and drops its photo', () async {
    final dao = db.planningDao;
    final day = DateTime(2026);
    await dao.saveWarranty(WarrantiesCompanion.insert(workspaceId: ws, name: 'TV', bought: day, expires: day), 'abc');
    final w = (await dao.watchWarranties(ws).first).single;
    expect(await dao.warrantyPhoto(w.id), 'abc');
    await dao.saveWarranty(w.toCompanion(false), null);
    expect(await dao.warrantyPhoto(w.id), isNull);
    await dao.saveWarranty(w.toCompanion(false), 'def');
    await (db.delete(db.warranties)..where((x) => x.id.equals(w.id))).go();
    expect(await db.select(db.warrantyPhotos).get(), isEmpty);
  });

  test('a bill is charged once however often it is tapped, and a paused one does not catch up', () async {
    await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ws, title: 'Gym', type: TxType.expense, amount: 500, currency: 'EGP', accountId: cash.id,
        frequency: Frequency.monthly, startDate: DateTime(2026, 1, 5), autoPost: const Value(false)));
    Future<RecurringRule> rule() async => (await db.planningDao.watchRules(ws).first).single;
    final stale = await rule();
    await planning.payOccurrence(stale, 0, egp);
    await planning.payOccurrence(stale, 0, egp);
    expect(await db.balance(cash), -500);

    await planning.saveRule(RecurringRulesCompanion(id: Value(stale.id), active: const Value(false)));
    await planning.saveRule(
        RecurringRulesCompanion(id: Value(stale.id), active: const Value(true), autoPost: const Value(true)),
        today: DateTime(2026, 7, 5));
    expect((await rule()).occurrence, 6, reason: '5 July itself is still due');
    expect(await planning.postDue(DateTime(2026, 7, 4), egp), 0);
    expect(await ledger.removeAccount(cash), isFalse);
    expect((await rule()).active, isFalse);
  });

  test('every installment in the window is listed, the last one with the rest', () async {
    await planning.addDebt(
        DebtsCompanion.insert(workspaceId: ws, title: 'TV', direction: DebtDirection.owedByMe, principal: 1000,
            currency: 'EGP', isInstallment: const Value(true), installments: const Value(3), firstDue: Value(DateTime(2027, 1, 1))),
        date: day, rates: egp);
    List<(DateTime, int)> due(List<Upcoming> items) => [for (final u in items) (u.date, u.amount)];
    expect(due(await planning.upcoming(DateTime(2027, 2, 20))),
        [(DateTime(2027, 1, 1), 334), (DateTime(2027, 2, 1), 334), (DateTime(2027, 3, 1), 332)]);
    final debt = (await db.planningDao.watchDebts(ws).first).single;
    await planning.payDebt(debt, 400, account: cash, date: day, rates: egp);
    expect(due(await planning.upcoming(DateTime(2027, 2, 20))), [(DateTime(2027, 2, 1), 268), (DateTime(2027, 3, 1), 332)]);
  });

  test('changing the main currency converts rates and budgets', () async {
    await db.settingsDao.setRate('USD', 50);
    await db.settingsDao.setRate('SAR', 10);
    await db.planningDao.setBudget(ws, null, 100000, 80);
    await SettingsRepository(db).changeBaseCurrency(const Rates('EGP', {'USD': 50, 'SAR': 10}), 'USD');
    expect(await db.settingsDao.watchRates().first, {'EGP': 0.02, 'SAR': 0.2});
    expect((await db.planningDao.watchBudgets(ws).first).single.amount, 2000);
  });

  group('backup', () {
    test('restores every table exactly', () async {
      await add(TxType.expense, 1234, title: 'قهوة');
      await planning.addCircle(
          CirclesCompanion.insert(
              workspaceId: ws, name: 'Work', share: 100, currency: 'EGP', members: 5, myTurn: 1, startDate: day),
          sharesPaid: 1, rates: egp);
      await db.into(db.goals).insert(GoalsCompanion.insert(
          workspaceId: ws, name: 'Eid', target: 100, currency: 'EGP', season: const Value(Season.eidAdha)));
      final item = await db.into(db.priceItems).insert(
          PriceItemsCompanion.insert(workspaceId: ws, name: 'Oil', currency: 'EGP'));
      await db.into(db.pricePoints).insert(PricePointsCompanion.insert(itemId: item, amount: 60, date: day));
      await db.planningDao.saveWarranty(
          WarrantiesCompanion.insert(workspaceId: ws, name: 'TV', bought: day, expires: day), 'abc');
      final text = await backup.exportJson();
      final tables = jsonDecode(text)['tables'];

      final other = await openTestDb();
      addTearDown(other.close);
      await BackupService(other).restoreJson(text);
      expect(jsonDecode(await BackupService(other).exportJson())['tables'], tables);
      expect(await other.balance(cash), -1234);
    });

    test('a restored file does not change what this phone may read or write', () async {
      Future<void> put(Map<String, String> all) async {
        for (final e in all.entries) {
          await db.settingsDao.put(e.key, e.value);
        }
      }
      await put({'autoBackup': 'true', 'autoBackupSealed': 'false', 'widgetAmounts': 'true', 'smsImport': 'true',
        'notificationImport': 'true', 'blockedApps': '{}', 'themeMode': 'dark'});
      final file = await backup.exportJson();
      await db.delete(db.settings).go();
      final own = {'autoBackup': 'true', 'autoBackupSealed': 'true', 'widgetAmounts': 'false', 'blockedApps': '{"a":"A"}'};
      await put(own);
      await backup.restoreJson(file);
      final now = await db.settingsDao.readSettings();
      expect(now..remove('lastBackupAt')..remove('baseCurrency')..remove('categories16')..remove('pictures19'), {...own, 'themeMode': 'dark'});
    });

    test('rejects bad files and keeps current data', () async {
      await add(TxType.expense, 1234);
      final before = jsonDecode(await backup.exportJson())['tables'];
      Map<String, dynamic> copy() => jsonDecode(jsonEncode({'app': 'mint', 'schemaVersion': 2, 'tables': before}));
      final badEnum = copy()..['tables']['transactions'][0]['type'] = 'hack';
      final badColumn = copy()..['tables']['transactions'][0]['x"; DROP TABLE accounts; --'] = 1;
      final orphan = copy()..['tables']['transactions'][0]['account_id'] = 999;
      final empty = copy()..['tables'] = <String, dynamic>{};
      for (final bad in [badEnum, badColumn, orphan, empty]) {
        await expectLater(backup.restoreJson(jsonEncode(bad)), breaksRule('damaged'));
      }
      await expectLater(backup.restoreJson('hello'), breaksRule('not a Mint backup'));
      await expectLater(backup.restoreJson(jsonEncode(copy()..['schemaVersion'] = 99)), breaksRule('newer'));
      expect(jsonDecode(await backup.exportJson())['tables'], before);
    });

    test('CSV import maps, reports and skips duplicates', () async {
      await addAccount('CIB', 'EGP');
      const csv = 'Date,Type,Title,Amount,Account,To Account,Category\n'
          '2027-01-05,expense,Lunch,120.5,CIB,,Eating out\n'
          '05/01/2027,transfer,,100,CIB,Cash,\n'
          '2027-02-31,expense,Bad date,1,,,\n'
          '2027-01-05,advance,Staff,1,,,\n'
          '2027-01-05,expense,Bad amount,abc,,,\n';
      final first = await backup.previewCsv(csv, ws, cash, egp);
      expect((first.rows.length, first.problems.length), (2, 3));
      await backup.saveCsv(first);
      expect(await db.balance(cash), 10000);
      final again = await backup.previewCsv(csv, ws, cash, egp);
      expect((again.rows.length, again.duplicates), (0, 2));
      final exported = await backup.previewCsv(await backup.exportCsv(ws), ws, cash, egp);
      expect((exported.rows.length, exported.problems.length, exported.duplicates), (0, 0, 2));
      await add(TxType.transfer, 700, to: (await db.ledgerDao.watchAccounts(ws).first).last);
      await (db.update(db.transactions)..where((t) => t.amount.equals(700))).write(const TransactionsCompanion(accountId: Value(null)));
      await add(TxType.expense, 1); // Makes sure rows after it are still read.
      final sold = await backup.previewCsv(await backup.exportCsv(ws), ws, cash, egp);
      expect((sold.rows.length, sold.duplicates), (0, 3));
      expect(sold.problems.single, contains('only one account'));
      await expectLater(backup.previewCsv('a,b\n1,2', ws, cash, egp), breaksRule('date'));
    });
  });

  test('older data gets the new categories and pictures, once', () async {
    final file = File('${Directory.systemTemp.createTempSync('mint').path}/m.sqlite');
    addTearDown(() => file.parent.deleteSync(recursive: true));
    Future<T> using<T>(Future<T> Function(MintDatabase) f) async {
      final db = MintDatabase(NativeDatabase(file));
      try {
        return await f(db);
      } finally {
        await db.close();
      }
    }

    Future<String?> picture(String name) => using(
        (db) async => (await (db.select(db.categories)..where((c) => c.name.equals(name))).getSingle()).icon);
    await using((db) async {
      final ws = await db.ws();
      expect(await db.select(db.categories).get(), hasLength(20 + newCategories.length));
      await db.customStatement("DELETE FROM categories WHERE icon <> 'coffee'");
      for (final (name, icon) in [('Fuel', 'transport'), ('Laundry', 'other'), ('Drinks', 'gift')]) {
        await db.into(db.categories).insert(CategoriesCompanion.insert(workspaceId: ws, name: name, icon: Value(icon)));
      }
      await db.customStatement("DELETE FROM settings WHERE key = 'categories16'"); // As before 1.6.
    });
    // Coffee, and the three above are not added twice.
    expect(await using((db) => db.select(db.categories).get()), hasLength(1 + newCategories.length));
    expect((await picture('Fuel'), await picture('Laundry'), await picture('Drinks')), ('fuel', 'laundry', 'drinks'));
    await using((db) => db.customStatement("DELETE FROM categories WHERE name = 'Pets'"));
    await using((db) => db.customStatement("UPDATE categories SET icon = 'transport' WHERE name = 'Fuel'"));
    expect(await picture('Fuel'), 'transport', reason: 'chosen since');
    expect(await using((db) => db.select(db.categories).get()), hasLength(newCategories.length));
  });
}
