/// Stored by name in SQLite and in backups: renaming a value needs a migration.
enum WorkspaceKind { personal, hr }

enum AccountType {
  cash('Cash'),
  card('Card'),
  wallet('E-wallet'),
  bank('Bank account');

  const AccountType(this.label);
  final String label;
}

/// How a transaction moves money.
///
/// [isOut] is the effect on `accountId`; [isExpense]/[isIncome] decide whether
/// it counts in reports. Advances and loan movements change a balance but are
/// not spending.
enum TxType {
  expense('Expense', isOut: true, isExpense: true),
  income('Income', isOut: false, isIncome: true),
  transfer('Transfer', isOut: true),
  advance('Advance', isOut: true),
  reimbursement('Reimbursement', isOut: true, isExpense: true),
  repayment('Staff repayment', isOut: false),
  debtOut('Loan money out', isOut: true),
  debtIn('Loan money in', isOut: false);

  const TxType(this.label, {required this.isOut, this.isExpense = false, this.isIncome = false});
  final String label;
  final bool isOut, isExpense, isIncome;
}

enum Frequency {
  weekly('Weekly', 'week'),
  monthly('Monthly', 'month'),
  yearly('Yearly', 'year');

  const Frequency(this.label, this.unit);
  final String label, unit;
}

enum DebtDirection {
  owedToMe('Owed to me'),
  owedByMe('Owed by me');

  const DebtDirection(this.label);
  final String label;
}

enum AssetKind {
  gold('Gold', 'grams'),
  silver('Silver', 'grams'),
  certificate('Certificate', 'certificates'),
  investment('Investment', 'units'),
  item('Owned item', 'items');

  const AssetKind(this.label, this.unit);
  final String label, unit;
}

enum StaffEntryKind {
  advance('Advance', 'سلفة', 1),
  custody('Custody', 'عهدة', 1),
  deduction('Deduction', 'خصم', 1),
  reimbursement('Reimbursement', 'تعويض', -1),
  note('Payroll note', 'ملاحظة', 0);

  const StaffEntryKind(this.label, this.arabic, this.sign);
  final String label, arabic;

  /// +1: the employee owes the company. -1: the company owes the employee.
  final int sign;
}

enum SettlementMethod {
  cash('Cash / account'),
  payroll('Payroll'),
  receipts('Receipts'),
  waived('Waived');

  const SettlementMethod(this.label);
  final String label;
}

enum SmsStatus { pending, imported, ignored }
