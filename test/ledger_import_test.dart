import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/services/backup/csv_mapping.dart';
import 'package:mint/services/backup/ledger_import.dart';

import 'helpers.dart';

/// Laid out as the app that writes these files does.
String file(List<String> rows, {String scope = 'All time'}) => [
      'Scope,$scope', 'Total Spent,370', 'Total Income,9000', //
      'Total Transfers,1000,,,,,(between your own accounts — not counted in Total Spent)',
      'Credit Card Payments,300,,,,,(paying off your own card — not counted in Total Spent)',
      'ATM Withdrawals,500,,,,,(cash withdrawn from your accounts — not counted in Total Spent)',
      'Saved to Goals,0,,,,,(moved to savings goals — not counted in Total Spent)', 'Net (Income − Spent),8630', '',
      'Date,Description,Amount,Currency,Account,Category,Type,Hint,Transfer ID,Counted', ...rows,
    ].join('\r\n');

final rows = [
  '2026-11-01,Initial Balance,1000,EGP,CIB,Balance Adjustment,Adjustment,,,Yes',
  '2026-11-01,Initial Balance,200,EGP,Cash,Balance Adjustment,Adjustment,,,Yes',
  '2026-11-02,November pay,9000,EGP,CIB,Salary,Income,,,Yes',
  '2026-11-03,"Koshary, large",70.5,EGP,Cash,Food,Expense,Abou Tarek,,Yes',
  '2026-11-04,Petrol,300,EGP,Visa card,Fuel,Expense,,,Yes',
  '2026-11-05,,500,EGP,CIB,ATM Withdrawal,ATM out,,g1,Yes',
  '2026-11-05,,500,EGP,Cash,ATM Withdrawal,ATM in,,g1,Yes',
  '2026-11-06,,20,USD,Dollars,Between accounts,Transfer in,,g2,Yes',
  '2026-11-06,To dollars,1000,EGP,CIB,Between accounts,Transfer out,,g2,Yes',
  '2026-11-07,Card bill,300,EGP,Visa card,Credit Card Settlement,Card Payment,,,Yes',
  '2026-11-07,Card bill,300,EGP,CIB,Credit Card Settlement,Card Payment,,,Yes',
  '2026-11-08,Lent out,100,EGP,CIB,Other,Expense,,,No',
  '2026-11-09,Correction,-50,EGP,Cash,Balance Adjustment,Adjustment,,,Yes',
  '2026-11-10,Shirt back,40,EGP,CIB,Refund,Refund,,,Yes',
  '2026-11-11,No account,15,,,Coffee,Expense,,,Yes',
];

void main() {
  late MintDatabase db;
  late int ws;
  setUp(() async => ws = await (db = await openTestDb()).ws());
  tearDown(() => db.close());

  Future<LedgerImport> read(String text) => LedgerImport.read(db, ws, CsvTable.parse(text), 'EGP');
  Future<Map<String, int>> balances() async {
    final b = await db.ledgerDao.watchBalances(ws).first;
    return {for (final a in await db.ledgerDao.watchAccounts(ws).first) a.name: b[a.id]!};
  }

  const expected = {'Cash': 57950, 'CIB': 814000, 'Visa card': 0, 'Dollars': 2000};

  test('only whole-ledger files are taken for one', () {
    expect(LedgerImport.fits(CsvTable.parse(file(rows))), isTrue);
    expect(LedgerImport.fits(CsvTable.parse('Date,Description,Amount\n2027-01-01,x,1')), isFalse);
  });

  test('accounts, balances, transfers and categories come over', () async {
    final ledger = await read(file(rows));
    expect((ledger.problems.length, ledger.period, ledger.count, ledger.duplicates), (0, null, 9, 0));
    expect({for (final a in ledger.fresh) a.name: a.balance}, expected);
    await ledger.save();
    expect(await balances(), expected);

    final accounts = {for (final a in await db.ledgerDao.watchAccounts(ws).first) a.name: a};
    expect({for (final a in accounts.values) a.type},
        {AccountType.cash, AccountType.card, AccountType.bank});
    final categories = {for (final c in await db.ledgerDao.watchCategories(ws).first) c.id: c.name};
    final txns = {for (final t in await db.ledgerDao.watchTransactions(ws).first) t.title: t};
    expect(categories[txns['Koshary, large']!.categoryId], 'Eating out');
    expect(categories[txns['Petrol']!.categoryId], 'Fuel');
    expect((txns['Koshary, large']!.amount, txns['Koshary, large']!.note), (7050, 'Abou Tarek'));
    final card = txns['Card bill']!;
    expect((card.type, card.accountId, card.toAccountId),
        (TxType.transfer, accounts['CIB']!.id, accounts['Visa card']!.id));
    expect((txns['To dollars']!.amount, txns['To dollars']!.toAmount), (100000, 2000));
    // Not counted as spending, but gone from the account.
    expect((txns['Lent out']!.type, txns['Lent out']!.toAccountId), (TxType.transfer, null));
    expect(txns['No account']!.accountId, isNull);
  });

  test('a second import adds only what is new', () async {
    await (await read(file(rows))).save();
    final again = await read(file([...rows, '2026-11-12,Tea,10,EGP,Cash,Coffee,Expense,,,Yes']));
    expect((again.count, again.duplicates, again.adjustmentsLeft, again.fresh.length), (1, 9, 3, 0));
    await again.save();
    expect(await balances(), {...expected, 'Cash': 56950});
  });

  test('the same row twice in a day is two purchases', () async {
    const tea = '2026-11-12,Tea,10,EGP,Cash,Coffee,Expense,,,Yes';
    await (await read(file([tea]))).save();
    final again = await read(file([tea, tea]));
    expect((again.count, again.duplicates), (1, 1));
  });

  test('a card payment keeps its direction in a file for part of the time', () async {
    const part = [
      '2026-11-04,Fees,900,EGP,CIB,Other,Expense,,,Yes', '2026-11-04,Petrol,300,EGP,Visa card,Fuel,Expense,,,Yes', //
      '2026-11-07,Bill,300,EGP,CIB,Credit Card Settlement,Card Payment,,,Yes',
      '2026-11-07,Bill,300,EGP,Visa card,Credit Card Settlement,Card Payment,,,Yes',
      '2026-11-08,Rest,50,EGP,CIB,Credit Card Settlement,Card Payment,,,Yes',
    ];
    final ledger = await read(file(part, scope: 'Last 30 days'));
    expect({for (final a in ledger.fresh) a.name: a.balance}, {'CIB': -125000, 'Visa card': 0});
  });

  test('uncounted rows without an ID stay apart', () async {
    final ledger = await read(file([
      '2026-11-08,Lent,100,EGP,CIB,Other,Expense,,,No', '2026-11-08,Paid back,100,EGP,Cash,Other,Income,,,No', //
    ]));
    expect(ledger.count, 2);
  });

  test('an account in use keeps its balance, one in another currency stays apart', () async {
    await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'CIB', type: AccountType.bank, currency: 'USD', openingBalance: const Value(700)));
    await (await read(file(rows, scope: 'Last 30 days'))).save();
    expect(await balances(), {...expected, 'CIB': 700, 'CIB (EGP)': 814000});
    expect((await read(file(rows, scope: 'Last 30 days'))).count, 0);
    expect((await read(file(rows, scope: 'Last 30 days'))).period, 'Last 30 days');
  });

  test('what is owned comes in as an asset, apart from the money', () async {
    const all = [
      '2026-11-01,Initial Balance,220000,EGP,NBE,Balance Adjustment,Adjustment,,,Yes',
      '2026-11-01,Initial Balance,2800000,EGP,شقة المعادي,Balance Adjustment,Adjustment,,,Yes',
      '2026-11-01,Initial Balance,650000,EGP,My car,Balance Adjustment,Adjustment,,,Yes',
      '2026-11-01,Initial Balance,5000,EGP,بيت التمويل الكويتي,Balance Adjustment,Adjustment,,,Yes',
      '2026-11-01,Initial Balance,70,EGP,Oddity,Balance Adjustment,Adjustment,,,Yes',
      '2026-11-05,Finishing,1000,EGP,NBE,Between accounts,Transfer out,,g1,Yes',
      '2026-11-05,Finishing,1000,EGP,شقة المعادي,Between accounts,Transfer in,,g1,Yes',
    ];
    final ledger = await read(file(all));
    expect({for (final a in ledger.fresh) a.name: a.asset}, {
      'NBE': null, 'شقة المعادي': AssetKind.property, 'My car': AssetKind.vehicle, 'بيت التمويل الكويتي': null, 'Oddity': null, //
    });
    ledger.setKind(ledger.accounts.firstWhere((a) => a.name == 'Oddity'), AssetKind.item);
    await ledger.save();
    expect(await balances(), {'Cash': 0, 'NBE': 21900000, 'بيت التمويل الكويتي': 500000});
    final assets = await db.planningDao.watchAssets(ws).first;
    expect({for (final a in assets) a.name: a.unitPrice}, {'شقة المعادي': 280100000, 'My car': 65000000, 'Oddity': 7000});

    final again = await read(file(all));
    expect((again.count, again.duplicates), (0, 1));
    await again.save();
    expect((await db.planningDao.watchAssets(ws).first).length, 3);
  });

  test('bad rows are told, not guessed', () async {
    final ledger = await read(file([
      'soon,x,1,EGP,CIB,Food,Expense,,,Yes', '2026-11-01,x,abc,EGP,CIB,Food,Expense,,,Yes', //
      '2026-11-01,x,1,EGP,CIB,Food,Barter,,,Yes', '2026-11-01,x,1,EGP,,Food,Transfer out,,,Yes',
    ]));
    expect((ledger.count, ledger.problems.length), (0, 4));
  });
}
