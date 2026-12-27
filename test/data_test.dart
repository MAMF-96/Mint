import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/daos/ledger_dao.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/repositories/hr_repository.dart';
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
  late HrRepository hr;
  late BackupService backup;
  late int ws, hrWs;
  late Account cash, hrCash;

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    planning = PlanningRepository(db, ledger);
    hr = HrRepository(db);
    backup = BackupService(db);
    ws = await db.ws(WorkspaceKind.personal);
    hrWs = await db.ws(WorkspaceKind.hr);
    cash = await db.cash(ws);
    hrCash = await db.cash(hrWs);
  });
  tearDown(() => db.close());

  Future<int> add(TxType type, int amount,
          {String currency = 'EGP', Account? account, Account? to, String title = '', DateTime? date, int? category}) =>
      ledger.saveTxn(
          workspaceId: (account ?? cash).workspaceId, type: type, amount: amount, currency: currency,
          account: account ?? cash, toAccount: to, title: title, date: date ?? day, categoryId: category, rates: egp);

  Future<Account> addAccount(String name, String currency) async {
    await ledger.saveAccount(AccountsCompanion.insert(
        workspaceId: ws, name: name, type: AccountType.bank, currency: currency));
    return (await db.ledgerDao.watchAccounts(ws).first).firstWhere((a) => a.name == name);
  }

  Future<Employee> addEmployee() async {
    await hr.saveEmployee(
        EmployeesCompanion.insert(workspaceId: hrWs, name: 'Mona', currency: 'EGP', salary: const Value(1000000)));
    return (await db.hrDao.watchEmployees(hrWs).first).single;
  }

  Future<List<StaffEntryStatus>> ledgerOf() async {
    final settlements = await db.hrDao.watchSettlements(hrWs).first;
    return [for (final e in await db.hrDao.watchEntries(hrWs).first) StaffEntryStatus(e, settlements)];
  }

  Future<Summary> hrMonth() async => Summary(await db.ledgerDao.watchTransactions(hrWs).first, egp);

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
    final next = (await planning.upcomingEverywhere(day)).single;
    expect((next.title, next.date), ('Rent', DateTime(2027, 1, 31)));
  });

  test('a rule with no exchange rate waits instead of failing', () async {
    await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ws, title: 'Host', type: TxType.expense, amount: 100, currency: 'EUR',
        accountId: cash.id, frequency: Frequency.monthly, startDate: day));
    expect(await planning.postDue(day, egp), 0);
    expect((await planning.upcomingEverywhere(day)).first.title, 'Host');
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

  test('an advance is spending only once taken from salary', () async {
    final e = await addEmployee();
    final advance = await hr.addEntry(e, StaffEntryKind.advance, 200000, account: hrCash, date: day, rates: egp);
    final deduction = await hr.addEntry(e, StaffEntryKind.deduction, 50000, date: day, rates: egp);
    await hr.addReimbursement(e, 30000, date: day, rates: egp);
    expect(staffBalance(await ledgerOf()), 220000);
    expect((await hrMonth()).expense, 0);

    final lines = [for (final s in await ledgerOf()) (s.entry, s.outstanding)];
    expect(HrRepository.netPay(1000000, lines), 780000);
    await hr.runPayroll(e, 1000000, lines, account: hrCash, date: day, rates: egp);
    expect(staffBalance(await ledgerOf()), 0);
    expect(await db.balance(hrCash), -200000 - 780000);
    // Salary + reimbursement - deduction.
    expect((await hrMonth()).expense, 980000);
    await expectLater(hr.settle(e, advance, 1, SettlementMethod.cash, date: day, rates: egp), breaksRule('outstanding'));
    await expectLater(
        hr.runPayroll(e, 100, [(deduction, 50000)], account: hrCash, date: day, rates: egp), breaksRule('more than the pay'));
  });

  test('custody clears by receipts and returned cash; undo restores it', () async {
    final e = await addEmployee();
    final custody = await hr.addEntry(e, StaffEntryKind.custody, 100000, account: hrCash, date: day, rates: egp);
    await hr.settle(e, custody, 70000, SettlementMethod.receipts, date: day, rates: egp);
    await hr.settle(e, custody, 30000, SettlementMethod.cash, account: hrCash, date: day, rates: egp);
    expect(await db.balance(hrCash), -70000);
    expect((await hrMonth()).expense, 70000);
    final cashBack =
        (await db.ledgerDao.watchTransactions(hrWs).first).firstWhere((t) => t.type == TxType.repayment);
    await ledger.deleteTxn(cashBack);
    expect(staffBalance(await ledgerOf()), 30000);
    await hr.deleteEntry(custody);
    expect(await db.ledgerDao.watchTransactions(hrWs).first, isEmpty);
    expect(await db.balance(hrCash), 0);
  });

  test('a failed payroll leaves nothing behind', () async {
    final e = await addEmployee();
    final advance = await hr.addEntry(e, StaffEntryKind.advance, 1000, date: day, rates: egp);
    await expectLater(
        hr.runPayroll(e, 5000, [(advance, 1000), (advance, 1000)], account: hrCash, date: day, rates: egp),
        breaksRule('outstanding'));
    expect((await ledgerOf()).single.outstanding, 1000);
    expect(await db.ledgerDao.watchTransactions(hrWs).first, isEmpty);
  });

  test('workspaces stay isolated', () async {
    final e = await addEmployee();
    await hr.addEntry(e, StaffEntryKind.advance, 1000, account: hrCash, date: day, rates: egp);
    await add(TxType.expense, 500);
    expect((await db.ledgerDao.watchTransactions(ws).first).single.type, TxType.expense);
    expect(await db.balance(cash), -500);
    expect(await backup.exportCsv(ws), isNot(contains('Mona')));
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
      final e = await addEmployee();
      final entry = await hr.addEntry(e, StaffEntryKind.advance, 1000, account: hrCash, date: day, note: 'سلفة', rates: egp);
      await hr.settle(e, entry, 400, SettlementMethod.cash, account: hrCash, date: day, rates: egp);
      await add(TxType.expense, 1234, title: 'قهوة');
      final text = await backup.exportJson();
      final tables = jsonDecode(text)['tables'];

      final other = await openTestDb();
      addTearDown(other.close);
      await BackupService(other).restoreJson(text);
      expect(jsonDecode(await BackupService(other).exportJson())['tables'], tables);
      expect(await other.balance(cash), -1234);
    });

    test('rejects bad files and keeps current data', () async {
      await add(TxType.expense, 1234);
      final before = jsonDecode(await backup.exportJson())['tables'];
      Map<String, dynamic> copy() => jsonDecode(jsonEncode({'app': 'mint', 'schemaVersion': 1, 'tables': before}));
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
      await expectLater(backup.previewCsv('a,b\n1,2', ws, cash, egp), breaksRule('date'));
    });
  });
}
