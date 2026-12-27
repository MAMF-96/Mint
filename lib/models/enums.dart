/// Stored by name in SQLite and in backups: renaming a value needs a migration.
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
/// it counts in reports. Loan and gam'eya movements change a balance but are not
/// spending.
enum TxType {
  expense('Expense', isOut: true, isExpense: true),
  income('Income', isOut: false, isIncome: true),
  transfer('Transfer', isOut: true),
  debtOut('Loan money out', isOut: true),
  debtIn('Loan money in', isOut: false),
  circleOut("Gam'eya share", isOut: true),
  circleIn("Gam'eya payout", isOut: false);

  const TxType(this.label, {required this.isOut, this.isExpense = false, this.isIncome = false});
  final String label;
  final bool isOut, isExpense, isIncome;
}

enum Frequency {
  weekly('Weekly', 'week'),
  biweekly('Every 2 weeks', '2 weeks'),
  monthly('Monthly', 'month'),
  quarterly('Every 3 months', '3 months'),
  halfYearly('Every 6 months', '6 months'),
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

/// Times of year that cost more than usual.
enum Season {
  ramadan('Ramadan', '🌙'),
  eidFitr('Eid al-Fitr', '🎉'),
  eidAdha('Eid al-Adha', '🐑'),
  school('Back to school', '🎒');

  const Season(this.label, this.emoji);
  final String label, emoji;
}

/// What zakat is counted on.
enum ZakatPart {
  accounts('Money in accounts'),
  gold('Gold'),
  silver('Silver'),
  certificates('Certificates'),
  investments('Investments'),
  owedToMe('Owed to you'),
  owedByMe('Less what you owe');

  const ZakatPart(this.label);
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

enum SmsStatus { pending, imported, ignored }

/// What a bank message is about.
enum CaptureKind {
  expense('Expense'),
  income('Income'),
  transfer('Transfer between my accounts'),
  ignore('Always ignore');

  const CaptureKind(this.label);
  final String label;
}
