import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/services/capture.dart';
import 'package:mint/services/text_parser.dart';

import 'helpers.dart';

/// What the audit before 1.9 found.
void main() {
  late MintDatabase db;
  late LedgerRepository ledger;
  late PlanningRepository planning;
  late int ws;
  late Account cash, card;
  const egp = Rates('EGP', {'USD': 50});
  final day = DateTime(2027, 3, 10, 14);

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    planning = PlanningRepository(db, ledger);
    ws = await db.ws();
    cash = await db.cash(ws);
    card = await db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'Card', type: AccountType.card, currency: 'EGP',
        openingBalance: const Value(-1200000), creditLimit: const Value(5000000))));
  });
  tearDown(() => db.close());

  Future<List<Txn>> txns() => db.ledgerDao.watchTransactions(ws).first;
  DebtsCompanion plan({int principal = 1200000}) => DebtsCompanion.insert(
      workspaceId: ws, title: 'Fridge', direction: DebtDirection.owedByMe, principal: principal, currency: 'EGP',
      isInstallment: const Value(true), installments: const Value(12), firstDue: Value(DateTime(2027, 4)), cardId: Value(card.id));

  test('deleting an installment plan leaves the card as it was before', () async {
    await planning.addDebt(plan(), inBalance: true, date: day, rates: egp);
    expect(await db.balance(card), 0);
    final d = await db.select(db.debts).getSingle();
    await planning.payDebt(d, 100000, account: await db.ledgerDao.account(card.id), date: DateTime(2027, 4), rates: egp);
    await planning.deleteDebt(d.id);
    expect(await db.balance(card), -1200000);
    expect(await txns(), isEmpty);
  });

  test('a new total, or taking the card off, moves only what is not charged yet', () async {
    await planning.addDebt(plan(), inBalance: true, date: day, rates: egp);
    var d = await db.select(db.debts).getSingle();
    Future<void> save({int principal = 1200000, int? cardId}) => planning.saveDebt(d,
        title: 'Fridge', principal: principal, installments: 12, firstDue: d.firstDue, fees: 0, note: '', cardId: cardId, rates: egp);
    await save(principal: 1300000, cardId: card.id);
    d = await db.select(db.debts).getSingle();
    expect((await db.balance(card), d.corrected), (100000, 1300000));
    await planning.payDebt(d, 300000, account: await db.ledgerDao.account(card.id), date: DateTime(2027, 4), rates: egp);
    await save(principal: 1300000);
    expect(await db.balance(card), -1200000);
  });

  test('a purchase replaced by its installments comes back with their deletion', () async {
    final id = await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 1200000, currency: 'EGP', account: card, date: day, title: 'Fridge', rates: egp);
    await planning.addDebt(plan(), replaces: {id}, date: day, rates: egp);
    expect(await txns(), isEmpty);
    await planning.deleteDebt((await db.select(db.debts).getSingle()).id);
    final t = (await txns()).single;
    expect((t.title, t.amount, t.date, await db.balance(card)), ('Fridge', 1200000, day, -2400000));
  });

  test('it comes back with its parts, tags and receipt', () async {
    final food = (await db.select(db.categories).get()).first.id;
    final home = await db.into(db.tags).insert(TagsCompanion.insert(workspaceId: ws, name: 'Home'));
    final id = await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 1200000, currency: 'EGP', account: card, date: day, title: 'Fridge',
        parts: [(categoryId: food, amount: 200000)], tags: {home}, rates: egp);
    await db.ledgerDao.setPhoto(id, 'abc');
    await planning.addDebt(plan(), replaces: {id}, date: day, rates: egp);
    expect(await db.select(db.txnPhotos).get(), isEmpty);
    await planning.deleteDebt((await db.select(db.debts).getSingle()).id);
    final back = (await txns()).single.id;
    final part = await db.select(db.txnParts).getSingle(), tag = await db.select(db.txnTags).getSingle();
    final photo = await db.select(db.txnPhotos).getSingle();
    expect((part.txnId, part.categoryId, part.amount), (back, food, 200000));
    expect((tag.txnId, photo.txnId, photo.jpeg), (back, back, 'abc'));
  });

  test('changing the base currency and back keeps what was spent', () async {
    final usd = await db.ledgerDao.account(await db.into(db.accounts).insert(
        AccountsCompanion.insert(workspaceId: ws, name: 'Dollars', type: AccountType.bank, currency: 'USD')));
    await ledger.saveTxn(workspaceId: ws, type: TxType.expense, amount: 100, currency: 'USD', account: usd, date: day, rates: egp);
    await db.settingsDao.setRate('USD', 30);
    await db.keepOldRates(DateTime(2027, 5));
    final settings = SettingsRepository(db);
    await settings.changeBaseCurrency(const Rates('EGP', {'USD': 50}), 'USD');
    await settings.changeBaseCurrency(const Rates('USD', {'EGP': 1 / 50}), 'EGP');
    expect(Summary(await txns(), egp).expense, 3000);
  });

  test('past spending in dollars does not move with the rate', () async {
    await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 10000, currency: 'USD', account: cash, date: day, rates: egp);
    final usd = await db.ledgerDao.account(await db.into(db.accounts).insert(
        AccountsCompanion.insert(workspaceId: ws, name: 'Dollars', type: AccountType.bank, currency: 'USD')));
    await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 10000, currency: 'USD', account: usd, date: day, rates: egp);
    const now = Rates('EGP', {'USD': 60});
    int spent(List<Txn> all, Rates r) => Summary(all, r).expense;
    expect(spent(await txns(), now), 500000 + 600000);
    await db.settingsDao.setRate('USD', 50);
    await db.keepOldRates(DateTime(2027, 4));
    expect(spent(await txns(), now), 1100000, reason: 'a month to correct the rate');
    await db.keepOldRates(DateTime(2027, 5));
    expect(spent(await txns(), now), 1000000);
    // Kept by an edit, and carried over to another base currency.
    final t = (await txns()).firstWhere((t) => t.accountId == usd.id);
    await ledger.saveTxn(
        id: t.id, workspaceId: ws, type: t.type, amount: 20000, currency: 'USD', account: usd, date: t.date, rates: now);
    expect(spent(await txns(), now), 1500000);
    await db.settingsDao.setRate('EUR', 60);
    await SettingsRepository(db).changeBaseCurrency(const Rates('EGP', {'USD': 60, 'EUR': 60}), 'EUR');
    expect(spent(await txns(), const Rates('EUR', {'USD': 1, 'EGP': 1 / 60})), 25000);
  });

  test('a CSV with the same coffee twice adds the one that is missing', () async {
    Future<int> coffee() => ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 5000, currency: 'EGP', account: cash, date: day, title: 'Coffee', rates: egp);
    await coffee();
    final second = await coffee();
    final backup = BackupService(db), csv = await backup.exportCsv(ws);
    await ledger.deleteTxns([second]);
    final result = await backup.previewCsv(csv, ws, cash, egp);
    expect((result.rows.length, result.duplicates), (1, 1));
  });

  test('"debited from your balance" is an amount, "your balance is" is not', () {
    for (final body in ['تم الخصم من رصيدك مبلغ 100 جنيه', 'Your balance was debited with EGP 100']) {
      expect(parseBankSms(body)?.amount, 10000, reason: body);
    }
    expect(parseBankSms('تم الشراء بالبطاقة. رصيدك المتاح 900 جنيه'), isNull);
    expect(parseBankSms('Purchase done. Available balance after debit EGP 900'), isNull);
  });

  test('a message about the whole bill matches a cost shared with others', () async {
    await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 30000, currency: 'EGP', account: card, date: day, rates: egp);
    for (final name in ['Mona', 'Ali']) {
      await planning.addDebt(
          DebtsCompanion.insert(
              workspaceId: ws, title: name, direction: DebtDirection.owedToMe, principal: 30000, currency: 'EGP'),
          account: card, date: day, rates: egp);
    }
    final c = readCaptures(
      items: [SmsItem(key: 'a', sender: 'CIB', body: 'Your card was charged EGP 900 at Zooba', date: day, status: SmsStatus.pending)],
      accounts: await db.ledgerDao.watchAccounts(ws).first, rules: const [], txns: await txns(),
    ).single;
    expect(c.isDuplicate, isTrue);
  });

  test('zakat paid in parts is off what is still due', () async {
    await db.settingsDao.put('zakatDue', DateTime(2027, 6).toIso8601String());
    await planning.payZakat(ws, 500000, 'EGP', cash, date: day, yearDone: false, due: DateTime(2027, 6), rates: egp);
    expect(AppSettings(await db.settingsDao.readSettings()).zakatPaid, {(await txns()).single.id});
    Zakat zakat(int balance, int paid) => Zakat(
        accounts: [cash], balances: {cash.id: balance}, assets: const [], debts: const [], circles: const [], rates: egp,
        goldPrice: 100000, skip: const {}, paid: paid);
    expect(zakat(40000000, 0).due, 1000000);
    expect(zakat(39500000, 500000).due, 500000);
    await planning.payZakat(ws, 500000, 'EGP', cash, date: day, yearDone: true, due: DateTime(2027, 6), rates: egp);
    expect(AppSettings(await db.settingsDao.readSettings()).zakatPaid, isEmpty);
  });
}
