import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';

import 'helpers.dart';

void main() {
  late MintDatabase db;
  late int ws;
  late PlanningRepository planning;
  late Account bank;
  setUp(() async {
    ws = await (db = await openTestDb()).ws();
    planning = PlanningRepository(db, LedgerRepository(db));
    final id = await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'NBE', type: AccountType.bank, currency: 'EGP', openingBalance: const Value(22000000)));
    bank = await (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();
  });
  tearDown(() => db.close());

  Future<Asset> asset(int id) => (db.select(db.assets)..where((a) => a.id.equals(id))).getSingle();
  Future<List<Txn>> txns() => db.ledgerDao.watchTransactions(ws).first;
  AssetsCompanion certificate({DateTime? start, DateTime? maturity, int? into, String currency = 'EGP'}) => AssetsCompanion.insert(
      workspaceId: ws, name: 'Platinum', kind: AssetKind.certificate, quantity: 1, unitPrice: 10000000,
      currency: currency, rate: const Value(24), payout: const Value(Frequency.monthly),
      start: Value(start ?? DateTime(2026, 1, 15)), maturity: Value(maturity), accountId: Value(into));

  test('a certificate takes its money, pays interest on each date and gives the money back', () async {
    final id = await planning.saveAsset(certificate(maturity: DateTime(2026, 4, 15), into: bank.id),
        paidFrom: bank, paidOn: DateTime(2026, 1, 15), rates: egp, now: DateTime(2026, 1, 15));
    expect(await db.balance(bank), 12000000);
    final all = await planning.upcoming(DateTime(2026, 1, 15));
    expect([for (final u in all) (u.kind, u.date, u.amount, u.incoming)],
        contains((UpcomingKind.maturity, DateTime(2026, 2, 15), 200000, true)));

    expect(await planning.postDue(DateTime(2026, 2, 14), egp), 0);
    expect(await planning.postDue(DateTime(2026, 3, 20), egp), 2);
    expect(await planning.postDue(DateTime(2026, 3, 20), egp), 0, reason: 'never twice');
    expect(await db.balance(bank), 12400000);
    expect((await txns()).where((t) => t.type == TxType.income).map((t) => (t.title, t.date)),
        [('Platinum interest', DateTime(2026, 3, 15)), ('Platinum interest', DateTime(2026, 2, 15))]);

    expect(await planning.postDue(DateTime(2026, 6, 1), egp), 2, reason: 'last interest and the money itself');
    expect(await db.balance(bank), 22600000);
    expect((assetValue(await asset(id)), await planning.postDue(DateTime(2027, 6, 1), egp)), (0, 0));
    expect(Summary(await txns(), egp).income, 600000, reason: 'the money back is not income');
  });

  test('interest from before it was added is not added again', () async {
    final id = await planning.saveAsset(certificate(into: bank.id), now: DateTime(2026, 5, 15));
    expect((await asset(id)).payouts, 3);
    expect(await planning.postDue(DateTime(2026, 5, 15), egp), 1);
    // A new plan does not pay the same day twice.
    await planning.saveAsset(certificate(start: DateTime(2026, 2, 15), into: bank.id).copyWith(id: Value(id)), now: DateTime(2026, 5, 15));
    expect(await planning.postDue(DateTime(2026, 5, 15), egp), 0);
    expect(await planning.postDue(DateTime(2026, 6, 15), egp), 1);
  });

  test('a certificate without an account waits for its money, a missing rate posts nothing', () async {
    final id = await planning.saveAsset(certificate(maturity: DateTime(2026, 3, 1)), now: DateTime(2026, 1, 15));
    expect(await planning.postDue(DateTime(2026, 3, 2), egp), 0);
    expect(isMatured(await asset(id), DateTime(2026, 3, 2)), isTrue);
    expect((await planning.upcoming(DateTime(2026, 3, 2))).single.date, DateTime(2026, 3, 1));
    await planning.saveAsset(certificate(start: DateTime(2026, 3, 2), into: bank.id, currency: 'XAF'), now: DateTime(2026, 3, 2));
    expect(await planning.postDue(DateTime(2026, 4, 2), egp), 0);
    expect(await txns(), isEmpty);
  });

  test('a certificate that ended before it was added pays nothing by itself', () async {
    final id = await planning.saveAsset(certificate(maturity: DateTime(2026, 3, 1), into: bank.id), now: DateTime(2026, 5, 1));
    expect(await planning.postDue(DateTime(2026, 5, 1), egp), 0);
    expect((await db.balance(bank), isMatured(await asset(id), DateTime(2026, 5, 1))), (22000000, true));
  });

  test("today's interest is not paid again after the account was taken off and put back", () async {
    final id = await planning.saveAsset(certificate(into: bank.id), now: DateTime(2026, 2, 1));
    final day = DateTime(2026, 2, 15);
    expect(await planning.postDue(day, egp), 1);
    await planning.saveAsset(certificate().copyWith(id: Value(id)), now: day);
    await planning.saveAsset(certificate(into: bank.id).copyWith(id: Value(id)), now: day);
    expect(await planning.postDue(day, egp), 0);
    await expectLater(planning.ledger.removeAccount(bank), throwsA(isA<RuleException>()));
  });

  test('installments go on the card once, and hold the rest of its limit', () async {
    final id = await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'Visa', type: AccountType.card, currency: 'EGP', creditLimit: const Value(5000000)));
    final card = await (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();
    await planning.ledger.saveTxn(workspaceId: ws, type: TxType.expense, amount: 1200000, currency: 'EGP', account: card,
        date: DateTime(2026, 3, 1), title: 'Phone', rates: egp);
    final purchase = (await txns()).single.id;
    await planning.addDebt(
        DebtsCompanion.insert(workspaceId: ws, title: 'Phone', direction: DebtDirection.owedByMe, principal: 1200000,
            currency: 'EGP', isInstallment: const Value(true), installments: const Value(12),
            firstDue: Value(DateTime(2026, 2, 1)), cardId: Value(id)),
        replaces: {purchase}, date: DateTime(2026, 3, 10), rates: egp);
    // February and March were charged before; the card is not touched.
    expect(await db.balance(card), 0);
    expect(await planning.postDue(DateTime(2026, 4, 2), egp), 1);
    expect(await planning.postDue(DateTime(2026, 4, 2), egp), 0);
    expect(await db.balance(card), -100000);
    final debt = await db.select(db.debts).getSingle();
    final status = DebtStatus(debt, (await txns()).where((t) => t.debtId == debt.id).toList());
    expect(status.remaining, 900000);
    final summary = CardStatus(card, -100000, await txns(), DateTime(2026, 4, 2), held: heldOn(card, [status], egp));
    expect((summary.held, summary.available), (900000, 4000000));
  });

  test('money to spend leaves out card debt and archived accounts', () {
    Account account(int id, AccountType type, {bool archived = false}) => Account(excluded: false, isDefault: false, 
        id: id, workspaceId: 1, name: '$id', type: type, currency: 'EGP', openingBalance: 0, cardDigits: '',
        archived: archived);
    final m = moneyIn([
      account(1, AccountType.bank), account(2, AccountType.card), account(3, AccountType.cash, archived: true),
      account(4, AccountType.card), //
    ], {1: 1000, 2: -300, 3: 5000, 4: 50}, egp);
    expect((m.money, m.owed), (1050, 300));
    final credit = account(5, AccountType.card).copyWith(creditLimit: const Value(9000));
    final over = moneyIn([account(1, AccountType.bank), credit], {1: 1000, 5: 700}, egp);
    expect((over.money, over.owed, over.overpaid), (1000, 0, 700));
  });

  test('an account that is really a flat becomes something owned, and nothing else changes', () async {
    final cash = await db.cash(ws);
    final id = await db.into(db.accounts).insert(AccountsCompanion.insert(
        workspaceId: ws, name: 'Flat', type: AccountType.bank, currency: 'EGP', openingBalance: const Value(280000000)));
    final flat = await (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();
    await planning.ledger.saveTxn(workspaceId: ws, type: TxType.transfer, amount: 1000000, currency: 'EGP', account: bank,
        toAccount: flat, date: DateTime(2026, 3, 1), title: 'Finishing', rates: egp);
    await planning.saveRule(RecurringRulesCompanion.insert(
        workspaceId: ws, title: 'Rent', type: TxType.income, amount: 5000, currency: 'EGP', accountId: id,
        frequency: Frequency.monthly, startDate: DateTime(2027)));
    await expectLater(planning.accountToAsset(flat, AssetKind.property, now: DateTime(2026, 4)), throwsA(isA<RuleException>()));
    await db.delete(db.recurringRules).go();
    final before = (await db.balance(bank), await db.balance(cash));
    final made = await asset(await planning.accountToAsset(flat, AssetKind.property, now: DateTime(2026, 4)));
    expect((made.name, made.kind, assetValue(made)), ('Flat', AssetKind.property, 281000000));
    expect((await db.balance(bank), await db.balance(cash)), before);
    expect([for (final a in await db.ledgerDao.watchAccounts(ws).first) a.name], isNot(contains('Flat')));
    expect((await txns()).single.toAccountId, isNull);
  });
}
