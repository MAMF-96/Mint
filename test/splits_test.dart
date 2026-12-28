import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/daos/ledger_dao.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/insights.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/screens/range_report_screen.dart';
import 'package:mint/screens/settings_screen.dart';
import 'package:mint/screens/transactions_screen.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/widgets/split_fields.dart';
import 'package:mint/widgets/theme.dart';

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
  Future<List<Txn>> txns([TxFilter f = const TxFilter()]) => db.ledgerDao.watchTransactions(ws, f).first;
  Future<List<Txn>> counted() async =>
      countedTxns(await txns(), await db.ledgerDao.watchRefunds().first, await db.ledgerDao.watchParts().first);

  test('a split purchase counts in each category, once in all, and moves the balance once', () async {
    final id = await buy(100000, parts: [(categoryId: cleaning, amount: 30000)]);
    final s = Summary(await counted(), egp);
    expect(s.expense, 100000);
    expect(s.byCategory, {food: 70000, cleaning: 30000});
    expect((await db.ledgerDao.watchBalances(ws).first)[cash.id], -100000);
    expect(biggest(await counted(), egp, 5).single.amount, 100000);
    expect(slices(await counted(), egp, (t) => t.title).single.count, 1);
    expect((await txns(TxFilter(categoryId: cleaning))).single.id, id);

    // Kept when something else is edited, and money that came back lowers every part.
    await buy(100000, id: id);
    await ledger.recordRefund((await txns()).single, 50000, account: cash, date: DateTime(2027, 1, 6), rates: egp);
    expect(Summary(await counted(), egp).byCategory, {food: 35000, cleaning: 15000});
  });

  test('the parts stay below the whole, and go when they no longer apply', () async {
    await expectLater(buy(100000, parts: [(categoryId: cleaning, amount: 100000)]), breaksRule('less than'));
    expect(await txns(), isEmpty);
    final id = await buy(100000, parts: [(categoryId: cleaning, amount: 30000)]);
    await expectLater(buy(20000, id: id), breaksRule('less than'));
    await ledger.setCategory(await txns(), (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.id == cleaning));
    expect(await db.ledgerDao.watchParts().first, isEmpty);
    await buy(100000, id: id, parts: [(categoryId: cleaning, amount: 30000)]);
    await buy(100000, id: id, type: TxType.income);
    expect(await db.ledgerDao.watchParts().first, hasLength(1));
    await ledger.deleteTxn((await txns()).single);
    expect(await db.ledgerDao.watchParts().first, isEmpty);
  });

  test('tags are found by name and in search, and are not made twice', () async {
    final trip = await ledger.tag(ws, 'مصيف 2027');
    expect(await ledger.tag(ws, ' مصيف 2027 '), trip);
    final id = await buy(5000, tags: {trip});
    await buy(7000);
    expect((await txns(TxFilter(tagId: trip))).single.id, id);
    expect((await txns(const TxFilter(query: 'مصيف'))).single.id, id);
    await buy(5000, id: id);
    expect(await db.ledgerDao.watchTxnTags().first, {id: {trip}});
    await buy(5000, id: id, tags: {});
    expect(await db.ledgerDao.watchTxnTags().first, isEmpty);
  });

  test('a CSV keeps the parts and the tags', () async {
    final trip = await ledger.tag(ws, 'Trip');
    await buy(100000, parts: [(categoryId: cleaning, amount: 30000)], tags: {trip});
    await buy(500);
    final backup = BackupService(db), csv = await backup.exportCsv(ws);
    expect((await backup.previewCsv(csv, ws, cash, egp)).duplicates, 2);
    await ledger.deleteTxns([for (final t in await txns()) t.id]);
    await ledger.deleteTag((await db.ledgerDao.watchTags(ws).first).single);
    await backup.saveCsv(await backup.previewCsv(csv, ws, cash, egp));
    expect(await txns(), hasLength(2));
    expect(Summary(await counted(), egp).byCategory, {food: 70500, cleaning: 30000});
    expect((await db.ledgerDao.watchTags(ws).first).single.name, 'Trip');
    expect(await db.ledgerDao.watchTxnTags().first, hasLength(1));
  });

  test('shares follow the amount, except those typed', () {
    final people = [PersonInput(), PersonInput()];
    shareEqually(people, 90000, 'EGP');
    expect([for (final p in people) p.amount.text], ['300', '300']);
    people.first
      ..amount.text = '100'
      ..typed = true;
    shareEqually(people, 90000, 'EGP');
    expect([for (final p in people) p.amount.text], ['100', '400']);
  });

  group('on screen', () {
  Future<void> open(WidgetTester tester, Widget child, {double scale = 1, bool page = false}) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: mintTheme(Brightness.light),
        home: Consumer(builder: (context, ref, _) {
          for (final p in [accountsProvider, balancesProvider, categoriesProvider, historyProvider, refundsProvider, partsProvider, txnTagsProvider, tagsProvider]) {
            ref.watch(p);
          }
          ref.watch(settingsProvider);
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: ref.watch(workspaceProvider) == null || ref.watch(historyProvider).value == null || ref.watch(categoriesProvider).value == null ||
                    ref.watch(refundsProvider).value == null || ref.watch(balancesProvider).value == null
                ? const SizedBox()
                : page ? child : Scaffold(body: child),
          );
        }),
      ),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

    Future<T> now<T>(WidgetTester tester, Future<T> Function() read) async => (await tester.runAsync(read)) as T;

    testWidgets('a dinner shared with a friend leaves my share as spending and theirs as money owed', (tester) async {
      await open(tester, const QuickEntrySheet());
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '900');
      await tap(tester, find.text('More options'));
      await tap(tester, find.text('Share the cost with others'));
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Mona');
      await tester.pumpAndSettle();
      expect(find.textContaining('Your share: EGP 450'), findsOneWidget);
      await tap(tester, find.text('Save'));
      final debt = (await now(tester, () => db.planningDao.watchDebts(ws).first)).single;
      expect((debt.title, debt.principal, debt.direction), ('Mona', 45000, DebtDirection.owedToMe));
      expect(Summary(await now(tester, () => counted()), egp).expense, 45000);
      expect(await now(tester, () => db.balance(cash)), -90000);
      await close(tester);
    });

    testWidgets('a part in another category and a new tag are saved, shown and kept by an edit', (tester) async {
      await open(tester, const QuickEntrySheet());
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '1000');
      await tap(tester, find.text('More options'));
      await tap(tester, find.text('Split between categories'));
      await tester.enterText(find.widgetWithText(TextField, 'Amount').last, '300');
      await tester.pumpAndSettle();
      expect(find.textContaining('700'), findsWidgets);
      await tap(tester, find.text('New tag'));
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Trip');
      await tap(tester, find.text('Save').last);
      await tap(tester, find.text('Save'));
      final t = (await now(tester, () => allTxns(db, ws))).single;
      expect((await now(tester, () => db.ledgerDao.watchParts().first)).single.amount, 30000);
      expect(await now(tester, () => db.ledgerDao.watchTxnTags().first), hasLength(1));

      await close(tester);
      await open(tester, const TransactionsScreen());
      expect(find.textContaining('#Trip'), findsOneWidget);
      await tap(tester, find.textContaining('#Trip'));
      expect(find.widgetWithText(TextField, '300'), findsOneWidget);
      await tap(tester, find.text('Save'));
      expect((await now(tester, () => db.ledgerDao.watchParts().first)).single.txnId, t.id);
      expect(await now(tester, () => db.ledgerDao.watchTxnTags().first), hasLength(1));

      await close(tester);
      await open(tester, const CategoriesScreen(), page: true);
      expect(find.text('Trip'), findsOneWidget);
      await close(tester);
      await open(tester, const RangeReportScreen(), page: true);
      await tap(tester, find.text('Tag'));
      expect(find.text('#Trip'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  });
}

Future<List<Txn>> allTxns(MintDatabase db, int ws) => db.ledgerDao.watchTransactions(ws).first;
