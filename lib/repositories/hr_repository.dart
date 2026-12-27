import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../models/money.dart';
import 'ledger_repository.dart';

/// Staff ledger rules.
///
/// Advances and custody leave an account when given, and count as spending only
/// when they are cleared without cash coming back (payroll, receipts, waived).
class HrRepository {
  HrRepository(this.db);
  final MintDatabase db;

  Future<void> saveEmployee(EmployeesCompanion row) async {
    if (!row.id.present) {
      await db.into(db.employees).insert(row);
      return;
    }
    final old = await (db.select(db.employees)..where((e) => e.id.equals(row.id.value))).getSingle();
    if (row.currency.present && row.currency.value != old.currency && await _hasEntries(old.id)) {
      throw RuleException('This employee has ledger entries, so their currency cannot change.');
    }
    await (db.update(db.employees)..where((e) => e.id.equals(old.id))).write(row);
  }

  Future<bool> _hasEntries(int employeeId) async =>
      (await (db.select(db.staffEntries)
                ..where((e) => e.employeeId.equals(employeeId))
                ..limit(1))
              .get())
          .isNotEmpty;

  /// Deletes an employee with an empty ledger, otherwise archives them.
  Future<bool> removeEmployee(Employee e) async {
    if (await _hasEntries(e.id)) {
      await (db.update(db.employees)..where((x) => x.id.equals(e.id)))
          .write(const EmployeesCompanion(archived: Value(true)));
      return false;
    }
    await (db.delete(db.employees)..where((x) => x.id.equals(e.id))).go();
    return true;
  }

  /// [account] is where an advance or custody was paid from. Other kinds do
  /// not move cash until they are settled.
  Future<StaffEntry> addEntry(Employee e, StaffEntryKind kind, int amount,
      {Account? account, required DateTime date, String note = '', required Rates rates}) async {
    final isNote = kind == StaffEntryKind.note;
    if (isNote ? amount < 0 : amount <= 0) throw RuleException('Enter an amount above zero.');
    if (isNote && note.trim().isEmpty) throw RuleException('Write the note first.');
    return db.transaction(() async {
      final id = await db.into(db.staffEntries).insert(StaffEntriesCompanion.insert(
          employeeId: e.id, kind: kind, amount: amount, date: date, note: Value(note.trim())));
      if (account != null && (kind == StaffEntryKind.advance || kind == StaffEntryKind.custody)) {
        await _txn(e, TxType.advance, amount,
            account: account, date: date, title: '${kind.label}: ${e.name}', note: note, entryId: id, rates: rates);
      }
      return (db.select(db.staffEntries)..where((x) => x.id.equals(id))).getSingle();
    });
  }

  /// Records what the company owes for an expense and, with [paidFrom], pays it at once.
  Future<void> addReimbursement(Employee e, int amount,
          {Account? paidFrom, required DateTime date, String note = '', required Rates rates}) =>
      db.transaction(() async {
        final entry = await addEntry(e, StaffEntryKind.reimbursement, amount, date: date, note: note, rates: rates);
        if (paidFrom != null) {
          await settle(e, entry, amount, SettlementMethod.cash, account: paidFrom, date: date, rates: rates);
        }
      });

  Future<void> deleteEntry(StaffEntry e) => (db.delete(db.staffEntries)..where((x) => x.id.equals(e.id))).go();

  Future<void> undoSettlement(Settlement s) => (db.delete(db.settlements)..where((x) => x.id.equals(s.id))).go();

  Future<void> settle(Employee e, StaffEntry entry, int amount, SettlementMethod method,
          {Account? account, required DateTime date, String note = '', required Rates rates}) =>
      db.transaction(() async {
        final outstanding = entry.amount - await db.hrDao.settledAmount(entry.id);
        if (amount <= 0) throw RuleException('Enter an amount above zero.');
        if (amount > outstanding) {
          throw RuleException('Only ${formatMoney(outstanding, e.currency)} is outstanding.');
        }
        final id = await db.into(db.settlements).insert(SettlementsCompanion.insert(
            entryId: entry.id, amount: amount, date: date, method: method, note: Value(note.trim())));
        final title = '${entry.kind.label} settled: ${e.name}';
        final given = entry.kind == StaffEntryKind.advance || entry.kind == StaffEntryKind.custody;
        if (method == SettlementMethod.cash) {
          if (account == null) return;
          final type = switch (entry.kind) {
            StaffEntryKind.reimbursement => TxType.reimbursement,
            StaffEntryKind.deduction => TxType.income,
            _ => TxType.repayment,
          };
          await _txn(e, type, amount,
              account: account, date: date, title: title, note: note, settlementId: id, rates: rates,
              categoryIcon: type == TxType.reimbursement ? 'staff' : null);
        } else if (given) {
          await _txn(e, TxType.expense, amount,
              date: date, title: title, note: note, settlementId: id, rates: rates,
              categoryIcon: method == SettlementMethod.payroll ? 'salary' : 'staff');
        }
      });

  /// Salary plus reimbursements, minus everything the employee owes.
  static int netPay(int salary, Iterable<(StaffEntry, int)> lines) =>
      lines.fold(salary, (net, l) => net - l.$1.kind.sign * l.$2);

  /// Pays a salary and settles [lines] (entry, amount) against it.
  Future<void> runPayroll(Employee e, int salary, List<(StaffEntry, int)> lines,
      {required Account account, required DateTime date, String note = '', required Rates rates}) async {
    final net = netPay(salary, lines);
    if (salary <= 0) throw RuleException('Enter the salary first.');
    if (net < 0) throw RuleException('Deductions are more than the pay. Untick some or settle them in part.');
    return db.transaction(() async {
      for (final (entry, amount) in lines) {
        await settle(e, entry, amount, SettlementMethod.payroll, date: date, note: note, rates: rates);
      }
      if (net > 0) {
        await _txn(e, TxType.expense, net,
            account: account, date: date, title: 'Payroll: ${e.name}', note: note, rates: rates, categoryIcon: 'salary');
      }
    });
  }

  Future<void> _txn(Employee e, TxType type, int amount,
      {Account? account,
      required DateTime date,
      required String title,
      required String note,
      int? entryId,
      int? settlementId,
      String? categoryIcon,
      required Rates rates}) async {
    final category = categoryIcon == null
        ? null
        : await (db.select(db.categories)
              ..where((c) => c.workspaceId.equals(e.workspaceId) & c.icon.equals(categoryIcon) & c.isIncome.not())
              ..limit(1))
            .getSingleOrNull();
    await db.into(db.transactions).insert(TransactionsCompanion.insert(
          workspaceId: e.workspaceId,
          type: type,
          amount: amount,
          currency: e.currency,
          accountId: Value(account?.id),
          accountAmount: account == null ? amount : LedgerRepository.inCurrencyOf(account, amount, e.currency, rates),
          categoryId: Value(category?.id),
          date: date,
          title: Value(title),
          note: Value(note.trim()),
          employeeId: Value(e.id),
          staffEntryId: Value(entryId),
          settlementId: Value(settlementId),
        ));
  }
}
