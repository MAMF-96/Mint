import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/daos/ledger_dao.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/insights.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/repositories/ledger_repository.dart';

import 'helpers.dart';

Matcher breaksRule(String text) =>
    throwsA(isA<RuleException>().having((e) => e.message, 'message', contains(text)));

void main() {
  late MintDatabase db;
  late LedgerRepository ledger;
  late int ws, food, cleaning;
  late Account cash;

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    ws = await db.ws();
    cash = await db.cash(ws);
    final all = await db.ledgerDao.watchCategories(ws).first;
    food = all.firstWhere((c) => c.icon == 'groceries').id;
    cleaning = all.firstWhere((c) => c.icon == 'laundry').id;
  });
  tearDown(() => db.close());

  Future<int> buy(int amount, {int? id, List<({int? categoryId, int amount})>? parts, Set<int>? tags, TxType type = TxType.expense}) =>
      ledger.saveTxn(
          id: id, workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: cash, categoryId: food,
          date: DateTime(2027, 1, 5), title: 'Carrefour', parts: parts, tags: tags, rates: egp);
  Future<List<Txn>> find([TxFilter f = const TxFilter()]) => db.ledgerDao.watchTransactions(ws, f).first;
  Future<List<Txn>> counted() async =>
      countedTxns(await find(), await db.ledgerDao.watchRefunds().first, await db.ledgerDao.watchParts().first);

  test('a split purchase counts in each category, once in all, and moves the balance once', () async {
    final id = await buy(100000, parts: [(categoryId: cleaning, amount: 30000)]);
    final s = Summary(await counted(), egp);
    expect(s.expense, 100000);
    expect(s.byCategory, {food: 70000, cleaning: 30000});
    expect((await db.ledgerDao.watchBalances(ws).first)[cash.id], -100000);
    expect(biggest(await counted(), egp, 5).single.amount, 100000);
    expect(slices(await counted(), egp, (t) => t.title).single.count, 1);
    expect((await find(TxFilter(categoryId: cleaning))).single.id, id);

    // Kept when something else is edited, and money that came back lowers every part.
    await buy(100000, id: id);
    await ledger.recordRefund((await find()).single, 50000, account: cash, date: DateTime(2027, 1, 6), rates: egp);
    expect(Summary(await counted(), egp).byCategory, {food: 35000, cleaning: 15000});
  });

  test('the parts stay below the whole, and go when they no longer apply', () async {
    await expectLater(buy(100000, parts: [(categoryId: cleaning, amount: 100000)]), breaksRule('less than'));
    expect(await find(), isEmpty);
    final id = await buy(100000, parts: [(categoryId: cleaning, amount: 30000)]);
    await expectLater(buy(20000, id: id), breaksRule('less than'));
    await ledger.setCategory(await find(), (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.id == cleaning));
    expect(await db.ledgerDao.watchParts().first, isEmpty);
    await buy(100000, id: id, parts: [(categoryId: cleaning, amount: 30000)]);
    await buy(100000, id: id, type: TxType.income);
    expect(await db.ledgerDao.watchParts().first, hasLength(1));
    await ledger.deleteTxn((await find()).single);
    expect(await db.ledgerDao.watchParts().first, isEmpty);
  });

  test('tags are found by name and in search, and are not made twice', () async {
    final trip = await ledger.tag(ws, 'مصيف 2027');
    expect(await ledger.tag(ws, ' مصيف 2027 '), trip);
    final id = await buy(5000, tags: {trip});
    await buy(7000);
    expect((await find(TxFilter(tagId: trip))).single.id, id);
    expect((await find(const TxFilter(query: 'مصيف'))).single.id, id);
    await buy(5000, id: id);
    expect(await db.ledgerDao.watchTxnTags().first, {id: {trip}});
    await buy(5000, id: id, tags: {});
    expect(await db.ledgerDao.watchTxnTags().first, isEmpty);
  });
}
