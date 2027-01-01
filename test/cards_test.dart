import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/brands.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/accounts_screen.dart';
import 'package:mint/screens/add_menu.dart';
import 'package:mint/screens/asset_sheets.dart';
import 'package:mint/screens/circle_sheets.dart';
import 'package:mint/screens/company_sheet.dart';
import 'package:mint/screens/plan_sheets.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/screens/refund_sheets.dart';
import 'package:mint/screens/sms_review_screen.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/fields.dart';
import 'package:mint/widgets/theme.dart';
import 'package:mint/widgets/txn_tile.dart';

import 'helpers.dart';

void main() {
  // No logo is found, and no test waits for one.
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('mint/logos'), (_) async => const <Object>[]));

  late MintDatabase db;
  late LedgerRepository ledger;
  late int ws;
  late Account cash, bank;

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    ws = await db.ws();
    cash = await db.cash(ws);
    bank = await db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'CIB', type: AccountType.bank, currency: 'EGP', openingBalance: const Value(1000000))));
  });
  tearDown(() => db.close());

  Future<int> add(TxType type, int amount, {String title = 'x', DateTime? date, Account? account, String currency = 'EGP', bool? uncounted}) =>
      ledger.saveTxn(workspaceId: ws, type: type, amount: amount, currency: currency, account: account ?? bank, title: title,
          date: date ?? DateTime.now(), uncounted: uncounted, rates: egp);
  Future<List<Txn>> txns() => db.ledgerDao.watchTransactions(ws).first;
  Future<Txn> txn(int id) async => (await txns()).firstWhere((t) => t.id == id);
  Future<Summary> summary() async => Summary(countedTxns(await txns(), await db.ledgerDao.watchRefunds().first), egp);
  Matcher rule(String text) => throwsA(isA<RuleException>().having((e) => e.message, 'message', contains(text)));

  group('refunds', () {
    test('lower the spending they pay back, in the balance once, and are not income', () async {
      final clothes = await add(TxType.expense, 70000, title: 'Clothes');
      await add(TxType.expense, 10000, title: 'Shirt');
      await ledger.recordRefund(await txn(clothes), 50000, account: bank, date: DateTime.now(), rates: egp);
      final s = await summary();
      expect((s.expense, s.income), (30000, 0));
      expect(await db.balance(bank), 1000000 - 70000 - 10000 + 50000);
      // Only what is left can come back.
      await expectLater(ledger.recordRefund(await txn(clothes), 20001, account: bank, date: DateTime.now(), rates: egp), rule('200 is left'));
      expect((await txns()).length, 3); // The refused one left nothing behind.
    });

    test('one payment back for several, the rest stays income', () async {
      final a = await add(TxType.expense, 70000), b = await add(TxType.expense, 10000);
      final back = await add(TxType.income, 90000);
      await ledger.linkRefund(await txn(back), {a: 70000, b: 5000});
      var s = await summary();
      expect((s.expense, s.income), (5000, 15000));
      await expectLater(ledger.linkRefund(await txn(back), {a: 70000, b: 20001}), rule('more than'));
      await expectLater(ledger.linkRefund(await txn(a), {b: 100}), rule('cannot be used'));
      s = await summary();
      expect((s.expense, s.income), (5000, 15000));
      await ledger.linkRefund(await txn(back), {});
      s = await summary();
      expect((s.expense, s.income), (80000, 90000));
    });

    test('a linked transaction keeps its kind and enough of its amount', () async {
      final a = await add(TxType.expense, 70000);
      await ledger.recordRefund(await txn(a), 50000, account: bank, date: DateTime.now(), rates: egp);
      Future<void> edit(TxType type, int amount) => ledger.saveTxn(
          id: a, workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: bank, date: DateTime.now(), rates: egp);
      await expectLater(edit(TxType.expense, 49999), rule('linked to a refund'));
      await expectLater(edit(TxType.income, 70000), rule('linked to a refund'));
      await edit(TxType.expense, 60000);
      expect((await summary()).expense, 10000);
      // Without the purchase, the money is income again.
      await ledger.deleteTxn(await txn(a));
      expect((await summary()).income, 50000);
    });

    test('survive a backup, and another currency is refused', () async {
      final a = await add(TxType.expense, 70000), usd = await add(TxType.income, 100, currency: 'USD');
      await expectLater(ledger.linkRefund(await txn(usd), {a: 100}), rule('cannot be used'));
      await ledger.recordRefund(await txn(a), 50000, account: bank, date: DateTime.now(), rates: egp);
      final backup = BackupService(db);
      await backup.restoreJson(await backup.exportJson());
      expect((await summary()).expense, 20000);
    });
  });

  test('a transaction left out moves the balance only', () async {
    final id = await add(TxType.expense, 5000, uncounted: true);
    await add(TxType.income, 7000, uncounted: true);
    final s = await summary();
    expect((s.expense, s.income, await db.balance(bank)), (0, 0, 1002000));
    // Editing without saying so keeps it.
    await ledger.saveTxn(id: id, workspaceId: ws, type: TxType.expense, amount: 6000, currency: 'EGP', account: bank,
        date: DateTime.now(), rates: egp);
    expect((await txn(id)).uncounted, isTrue);
  });

  test('an account left out of totals, and the main one', () async {
    await ledger.saveAccount(AccountsCompanion(id: Value(bank.id), excluded: const Value(true), isDefault: const Value(true)));
    var all = await db.ledgerDao.watchAccounts(ws).first;
    expect(all.first.id, bank.id);
    expect(moneyIn(all, {bank.id: 1000000, cash.id: 300}, egp).money, 300);
    await ledger.saveAccount(AccountsCompanion(id: Value(cash.id), isDefault: const Value(true)));
    all = await db.ledgerDao.watchAccounts(ws).first;
    expect([for (final a in all) (a.id, a.isDefault)], [(cash.id, true), (bank.id, false)]);
  });

  test('InstaPay takes 0.1%, from 0.5 to 20 pounds', () {
    expect([for (final a in [100, 50000, 500000, 2000000, 7000000]) instapayFee(a)], [50, 50, 500, 2000, 2000]);
  });

  test('what the bank says the bill is wins until the next one', () async {
    final today = DateTime(2026, 12, 10);
    Future<CardStatus> status(DateTime day) async {
      final card = (await db.ledgerDao.watchAccounts(ws).first).firstWhere((a) => a.type == AccountType.card);
      return CardStatus(card, await db.balance(card), await txns(), day);
    }

    await ledger.saveAccount(AccountsCompanion.insert(
        workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', openingBalance: const Value(-240000),
        creditLimit: const Value(800000), dueDay: const Value(15), statementDay: const Value(25),
        billAmount: const Value(60000), billClosed: Value(lastClosing(25, today))));
    var c = await status(today);
    expect((c.statementLeft, c.nextStatement, c.available, c.statementTold), (60000, 180000, 560000, true));
    await ledger.saveTxn(workspaceId: ws, type: TxType.transfer, amount: 60000, currency: 'EGP', account: bank, toAccount: c.card,
        date: today, rates: egp);
    c = await status(today);
    expect((c.statementLeft, c.nextStatement), (0, 180000));
    c = await status(DateTime(2027, 1, 2));
    expect((c.statementLeft, c.statementTold), (180000, false));
  });

  Future<void> open(WidgetTester tester, Widget child, {double scale = 1, bool page = false}) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: mintTheme(Brightness.light),
        home: Consumer(builder: (context, ref, _) {
          for (final p in [accountsProvider, balancesProvider, categoriesProvider, historyProvider, refundsProvider, pendingSmsProvider, captureRulesProvider]) {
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

  test('a CSV keeps what was left out of totals', () async {
    await add(TxType.expense, 5000, uncounted: true);
    final backup = BackupService(db);
    final csv = await backup.exportCsv(ws);
    await ledger.deleteTxns({for (final t in await txns()) t.id});
    await backup.saveCsv(await backup.previewCsv(csv, ws, cash, egp));
    expect((await txns()).single.uncounted, isTrue);
  });

  test('the forecast follows money into and out of an account left out of totals', () async {
    for (var d = 1; d <= 30; d++) {
      await add(TxType.expense, 100, account: cash, date: DateTime(2026, 5, 30 + d, 12));
    }
    await ledger.saveAccount(AccountsCompanion(id: Value(bank.id), excluded: const Value(true)));
    final today = DateTime(2026, 6, 30);
    Future<int> last(TxType type, Account from, [Account? to]) async {
      final id = await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
          workspaceId: ws, title: 'r', type: type, amount: 7000, currency: 'EGP', accountId: from.id, toAccountId: Value(to?.id),
          frequency: Frequency.monthly, startDate: today));
      return forecast(
          accounts: await db.ledgerDao.watchAccounts(ws).first, balances: {cash.id: 50000, bank.id: 9}, txns: await txns(),
          rates: egp, today: today, until: DateTime(2026, 7, 1), rules: await db.select(db.recurringRules).get(),
          upcoming: [Upcoming(UpcomingKind.recurring, id, 'r', today, 7000, 'EGP', isSpending: type.isExpense, incoming: type.isIncome)])!
          .line.last.$2;
    }

    expect(await last(TxType.expense, bank), 50000);
    expect(await last(TxType.income, bank), 50000);
    expect(await last(TxType.expense, cash), 43000);
    expect(await last(TxType.transfer, cash, bank), 43000);
    expect(await last(TxType.transfer, bank, cash), 57000);
  });

  test('the forecast takes the bill of a card without a limit out once, with what it pays for', () async {
    for (var d = 1; d <= 30; d++) {
      await add(TxType.expense, 100, account: cash, date: DateTime(2026, 5, 30 + d, 12));
    }
    final today = DateTime(2026, 6, 30);
    final visa = await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', statementDay: const Value(5), dueDay: const Value(20)));
    await db.into(db.recurringRules).insert(RecurringRulesCompanion.insert(
        workspaceId: ws, title: 'Netflix', type: TxType.expense, amount: 240, currency: 'EGP', accountId: visa,
        frequency: Frequency.monthly, startDate: DateTime(2026, 7, 2)));
    final accounts = await db.ledgerDao.watchAccounts(ws).first, rules = await db.select(db.recurringRules).get();
    final balances = {cash.id: 50000, visa: -1000}, until = DateTime(2026, 7, 21);
    final f = forecast(
        accounts: accounts, balances: balances, txns: await txns(), rates: egp, today: today, until: until, rules: rules,
        upcoming: upcomingItems(
            now: today, until: until, rules: rules, debts: [], accounts: accounts, balances: balances, txns: [], assets: []))!;
    // The 1,000 was due on 20 June, so it leaves today. Netflix leaves with the bill of 20 July.
    expect((f.line.first.$2, f.line.last.$2), (49000, 50000 - 20 * f.daily - 1240));
  });

  test('a schedule that cannot be read falls back to equal payments', () {
    expect([for (final t in ['', '2027-01-15', 'x:1', '2027-01-15:1,']) readSchedule(t)], everyElement(isEmpty));
  });

  testWidgets('a new credit card by what is left to spend', (tester) async {
    await open(tester, const AccountSheet());
    await tap(tester, find.text('Card'));
    await tap(tester, find.text('Credit card'));
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Visa');
    await tester.enterText(find.widgetWithText(TextField, 'What you owe now'), '2400');
    await tester.enterText(find.widgetWithText(TextField, 'Credit limit'), '8000');
    await tester.enterText(find.widgetWithText(TextField, 'Due day'), '15');
    await tester.enterText(find.widgetWithText(TextField, 'Statement day'), '25');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Left to spend'));
    expect(find.widgetWithText(TextField, '5600'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Left to spend now'), '5000');
    await tester.enterText(find.widgetWithText(TextField, 'Left to pay on the last bill (optional)'), '0');
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      final card = (await db.ledgerDao.watchAccounts(ws).first).firstWhere((a) => a.name == 'Visa');
      final today = dayOf(DateTime.now());
      expect((card.openingBalance, card.billAmount, card.billClosed), (-300000, 0, lastClosing(25, today)));
      final c = CardStatus(card, -300000, const [], today);
      expect((c.statementLeft, c.nextStatement), (0, 300000));
    });
    await close(tester);
  });

  testWidgets('editing a card without touching it changes nothing', (tester) async {
    late Account card;
    await tester.runAsync(() async => card = await db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', openingBalance: const Value(-12345), creditLimit: const Value(800000)))));
    await open(tester, AccountSheet(edit: card));
    expect(find.widgetWithText(TextField, '123.45'), findsOneWidget);
    await tap(tester, find.text('Left to spend'));
    expect(find.widgetWithText(TextField, '7876.55'), findsOneWidget);
    // A higher limit leaves more to spend, not more debt.
    await tester.enterText(find.widgetWithText(TextField, 'Credit limit'), '10000');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '9876.55'), findsOneWidget);
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async => expect(await db.balance(card), -12345));
    await close(tester);
  });

  testWidgets('money back from the expense, with the share on its row', (tester) async {
    late Txn t;
    await tester.runAsync(() async => t = await txn(await add(TxType.expense, 70000, title: 'Clothes')));
    await open(tester, RefundSheet(t));
    await tester.enterText(find.widgetWithText(TextField, '700'), '500');
    await tester.pumpAndSettle();
    expect(find.text('Your share: EGP 200'), findsOneWidget);
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async => expect((await summary()).expense, 20000));
    await close(tester); // Saving popped the only page.
    late List<Txn> all;
    await tester.runAsync(() async => all = await txns());
    await open(tester, Column(children: [for (final t in all) TxnTile(t)]));
    expect(find.textContaining('Your share: EGP 200'), findsOneWidget);
    expect(find.textContaining('Refund for Clothes'), findsOneWidget);
    await close(tester);
  });

  testWidgets('each transfer and a balance put right have their own picture', (tester) async {
    await tester.runAsync(() async {
      Future<int> account(String name, AccountType type) =>
          db.into(db.accounts).insert(AccountsCompanion.insert(workspaceId: ws, name: name, type: type, currency: 'EGP'));
      final from = await account('Main', AccountType.bank);
      for (final (title, to) in [('Settled', await account('Visa', AccountType.card)), ('Moved', await account('Box', AccountType.cash))]) {
        await add(TxType.expense, 5000, title: title);
        await (db.update(db.transactions)..where((t) => t.title.equals(title))).write(TransactionsCompanion(type: const Value(TxType.transfer), accountId: Value(from), toAccountId: Value(to)));
      }
      await add(TxType.expense, 100, title: adjustmentTitle);
      await (db.update(db.transactions)..where((t) => t.title.equals(adjustmentTitle))).write(const TransactionsCompanion(uncounted: Value(true)));
    });
    late List<Txn> all;
    await tester.runAsync(() async => all = await txns());
    await open(tester, Column(children: [for (final t in all) TxnTile(t)]));
    for (final look in ['💳', '↔️', '🧮']) {
      expect(find.text(look), findsOneWidget);
    }
    await close(tester);
  });

  testWidgets('income linked to several expenses, at twice the text size', (tester) async {
    late Txn back;
    await tester.runAsync(() async {
      await add(TxType.expense, 70000, title: 'Clothes');
      await add(TxType.expense, 10000, title: 'Shirt');
      back = await txn(await add(TxType.income, 75000, title: 'Ahmed'));
    });
    await open(tester, RefundLinkSheet(back), scale: 2);
    await tap(tester, find.text('Clothes'));
    await tap(tester, find.text('Shirt'));
    expect(find.text('EGP 0'), findsOneWidget, reason: 'nothing is left as income');
    await tap(tester, find.text('Shirt'));
    expect(find.text('EGP 50'), findsOneWidget, reason: 'left as income');
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      final s = await summary();
      expect((s.expense, s.income), (10000, 5000));
    });
    await close(tester);
  });

  testWidgets('an InstaPay transfer adds its fee', (tester) async {
    await open(tester, const QuickEntrySheet());
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '5000');
    await tester.pumpAndSettle();
    await tap(tester, find.text('More options'));
    expect(find.text('Sent with InstaPay'), findsNothing); // Cash.
    await tap(tester, find.text('Cash (EGP)'));
    await tap(tester, find.text('CIB (EGP)').last);
    await tap(tester, find.text('Sent with InstaPay'));
    expect(find.widgetWithText(TextField, 'Fee'), findsOneWidget);
    await tap(tester, find.text('Leave out of totals'));
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      expect([for (final t in await txns()) (t.title, t.amount, t.uncounted)], [('', 500500, true)]);
      expect(await db.balance(bank), 1000000 - 500500);
      expect((await summary()).expense, 500, reason: 'the fee was spent, whoever got the rest');
    });
    await close(tester);
    final t = (await tester.runAsync(txns))!.single;
    await open(tester, QuickEntrySheet(edit: t));
    expect(find.widgetWithText(TextField, '5000'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '6000');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      expect([for (final t in await txns()) (t.amount, t.fee)], [(600600, 600)]);
    });
    await close(tester);
    await open(tester, QuickEntrySheet(edit: (await tester.runAsync(txns))!.single));
    await tap(tester, find.text('Sent with InstaPay'));
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      expect([for (final t in await txns()) (t.amount, t.fee)], [(600000, 0)]);
      expect(await db.balance(bank), 400000);
    });
    await close(tester);
  });

  testWidgets('a refund asks what it paid back, and is taken off that spending', (tester) async {
    await tester.runAsync(() async {
      await add(TxType.expense, 70000, title: 'Clothes');
      await add(TxType.expense, 10000, title: 'Shirt');
    });
    await open(tester, Builder(builder: (context) => TextButton(
        onPressed: () => showSheet<void>(context, const QuickEntrySheet()), child: const Text('go'))));
    await tap(tester, find.text('go'));
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '500');
    await tap(tester, find.text('Category'));
    await tap(tester, find.text('Refund'));
    await tap(tester, find.text('Save'));
    expect(find.text('What did it pay back?'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Search by name or amount'), '700');
    await tester.pumpAndSettle();
    expect(find.text('Shirt'), findsNothing);
    await tap(tester, find.text('Clothes'));
    expect(find.text('Your share: EGP 200'), findsOneWidget);
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      final s = await summary();
      expect((s.expense, s.income), (30000, 0));
    });
    await close(tester);
  });

  testWidgets('the add button reaches accounts, subscriptions and the rest', (tester) async {
    await open(tester, Builder(builder: (context) => TextButton(
        onPressed: () => showSheet<void>(context, const QuickEntrySheet()), child: const Text('go'))));
    for (final (tab, item, form) in [('Accounts', 'Cash', AccountSheet), ('Plan', "Gam'eya", CircleSheet), ('What you own', 'Property', AssetSheet)]) {
      await tap(tester, find.text('go'));
      await tap(tester, find.text('More'));
      await tap(tester, find.text(tab));
      await tap(tester, find.text(item).last);
      expect(find.byType(form), findsOneWidget);
      expect(find.byType(QuickEntrySheet), findsNothing);
      await tap(tester, find.byTooltip('Close'));
    }
    await close(tester);
  });

  testWidgets('the title of a payment finds its logo by itself, but not a plain word or a person', (tester) async {
    final sent = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('mint/logos'), (call) async {
      sent.add((call.arguments as Map)['words']);
      return const <Object>[];
    });
    await open(tester, const QuickEntrySheet());
    Future<void> type(String title) async {
      await tester.enterText(find.widgetWithText(TextField, 'Title or merchant'), title);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    await type('Coffee');
    expect(sent, isEmpty);
    await type('Acme');
    expect(sent, ['Acme']);
    await type('Transfer Sara');
    expect(sent, ['Acme']);
    await close(tester);
  });

  testWidgets('a new account starts from its bank, or from a name typed', (tester) async {
    await open(tester, Builder(builder: (context) => TextButton(onPressed: () => showAddMenu(context), child: const Text('go'))));
    await tap(tester, find.text('go'));
    await tap(tester, find.text('Credit card'));
    await tester.enterText(find.widgetWithText(TextField, 'Search or type a name'), 'بنك مصر');
    await tester.pumpAndSettle();
    expect(find.text('CIB'), findsNothing);
    await tap(tester, find.text('Banque Misr'));
    expect(find.widgetWithText(TextField, 'Banque Misr'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Credit limit'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Credit limit'), '8000');
    await tester.enterText(find.widgetWithText(TextField, 'What you owe now'), '2400');
    await tester.pumpAndSettle();
    expect(find.text('EGP 5,600 left to spend of EGP 8,000.'), findsOneWidget);
    expect(find.text('All accounts'), findsNothing, reason: 'a debt on a card does not change the money');
    await tester.enterText(find.widgetWithText(TextField, 'Last 4 digits of the card and the account'), '1234');
    await tap(tester, find.text('Save'));
    expect(find.text('Banque Misr is added'), findsOneWidget);
    await tap(tester, find.text('Installments on this card'));
    expect(tester.widget<AccountField>(find.byWidgetPredicate((w) => w is AccountField && w.label == 'Installments are charged to')).selected, isNotNull);
    await tap(tester, find.byTooltip('Close'));
    await tap(tester, find.text('go'));
    await tap(tester, find.text('E-wallet'));
    await tester.enterText(find.widgetWithText(TextField, 'Search or type a name'), 'My pocket');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Use "My pocket"'));
    await tester.enterText(find.widgetWithText(TextField, 'Balance now'), '50');
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      final all = {for (final a in await db.ledgerDao.watchAccounts(ws).first) a.name: a};
      expect((all['Banque Misr']!.type, all['Banque Misr']!.creditLimit, all['Banque Misr']!.cardDigits), (AccountType.card, 800000, '1234'));
      expect((all['My pocket']!.type, all['My pocket']!.openingBalance), (AccountType.wallet, 5000));
    });
    await close(tester);
  });

  testWidgets('a bank leads to its certificate, and a home to its installments', (tester) async {
    await open(tester, Builder(builder: (context) => TextButton(onPressed: () => showAddMenu(context), child: const Text('go'))));
    await tap(tester, find.text('go'));
    await tap(tester, find.text('Bank account or debit card'));
    await tap(tester, find.text('NBE'));
    await tester.enterText(find.widgetWithText(TextField, 'Balance now'), '900');
    await tap(tester, find.text('Save'));
    await tap(tester, find.text('A certificate at this bank'));
    expect(find.widgetWithText(TextField, 'NBE certificate'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '1000');
    await tap(tester, find.text('Save'));
    await tap(tester, find.text('go'));
    await tap(tester, find.text('What you own'));
    await tap(tester, find.text('Property').last);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Flat');
    await tester.enterText(find.widgetWithText(TextField, 'Worth today'), '70000');
    await tap(tester, find.text('Save'));
    await tap(tester, find.text('Still paying for it?'));
    expect(find.byType(DebtSheet), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Flat'), findsOneWidget);
    await tester.runAsync(() async {
      final bank = (await db.ledgerDao.watchAccounts(ws).first).singleWhere((a) => a.name == 'NBE');
      final certificate = (await db.select(db.assets).get()).singleWhere((a) => a.kind == AssetKind.certificate);
      expect((certificate.name, certificate.accountId), ('NBE certificate', bank.id));
    });
    await close(tester);
  });

  testWidgets('an account is made from the form that needs it, which keeps what was typed', (tester) async {
    await open(tester, const QuickEntrySheet());
    await tester.enterText(find.byType(TextField).first, '75');
    await tap(tester, find.byType(AccountField));
    await tap(tester, find.text('New account'));
    await tap(tester, find.text('Cash').last);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Drawer');
    await tap(tester, find.text('Save').last);
    expect(find.byType(AccountSheet), findsNothing);
    expect(find.text('Drawer is added'), findsNothing);
    expect(find.descendant(of: find.byType(AccountField), matching: find.text('Drawer (EGP)')), findsOneWidget);
    expect(find.text('75'), findsOneWidget);
    await close(tester);
  });

  testWidgets('what is left to spend on a credit card never counts as money', (tester) async {
    late Account visa;
    await tester.runAsync(() async => visa = await db.ledgerDao.account(await ledger.saveAccount(AccountsCompanion.insert(
        workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', openingBalance: const Value(7000000)))));
    await open(tester, AccountSheet(edit: visa));
    await tap(tester, find.text('Credit card'));
    await tester.enterText(find.widgetWithText(TextField, 'Credit limit'), '100000');
    await tester.pumpAndSettle();
    expect(find.text('EGP 70,000 left to spend of EGP 100,000.'), findsOneWidget);
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      visa = await db.ledgerDao.account(visa.id);
      expect((visa.creditLimit, await db.balance(visa)), (10000000, -3000000));
      await ledger.moveOpening(visa, 10000000);
      visa = await db.ledgerDao.account(visa.id);
    });
    await close(tester);

    // Saved wrong before: it opens on what is left to spend, and is put right there.
    await open(tester, AccountSheet(edit: visa));
    expect(find.widgetWithText(TextField, '170000'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Left to spend now'), '70000');
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      expect(await db.balance(await db.ledgerDao.account(visa.id)), -3000000);
      // Each change is written down.
      final all = await db.ledgerDao.watchTransactions(ws).first;
      expect([for (final t in all) (t.title, t.type, t.amount, t.uncounted)],
          List.filled(2, ('Balance adjustment', TxType.expense, 10000000, true)));
    });
    await close(tester);
  });

  test('every bank and wallet offered has its own logo in both languages', () {
    addTearDown(() => useArabic = false);
    for (final arabic in [false, true]) {
      useArabic = arabic;
      for (final n in companiesFor(AccountType.card).values.expand((g) => g)) {
        expect(brandOf('{bank} certificate'.tr({'bank': n.tr()})), brandOf(n), reason: n.tr());
      }
    }
    useArabic = false;
    for (final type in AccountType.values) {
      final names = [for (final group in companiesFor(type).values) ...group];
      expect({for (final n in names) brandOf(n)}, hasLength(names.length));
      for (final n in names) {
        useArabic = true;
        expect(brandOf(n.tr()), brandOf(n), reason: n);
        useArabic = false;
        expect(brandOf(n), isNotNull, reason: n);
      }
    }
  });

  testWidgets('a form says what it will change before it is saved', (tester) async {
    late int before;
    await tester.runAsync(() async => before = (await db.ledgerDao.watchBalances(ws).first)[bank.id]!);
    Finder change(String from, String to) =>
        find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'CIB: from $from to $to');
    await open(tester, QuickEntrySheet(key: UniqueKey(), type: TxType.expense));
    await tap(tester, find.text('Cash (EGP)'));
    await tap(tester, find.text('CIB (EGP)').last);
    expect(find.text('After you save'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '300');
    await tester.pumpAndSettle();
    expect(change(formatMoney(before, 'EGP'), formatMoney(before - 30000, 'EGP')), findsOneWidget);
    await tap(tester, find.text('Income'));
    expect(change(formatMoney(before, 'EGP'), formatMoney(before + 30000, 'EGP')), findsOneWidget);
    await close(tester);

    await open(tester, QuickEntrySheet(key: UniqueKey(), type: TxType.expense, repeat: Frequency.monthly));
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '50');
    await tester.pumpAndSettle();
    expect(find.text('Added today.'), findsOneWidget);
    expect(find.text('EGP 600 a year.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('shortcuts name an installment plan, and keep a name typed by hand', (tester) async {
    await open(tester, const DebtSheet(installment: true));
    final name = find.widgetWithText(TextField, 'Who or what for');
    await tap(tester, find.text('Phone'));
    await tap(tester, find.text('valU'));
    expect(tester.widget<TextField>(name).controller!.text, 'Phone · valU');
    await tester.enterText(name, 'My phone');
    await tap(tester, find.text('Car'));
    expect(tester.widget<TextField>(name).controller!.text, 'My phone');
    await tap(tester, find.byTooltip('Less: Number of installments'));
    await tester.enterText(find.widgetWithText(TextField, 'Total amount'), '1100');
    await tester.pumpAndSettle();
    expect(find.text('11 payments.'), findsOneWidget);
    expect(find.text('You pay back EGP 1,100 in all.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a withdrawal chosen among the categories moves money to cash', (tester) async {
    await open(tester, const QuickEntrySheet());
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '300');
    await tap(tester, find.text('Category'));
    await tap(tester, find.text('ATM withdrawal'));
    await tap(tester, find.text('Save'));
    await tester.runAsync(() async {
      final t = (await txns()).single;
      expect((t.type, t.accountId, t.toAccountId, t.title), (TxType.transfer, bank.id, cash.id, 'ATM withdrawal'));
    });
    await close(tester);
  });

  testWidgets('a transfer asks where the money went', (tester) async {
    await open(tester, const QuickEntrySheet());
    Future<void> transfer(String answer) async {
      await tap(tester, find.text('Category'));
      await tester.enterText(find.widgetWithText(TextField, 'Search categories'), 'transfer');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Transfer').last);
      await tap(tester, find.text(answer));
    }

    await tap(tester, find.text('Cash (EGP)'));
    await tap(tester, find.text('CIB (EGP)').last);
    await transfer('To someone else');
    expect(find.text('Sent with InstaPay'), findsOneWidget, reason: 'without opening More options');
    expect(find.text('To account'), findsNothing);
    await tap(tester, find.byTooltip('Clear'));
    await transfer('Between my accounts');
    expect(find.text('To account'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a debt asks for the account with the logo of each, and may have none', (tester) async {
    await open(tester, const DebtSheet());
    await tap(tester, find.text('Do not change any balance'));
    final row = find.widgetWithText(ListTile, 'CIB (EGP)');
    expect(find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is Mark && w.name == 'CIB')), findsOneWidget);
    await tap(tester, row);
    expect(find.text('CIB (EGP)'), findsOneWidget);
    await tap(tester, find.text('CIB (EGP)'));
    await tap(tester, find.text('Do not change any balance'));
    expect(find.text('CIB (EGP)'), findsNothing);
    await close(tester);
  });

  testWidgets('new card digits are given to an account once', (tester) async {
    await tester.runAsync(() => db.settingsDao.addSms([
          SmsItemsCompanion.insert(key: 'a', sender: 'CIB', date: DateTime.now(), status: SmsStatus.pending,
              body: 'Your credit card ending with 4321 was charged for EGP 250.00 at Carrefour'),
        ]));
    await open(tester, const SmsReviewScreen(), page: true);
    await tap(tester, find.textContaining('ending in 4321'));
    await tap(tester, find.widgetWithText(ListTile, 'CIB').last);
    await tester.runAsync(() async => expect((await db.ledgerDao.account(bank.id)).cardDigits, '4321'));
    expect(find.textContaining('ending in 4321'), findsNothing);
    await close(tester);
  });

  testWidgets('the paying account is remembered, in Arabic', (tester) async {
    useArabic = true;
    addTearDown(() => useArabic = false);
    late Account card;
    await tester.runAsync(() async {
      await db.settingsDao.put('language', 'ar');
      card = await db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', openingBalance: const Value(-5000),
          creditLimit: const Value(800000), dueDay: const Value(15), statementDay: const Value(25))));
      await db.settingsDao.put('payFrom.${card.id}', '${bank.id}');
      expect(AppSettings(await db.settingsDao.readSettings()).payFrom(card.id), bank.id);
    });
    await open(tester, AccountPage(card.id), page: true);
    await tap(tester, find.text('البنك كاتب مبلغ فاتورة مختلف؟'));
    await tester.enterText(find.widgetWithText(TextField, 'مبلغ الفاتورة من البنك'), '٣٠');
    await tap(tester, find.text('حفظ'));
    await tester.runAsync(() async => expect((await db.ledgerDao.account(card.id)).billAmount, 3000));
    await close(tester);
  });
}
