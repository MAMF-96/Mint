import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/daos/ledger_dao.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/insights.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/screens/budgets_screen.dart';
import 'package:mint/screens/export_sheet.dart';
import 'package:mint/screens/import_screen.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/screens/range_report_screen.dart';
import 'package:mint/screens/transactions_screen.dart';
import 'package:mint/screens/week_screen.dart';
import 'package:mint/screens/year_screen.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/services/backup/csv_mapping.dart';
import 'package:mint/services/backup/report_html.dart';
import 'package:mint/widgets/photo_field.dart';
import 'package:mint/widgets/theme.dart';
import 'package:mint/widgets/txn_tile.dart';

import 'helpers.dart';

// One pixel.
const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class _Unlocked extends LockNotifier {
  @override
  AppLock build() => const AppLock(LockStatus.unlocked);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MintDatabase db;
  late LedgerRepository ledger;
  late BackupService backup;
  late int ws;
  late Account cash;
  late Map<String, int> cats;

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    backup = BackupService(db);
    ws = await db.ws();
    cash = await db.cash(ws);
    cats = {for (final c in await db.ledgerDao.watchCategories(ws).first) if (!c.isIncome) c.icon: c.id};
  });
  tearDown(() => db.close());

  Future<Account> euros() async =>
      await (db.select(db.accounts)..where((a) => a.currency.equals('EUR'))).getSingleOrNull() ??
      await db.into(db.accounts).insertReturning(
          AccountsCompanion.insert(workspaceId: ws, name: 'Euros', type: AccountType.bank, currency: 'EUR'));
  Future<int> add(int amount, DateTime date, {TxType type = TxType.expense, String title = '', String? category, String currency = 'EGP'}) async =>
      ledger.saveTxn(
          // Only an account in the same currency leaves its worth unknown.
          workspaceId: ws, type: type, amount: amount, currency: currency, account: currency == 'EUR' ? await euros() : cash, title: title, date: date,
          categoryId: cats[category], rates: const Rates('EGP', {'USD': 50}));
  Future<List<Txn>> all([TxFilter f = const TxFilter()]) => db.ledgerDao.watchTransactions(ws, f).first;
  Future<List<BudgetStatus>> budgets() async => budgetStatuses(await db.planningDao.watchBudgets(ws).first,
      Summary(await all(), egp), await db.planningDao.watchBudgetGroups().first);

  group('budget groups', () {
    final day = DateTime(2027, 1, 10);

    test('add up their categories and never change the whole month', () async {
      await db.planningDao.setBudget(ws, null, 100000, 80);
      await db.planningDao.setBudget(ws, cats['food'], 50000, 80);
      await db.planningDao.saveBudgetGroup(ws, 'Eating', {cats['food']!, cats['coffee']!}, 40000, 80);
      await add(30000, day, category: 'food');
      await add(5000, day, category: 'coffee');
      await add(1000, day, category: 'transport');
      final s = await budgets();
      final group = s.firstWhere((b) => b.budget.name == 'Eating'), overall = s.singleWhere((b) => b.isOverall);
      expect((group.spent, group.state), (35000, BudgetState.near));
      expect(overall.spent, 36000);
      expect(
          safeToSpend(overall: overall, upcoming: const [], rates: egp, today: day, end: DateTime(2027, 1, 20)),
          (100000 - 36000) ~/ 10);

      // Changing the month's own limit used to delete every budget without a category.
      await db.planningDao.setBudget(ws, null, 200000, 80);
      expect((await budgets()).length, 3);
    });

    test('are edited in place, lose a deleted category and can be deleted', () async {
      await db.planningDao.saveBudgetGroup(ws, 'Eating', {cats['food']!, cats['coffee']!}, 40000, 80);
      final b = (await db.planningDao.watchBudgets(ws).first).single;
      await db.planningDao.saveBudgetGroup(ws, 'Out', {cats['coffee']!, cats['fun']!}, 100, 50, id: b.id);
      expect(await db.planningDao.watchBudgetGroups().first, {b.id: {cats['coffee'], cats['fun']}});
      await (db.delete(db.categories)..where((c) => c.id.equals(cats['fun']!))).go();
      expect(await db.planningDao.watchBudgetGroups().first, {b.id: {cats['coffee']}});
      final after = (await db.planningDao.watchBudgets(ws).first).single;
      expect((after.id, after.name, after.amount), (b.id, 'Out', 100));
      await db.planningDao.deleteBudget(b.id);
      expect(await db.planningDao.watchBudgetGroups().first, isEmpty);
    });
  });

  group('receipt photos', () {
    test('are saved, replaced, removed and go with their transaction', () async {
      final id = await add(100, DateTime(2027));
      final ids = expectLater(db.ledgerDao.watchPhotoIds(), emitsInOrder([<int>{}, {id}, {id}, <int>{}]));
      await pumpEventQueue();
      await db.ledgerDao.setPhoto(id, 'one');
      await pumpEventQueue();
      await db.ledgerDao.setPhoto(id, 'two');
      expect(await db.ledgerDao.photo(id), 'two');
      expect((await all(const TxFilter(withReceipt: true))).single.id, id);
      await pumpEventQueue();
      await ledger.deleteTxns([id]);
      await ids;
      expect(await db.select(db.txnPhotos).get(), isEmpty);
    });

    test('a backup with 60 MB of photos is measured and restored', () async {
      final photo = base64Encode(Uint8List(300000));
      for (var i = 0; i < 150; i++) {
        await db.ledgerDao.setPhoto(await add(100 + i, DateTime(2027)), photo);
      }
      final size = await backup.watchPhotoSize().first;
      expect((size.count, size.bytes), (150, 150 * photo.length));
      expect(photosNote(size), contains('60 MB because of 150 receipt photos'));
      expect(photosNote((count: 3, bytes: 900000)), '');

      // As it travels through a file.
      final text = utf8.decode(utf8.encode(await backup.exportJson()));
      final other = await openTestDb();
      addTearDown(other.close);
      await BackupService(other).restoreJson(text);
      final last = (await other.ledgerDao.watchTransactions(ws).first).first;
      expect(await other.ledgerDao.photo(last.id), photo);
      expect((await BackupService(other).watchPhotoSize().first).count, 150);
    });
  });

  test('filters work together', () async {
    final hit = await add(25000, DateTime(2027, 1, 5), title: 'Lunch', category: 'food');
    await db.ledgerDao.setPhoto(hit, 'x');
    for (final id in [
      await add(9999, DateTime(2027, 1, 5), category: 'food'), // Too small.
      await add(50001, DateTime(2027, 1, 5), category: 'food'), // Too large.
      await add(25000, DateTime(2027, 1, 5), category: 'coffee'),
      await add(25000, DateTime(2027, 1, 5), type: TxType.income),
      await add(25000, DateTime(2027, 1, 6), category: 'food'),
    ]) {
      await db.ledgerDao.setPhoto(id, 'x');
    }
    await add(25000, DateTime(2027, 1, 5), category: 'food'); // No receipt.
    final f = TxFilter(
        types: const {TxType.expense}, accountId: cash.id, categoryId: cats['food'], withReceipt: true,
        minAmount: 100000, maxAmount: 500000, from: DateTime(2027, 1, 5), to: DateTime(2027, 1, 6));
    expect([for (final t in await all(f)) t.id], [hit]);
    expect(await all(f.withQuery('lunch')), hasLength(1));
    expect(await all(f.withQuery('dinner')), isEmpty);
  });

  test('amounts are compared as shown, whatever the decimals; titles ignore case', () async {
    await db.settingsDao.setRate('KWD', 160);
    await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 5000, currency: 'KWD', account: cash, date: DateTime(2027),
        title: ' CAFÉ', rates: const Rates('EGP', {'KWD': 160}));
    await add(500, DateTime(2027), title: 'Café');
    await add(501, DateTime(2027), title: 'Café au lait');
    expect(await all(const TxFilter(minAmount: 5000, maxAmount: 5000)), hasLength(2));
    expect(await all(TxFilter(title: titleKey('café'))), hasLength(2));
  });

  test('several transactions change category together, or not at all', () async {
    await add(100, DateTime(2027));
    await add(200, DateTime(2027), category: 'food');
    await add(300, DateTime(2027), type: TxType.income);
    final txns = await all();
    final food = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.id == cats['food']);
    expect(() => ledger.setCategory(txns, food), throwsA(isA<RuleException>()));
    await ledger.setCategory(txns.where((t) => t.type.isExpense), food);
    expect(await all(TxFilter(categoryId: food.id)), hasLength(2));
    await ledger.deleteTxns([for (final t in txns.take(2)) t.id]);
    expect(await all(), hasLength(1));
  });

  group('week', () {
    final today = DateTime(2027, 3, 10);

    test('compares seven days with the seven before', () async {
      await add(10000, DateTime(2027, 3, 10, 23), category: 'food');
      await add(5000, DateTime(2027, 3, 4), category: 'food');
      await add(4000, DateTime(2027, 3, 3, 23, 59), category: 'food');
      await add(9000, DateTime(2027, 2, 25), category: 'coffee');
      await add(7777, DateTime(2027, 2, 24)); // Two weeks and a day ago.
      await add(100, DateTime(2027, 3, 6), currency: 'EUR');
      final w = WeekReview(await all(), egp, today, firstDate: DateTime(2026));
      expect((w.week.expense, w.previous.expense), (15000, 13000));
      expect([for (final c in w.changes) (c.category, c.now - c.before)], [(cats['food'], 11000), (cats['coffee'], -9000)]);
      expect(w.week.missingRates, {'EUR'}); // Said, not guessed.
      expect([for (final t in w.payments) t.amount], [10000, 5000]);
      // The payment in euros still makes the 6th a day with spending.
      expect([for (final d in w.quietDays) d.day], [5, 7, 8, 9]);
    });

    test('days before the first transaction are not counted', () async {
      await add(1, DateTime(2027, 3, 8, 15));
      expect(WeekReview(await all(), egp, today, firstDate: DateTime(2027, 3, 8, 15)).quietDays,
          [DateTime(2027, 3, 9), today]);
      expect(WeekReview(const [], egp, today).quietDays, isEmpty);
    });
  });

  group('year', () {
    test('keeps to its own days and sums what it says', () async {
      await add(99999999, DateTime(2025, 12, 31, 23, 59), title: 'Old');
      await add(99999999, DateTime(2027), title: 'New');
      await add(100000, DateTime(2026, 1, 1), type: TxType.income);
      await add(1000, DateTime(2026, 1, 1), title: 'Shop', category: 'food');
      await add(2000, DateTime(2026, 1, 20), title: 'shop ', category: 'subscription');
      await add(1500, DateTime(2026, 1, 20), category: 'food');
      await add(3400, DateTime(2026, 12, 31, 23, 59), title: 'TV');
      await add(100, DateTime(2026, 6, 1), currency: 'EUR');
      final y = YearReview(await all(), egp, 2026, DateTime(2027, 5, 1),
          firstDate: DateTime(2025, 12, 31), subscriptionCategories: {cats['subscription']!});
      expect((y.total.income, y.total.expense, y.saved), (100000, 7900, 92100));
      expect(y.total.missingRates, {'EUR'});
      expect([for (final (_, s) in y.months) s.expense], [4500, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3400]);
      expect((y.shops.first.label, y.shops.first.total, y.shops.first.count), ('TV', 3400, 1));
      expect((y.shops.last.label, y.shops.last.total, y.shops.last.count), ('shop', 3000, 2));
      expect((y.priciestDay!.key, y.priciestDay!.total), (DateTime(2026, 1, 20), 3500));
      expect(y.biggestPurchase!.title, 'TV');
      expect((y.busiestMonth!.month.month, y.busiestMonth!.count), (1, 3));
      expect(y.subscriptions, 2000);
      // From 2 June, the day after the euros, to 30 December.
      expect((y.quietRun!.first, y.quietRun!.last, y.quietRun!.length), (DateTime(2026, 6, 2), DateTime(2026, 12, 30), 212));
    });

    test('this year ends today', () async {
      await add(1, DateTime(2026, 3, 1));
      final y = YearReview(await all(), egp, 2026, DateTime(2026, 3, 4), firstDate: DateTime(2026, 3, 1));
      expect((y.quietRun!.first, y.quietRun!.length), (DateTime(2026, 3, 2), 3));
      expect(YearReview(const [], egp, 2020, DateTime(2026, 3, 4), firstDate: DateTime(2026, 3, 1)).quietRun, isNull);
    });
  });

  test('a range is compared with the same number of days before it', () async {
    await add(100, DateTime(2027, 2, 1));
    await add(200, DateTime(2027, 2, 10, 23, 59));
    await add(400, DateTime(2027, 2, 11));
    await add(30, DateTime(2027, 1, 22));
    await add(7, DateTime(2027, 1, 21, 23, 59));
    final r = RangeReport(await all(), egp, DateTime(2027, 2, 1), DateTime(2027, 2, 10));
    expect((r.previousFrom, r.now.expense, r.before.expense), (DateTime(2027, 1, 22), 300, 30));
  });

  group('CSV from elsewhere', () {
    List<List<String>> read(String csv, [CsvMapping? m]) {
      final t = CsvTable.parse(csv);
      return [for (final (_, r) in t.read(m ?? t.guess()).rows) r];
    }

    test('dates in the ways banks write them', () {
      for (final (text, dayFirst, date) in [
        ('31/12/2027', true, DateTime(2027, 12, 31)),
        ('12/31/2027', false, DateTime(2027, 12, 31)),
        ('05-06-27', true, DateTime(2027, 6, 5)),
        ('5.6.2027 14:05', true, DateTime(2027, 6, 5, 14, 5)),
        ('6/5/2027 2:05 PM', false, DateTime(2027, 6, 5, 14, 5)),
        ('6/5/2027 12:05:09 am', false, DateTime(2027, 6, 5, 0, 5)),
        ('2027-06-05T08:30:00', true, DateTime(2027, 6, 5, 8, 30)),
        ('2027/6/5', false, DateTime(2027, 6, 5)),
        ('20270605', true, DateTime(2027, 6, 5)),
        ('05-Jun-2027', true, DateTime(2027, 6, 5)),
        ('Jun 5, 2027', true, DateTime(2027, 6, 5)),
        ('5 يونيو 2027', true, DateTime(2027, 6, 5)),
        ('٠٥/٠٦/٢٠٢٧', true, DateTime(2027, 6, 5)),
        ('31/02/2027', true, null),
        ('31/12/2027', false, null),
        ('Total', true, null),
        ('5', true, null),
        ('', true, null),
      ]) {
        expect(parseCsvDate(text, dayFirst: dayFirst), date, reason: text);
      }
    });

    test("Mint's own files and simple ones like them need no mapping", () async {
      await add(100, DateTime(2027));
      expect(CsvTable.parse(await backup.exportCsv(ws)).isMint, isTrue);
      expect(CsvTable.parse('Date,Title,Amount\n').isMint, isTrue);
      expect(CsvTable.parse('Date,Description,Amount\n').isMint, isFalse);
      expect(CsvTable.parse('Date,Type,Description,Amount\n2027-01-01,Debit,Shop,5\n2027-01-02,Credit,Pay,9').isMint, isFalse);
      expect(CsvTable.parse('Date,Type,Title,Amount\n2027-01-01,Expense,Shop,5\n2027-01-02,debtIn,Ali,9').isMint, isTrue);
    });

    test('a bank statement with lines above the headings, debit, credit and tabs', () {
      const csv = 'Statement\tAhmed\n\n'
          'Transaction Date\tDescription\tDebit\tCredit\tBalance\n'
          '13/01/2027\tCARREFOUR\t1,250.50\t\t100\n'
          '01/02/2027\tSALARY\t\tEGP 20,000.00\t200\n'
          '02/02/2027\tFEE\t0.00\t\t200\n'
          'Total\t\t1\t1\t\n';
      final t = CsvTable.parse(csv);
      final m = t.guess();
      expect(t.dayFirst(m.columns[CsvField.date]), isTrue);
      final r = t.read(m);
      expect([for (final (_, x) in r.rows) x.take(4)], [
        ['2027-01-13T00:00', 'expense', 'CARREFOUR', '1250.500'],
        ['2027-02-01T00:00', 'income', 'SALARY', '20000.000'],
      ]);
      expect(r.problems, ['Row 5: the amount "0.00" cannot be read', 'Row 6: the date "Total" cannot be read']);
    });

    test('the date order is found, or admitted unknown', () {
      bool? order(String a, String b) => CsvTable.parse('Date,Amount,X\n$a,1,x\n$b,1,x').dayFirst(0);
      expect(order('01/02/2027', '13/02/2027'), isTrue);
      expect(order('01/02/2027', '02/13/2027'), isFalse);
      expect(order('01/02/2027', '03/04/2027'), isNull);
      expect(order('13/02/2027', '02/13/2027'), isNull);
    });

    test('decimal commas, minus signs, brackets and currency words', () {
      List<(String, String)> amounts(List<String> cells) =>
          [for (final r in read('Date;Details;Amount\n${cells.map((c) => '2027-01-01;x;$c').join('\n')}')) (r[1], r[3])];
      // One clear decimal comma decides what 1.250 means.
      expect(amounts(['12,50', '1.250']), [('expense', '12.500'), ('expense', '1250.000')]);
      expect(amounts(['1,250', '12.50']), [('expense', '1250.000'), ('expense', '12.500')]);
      expect(amounts(['-5', '7', '(5)', '5-', '5 DR', '7 CR', '−5', '-.5']), [
        ('expense', '5.000'), ('income', '7.000'), ('expense', '5.000'), ('expense', '5.000'), //
        ('expense', '5.000'), ('income', '7.000'), ('expense', '5.000'), ('expense', '0.500'),
      ]);
      expect(amounts(['ج.م.500', '٥٠٠ جنيه', 'EGP 5']), [('expense', '500.000'), ('expense', '500.000'), ('expense', '5.000')]);
      expect(amounts(['1 or 2', 'abc']), isEmpty);
    });

    test('swapping turns charges listed as positive back into spending', () {
      final t = CsvTable.parse('Date,Details,Amount\n2027-01-01,Shop,100\n2027-01-02,Refund,-20');
      final g = t.guess();
      expect([for (final (_, r) in t.read(CsvMapping(g.columns, swap: true)).rows) r[1]], ['expense', 'income']);
      expect([for (final (_, r) in t.read(g).rows) r[1]], ['income', 'expense']);
    });

    test('a file without headings and an amount beside a DR/CR mark', () {
      final t = CsvTable.parse('2027-01-01,Shop,100\n2027-01-02,Cafe,20');
      expect((t.hasHeader, t.header.first, t.data.length), (false, 'Column 1', 2));
      expect(t.guess().columns, {CsvField.date: 0});
      expect(CsvTable.parse('Date,Amount,Debit/Credit\n2027-01-01,1,DR').guess().columns,
          {CsvField.date: 0, CsvField.amount: 1});
    });

    test('a mapping is remembered, and a damaged one is forgotten', () {
      const m = CsvMapping({CsvField.date: 0, CsvField.debit: 2}, dayFirst: false, swap: true, accountId: 7);
      final back = CsvMapping.fromJson(m.toJson(), 3)!;
      expect(back.columns, m.columns);
      expect((back.dayFirst, back.swap, back.accountId), (false, true, 7));
      for (final (text, width) in [(m.toJson(), 2), ('{', 3), ('{"columns":{"x":1}}', 3), (null, 3)]) {
        expect(CsvMapping.fromJson(text, width), isNull);
      }
    });

    test('mapped rows go through the same checks as any import', () async {
      const csv = 'Date;Details;Amount;Currency;Category\n'
          '13/01/2027;Lunch;-120,50;L.E.;Eating out\n'
          '14/01/2027;Hotel;-10;GBP;\n'
          '15/01/2027;Pay;500;;\n';
      final t = CsvTable.parse(csv);
      Future<CsvImport> preview() => backup.previewRows(CsvTable.readHeader, t.read(t.guess()).rows, ws, cash, egp);
      final r = await preview();
      expect(r.problems, ['Row 3: no exchange rate for GBP']);
      await backup.saveCsv(r);
      final lunch = (await all(TxFilter(title: titleKey('Lunch')))).single;
      expect((lunch.amount, lunch.currency, lunch.categoryId, lunch.date), (12050, 'EGP', cats['food'], DateTime(2027, 1, 13)));
      expect((await preview()).duplicates, 2);
    });
  });

  group('export', () {
    test('CSV keeps to its dates', () async {
      await add(100, DateTime(2027, 1, 31, 23, 59), title: 'Before');
      await add(100, DateTime(2027, 2, 1), title: 'In');
      await add(100, DateTime(2027, 3, 1), title: 'After');
      final csv = await backup.exportCsv(ws, from: DateTime(2027, 2), to: DateTime(2027, 3));
      expect((csv.contains('In'), csv.contains('Before'), csv.contains('After')), (true, false, false));
    });

    test('the report escapes every text, loads nothing and reads right to left in Arabic', () async {
      const evil = '<script>alert(1)</script>"&\'<img src=x>';
      await add(12345, DateTime(2027, 2, 1), title: evil, category: 'food');
      await add(100, DateTime(2027, 2, 2), currency: 'EUR');
      final list = await all();
      String build() => reportHtml(
          txns: list, categories: {cats['food']!: evil}, accounts: {cash.id: evil}, rates: egp,
          from: DateTime(2027, 2), to: DateTime(2027, 2, 28), madeOn: DateTime(2027, 3));
      final html = build();
      expect(html, isNot(contains('<script')));
      expect(html, isNot(contains('<img')));
      expect(html, isNot(matches(RegExp(r'https?:|src=[^x]|@import|url\('))));
      expect('&lt;script&gt;'.allMatches(html).length, greaterThan(4));
      expect(html, allOf(contains('EGP 123.45'), contains('EUR not included in totals'), contains('dir="ltr">\n')));
      useArabic = true;
      addTearDown(() => useArabic = false);
      expect(build(), allOf(contains('<html lang="ar" dir="rtl">'), contains('المصروفات حسب التصنيف')));
    });
  });

  group('screens', () {
    final now = DateTime.now();

    Future<void> seed() async {
      for (var i = 0; i < 12; i++) {
        final id = await add(123456789 + i, DateTime(now.year, now.month, now.day - i * 2, 9),
            title: 'A very long shop name number $i', category: ['food', 'coffee', 'home'][i % 3]);
        if (i == 0) await db.ledgerDao.setPhoto(id, _png);
      }
      await add(100, now, currency: 'EUR', title: 'Euros');
      await add(900000000, DateTime(now.year, now.month, now.day - 1), type: TxType.income, title: 'Salary');
      await db.planningDao.saveBudgetGroup(ws, 'Eating', {cats['food']!, cats['coffee']!}, 40000, 80);
      await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
          workspaceId: ws, title: 'Gym', type: TxType.expense, amount: 100, currency: 'EGP', accountId: cash.id,
          frequency: Frequency.monthly, startDate: DateTime(now.year, now.month, now.day + 2)));
    }

    Future<void> start(WidgetTester tester, Widget home, {bool arabic = false, double scale = 1.5}) async {
      tester.view
        ..physicalSize = const Size(360, 740)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      useArabic = arabic;
      addTearDown(() => useArabic = false);
      await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(_Unlocked.new)],
        child: MaterialApp(
          theme: mintTheme(Brightness.light),
          builder: (_, child) => Directionality(textDirection: arabic ? TextDirection.rtl : TextDirection.ltr, child: child!),
          // The settings load before any screen does, as in the app.
          home: Consumer(builder: (_, ref, _) => ref.watch(settingsReadyProvider).hasValue ? home : const SizedBox()),
        ),
      ));
      await tester.pumpAndSettle();
    }

    // Database work ends outside the test's fake clock, in several hops.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pumpAndSettle();
      }
    }

    Future<void> scrollAll(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
        await tester.pumpAndSettle();
      }
    }

    setUpAll(() async {
      final font = FontLoader('Readex Pro');
      for (final w in ['400Regular', '600SemiBold', '700Bold']) {
        font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
      }
      await font.load();
    });

    for (final arabic in [false, true]) {
      for (final (name, page) in const <(String, Widget)>[
        ('week', WeekScreen()), ('year', YearScreen()), ('range', RangeReportScreen()), ('insights', Scaffold(body: BudgetsScreen())), //
      ]) {
        testWidgets('$name fits with large text${arabic ? ' in Arabic' : ''}', (tester) async {
          await tester.runAsync(seed);
          await start(tester, page, arabic: arabic);
          expect(find.textContaining('EUR'), findsWidgets);
          await scrollAll(tester);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }

    testWidgets('a report row opens its transactions', (tester) async {
      await tester.runAsync(seed);
      await start(tester, const RangeReportScreen(), scale: 1);
      await tester.tap(find.text('Title'));
      await tester.pumpAndSettle();
      final row = find.text('A very long shop name number 0');
      await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(TransactionsScreen), findsOneWidget);
      expect(find.text('1 items'), findsOneWidget);
      expect(find.byType(TxnTile), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('chosen transactions are deleted after asking', (tester) async {
      await tester.runAsync(seed);
      await start(tester, const Scaffold(body: TransactionsScreen()));
      expect(find.bySemanticsLabel(RegExp('Has a receipt')), findsOneWidget);
      await tester.tap(find.byTooltip('Choose several'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TxnTile).first);
      await tester.tap(find.byType(TxnTile).at(1));
      await tester.pumpAndSettle();
      expect(find.text('2 chosen'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 transactions?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('2 chosen'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await settle(tester);
      expect(find.byTooltip('Stop choosing'), findsNothing);
      await tester.runAsync(() async => expect(await all(), hasLength(12)));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the filter sheet narrows by amount and receipt', (tester) async {
      await tester.runAsync(seed);
      await start(tester, const Scaffold(body: TransactionsScreen()));
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      Future<void> tapText(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.widgetWithText(TextField, 'Amount from'), '5');
      await tester.enterText(find.widgetWithText(TextField, 'Amount to'), '3');
      await tapText('Show results');
      expect(find.text('The first amount must be the smaller one.'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Amount to'), '');
      await tapText('With receipt');
      await tapText('Show results');
      expect(find.byType(TxnTile), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a budget over several categories is made in the sheet', (tester) async {
      await start(tester, const Scaffold(body: SingleChildScrollView(child: BudgetSheet())));
      await tester.tap(find.text('Whole month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Several categories together').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Eating');
      await tester.enterText(find.widgetWithText(TextField, 'Monthly limit'), '500');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Choose the categories this budget covers.'), findsOneWidget);
      await tester.ensureVisible(find.text('Coffee'));
      await tester.tap(find.text('Coffee'));
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await settle(tester);
      await tester.runAsync(() async {
        final b = (await db.planningDao.watchBudgets(ws).first).single;
        expect((b.name, b.amount), ('Eating', 50000));
        expect(await db.planningDao.watchBudgetGroups().first, {b.id: {cats['coffee']}});
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a photo from the camera is shrunk, its file deleted, and saved with the transaction', (tester) async {
      final file = File('${Directory.systemTemp.path}/mint_insights_camera.jpg');
      await tester.runAsync(() async {
        await add(100, now, title: 'Shoes');
        await file.writeAsBytes([1]);
      });
      final messenger = tester.binding.defaultBinaryMessenger;
      const camera = MethodChannel('mint/camera'), native = MethodChannel('mint/native');
      messenger.setMockMethodCallHandler(camera, (_) async => file.path);
      messenger.setMockMethodCallHandler(native, (_) async => base64Decode(_png));
      addTearDown(() => messenger
        ..setMockMethodCallHandler(camera, null)
        ..setMockMethodCallHandler(native, null));
      final Txn t = (await tester.runAsync(all))!.single;
      await start(tester, Scaffold(body: QuickEntrySheet(edit: t)));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await settle(tester);
      }

      await tap(find.text('More options'));
      await tap(find.text('Take a photo'));
      expect(file.existsSync(), isFalse);
      expect(find.text('Change photo'), findsOneWidget);
      await tap(find.bySemanticsLabel('Receipt photo, open full size'));
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tap(find.text('Save'));
      await tester.runAsync(() async => expect(await db.ledgerDao.photo(t.id), _png));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a phone without a camera app says so', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('mint/camera'), (_) async => throw PlatformException(code: 'no_camera'));
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('mint/camera'), null));
      await start(tester, Scaffold(body: PhotoField(null, (_) => fail('no photo'))));
      await tester.tap(find.text('Take a photo'));
      await tester.pumpAndSettle();
      expect(find.text('The camera could not be opened. Choose a photo instead.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a bank file is mapped, imported and remembered', (tester) async {
      const csv = 'Booked,Details,Sum\n13/01/2027,Lunch,-10\n14/01/2027,Pay,50\n';
      await start(tester, Scaffold(body: ImportScreen(csv, const {})), arabic: false);
      // The date is found by its look. The amount has to be chosen.
      expect(find.text('Found in the file: the day comes first.'), findsOneWidget);
      Future<void> tap(Finder f) async {
        await tester.scrollUntilVisible(f, 100, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(DropdownButtonFormField<int?>, 'Amount'));
      await tester.tap(find.text('Sum').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Continue'), 100, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('2 rows can be read'), findsOneWidget);
      await tap(find.text('Continue'));
      await settle(tester);
      expect(find.text('Import 2 transactions?'), findsOneWidget);
      await tester.tap(find.text('Import'));
      await settle(tester);
      await tester.runAsync(() async {
        expect({for (final t in await all()) (t.title, t.type, t.amount)},
            {('Lunch', TxType.expense, 1000), ('Pay', TxType.income, 5000)});
        final saved = await db.settingsDao.readSettings();
        final table = CsvTable.parse(csv);
        expect(CsvMapping.fromJson(saved[table.settingKey], 3)!.columns[CsvField.amount], 2);
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the export sheet gives whole days', (tester) async {
      ExportChoice? choice;
      await start(tester, Scaffold(body: ExportSheet((c) => choice = c)));
      await tester.tap(find.text('Report to print'));
      await tester.ensureVisible(find.text('Last year'));
      await tester.tap(find.text('Last year'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose where to save'));
      expect(choice, (from: DateTime(now.year - 1), to: DateTime(now.year), report: true));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
