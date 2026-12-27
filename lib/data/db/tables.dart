import 'package:drift/drift.dart';

import '../../models/enums.dart';

// All money columns are integers in the currency's minor unit (e.g. piastres).

/// Holds one row, which owns everything else.
class Workspaces extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
}

mixin InWorkspace on Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get workspaceId => integer().references(Workspaces, #id, onDelete: KeyAction.cascade)();
}

class Accounts extends Table with InWorkspace {
  TextColumn get name => text()();
  TextColumn get type => textEnum<AccountType>()();
  TextColumn get currency => text()();
  IntColumn get openingBalance => integer().withDefault(const Constant(0))();

  /// Set only for credit cards.
  IntColumn get creditLimit => integer().nullable()();
  IntColumn get dueDay => integer().nullable()();

  /// Comma-separated last-4 digits, used to match bank SMS.
  TextColumn get cardDigits => text().withDefault(const Constant(''))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
}

@DataClassName('Category')
class Categories extends Table with InWorkspace {
  TextColumn get name => text()();
  BoolColumn get isIncome => boolean().withDefault(const Constant(false))();
  TextColumn get icon => text().withDefault(const Constant('other'))();
}

/// Loans and installment plans.
class Debts extends Table with InWorkspace {
  TextColumn get title => text()();
  TextColumn get direction => textEnum<DebtDirection>()();
  IntColumn get principal => integer()();
  TextColumn get currency => text()();

  /// Installment plans count each payment as an expense; loans do not.
  BoolColumn get isInstallment => boolean().withDefault(const Constant(false))();
  IntColumn get installments => integer().withDefault(const Constant(1))();
  DateTimeColumn get firstDue => dateTime().nullable()();
  TextColumn get note => text().withDefault(const Constant(''))();
}

/// A gam'eya: everyone pays [share] each month and one member takes the pot.
@DataClassName('Circle')
class Circles extends Table with InWorkspace {
  TextColumn get name => text()();
  IntColumn get share => integer()();
  TextColumn get currency => text()();

  /// Also how many months it runs.
  IntColumn get members => integer()();

  /// The month I take the pot, from 1.
  IntColumn get myTurn => integer()();
  DateTimeColumn get startDate => dateTime()();
}

@DataClassName('RecurringRule')
class RecurringRules extends Table with InWorkspace {
  TextColumn get title => text()();
  TextColumn get type => textEnum<TxType>()();
  IntColumn get amount => integer()();
  TextColumn get currency => text()();
  IntColumn get accountId => integer().references(Accounts, #id, onDelete: KeyAction.cascade)();
  @ReferenceName('recurringTransfersIn')
  IntColumn get toAccountId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.cascade)();
  IntColumn get categoryId => integer().nullable().references(Categories, #id, onDelete: KeyAction.setNull)();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get frequency => textEnum<Frequency>()();
  DateTimeColumn get startDate => dateTime()();

  /// Occurrences already posted or skipped. The next date is derived from
  /// [startDate] so a rule on the 31st never drifts to the 28th.
  IntColumn get occurrence => integer().withDefault(const Constant(0))();
  BoolColumn get autoPost => boolean().withDefault(const Constant(true))();
  BoolColumn get isSubscription => boolean().withDefault(const Constant(false))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
}

@DataClassName('Txn')
@TableIndex(name: 'txn_workspace_date', columns: {#workspaceId, #date})
@TableIndex(name: 'txn_account', columns: {#accountId})
@TableIndex(name: 'txn_to_account', columns: {#toAccountId})
class Transactions extends Table with InWorkspace {
  TextColumn get type => textEnum<TxType>()();
  IntColumn get amount => integer()();
  TextColumn get currency => text()();

  /// Null for non-cash records, e.g. a loan made before Mint.
  IntColumn get accountId => integer().nullable().references(Accounts, #id)();

  /// [amount] in the account's own currency: this is what moves the balance.
  IntColumn get accountAmount => integer()();
  @ReferenceName('transfersIn')
  IntColumn get toAccountId => integer().nullable().references(Accounts, #id)();
  IntColumn get toAmount => integer().nullable()();
  IntColumn get categoryId => integer().nullable().references(Categories, #id, onDelete: KeyAction.setNull)();
  DateTimeColumn get date => dateTime()();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get debtId => integer().nullable().references(Debts, #id, onDelete: KeyAction.cascade)();
  IntColumn get circleId => integer().nullable().references(Circles, #id, onDelete: KeyAction.cascade)();
  IntColumn get recurringId => integer().nullable().references(RecurringRules, #id, onDelete: KeyAction.setNull)();
}

/// A monthly limit in the base currency. A null category is the whole month.
class Budgets extends Table with InWorkspace {
  IntColumn get categoryId => integer().nullable().references(Categories, #id, onDelete: KeyAction.cascade)();
  IntColumn get amount => integer()();
  IntColumn get alertPercent => integer().withDefault(const Constant(80))();
}

class Assets extends Table with InWorkspace {
  TextColumn get name => text()();
  TextColumn get kind => textEnum<AssetKind>()();
  RealColumn get quantity => real()();

  /// Current price per unit, typed in by the user (there is no price feed).
  IntColumn get unitPrice => integer()();
  IntColumn get cost => integer().withDefault(const Constant(0))();
  TextColumn get currency => text()();
  DateTimeColumn get maturity => dateTime().nullable()();
}

class Goals extends Table with InWorkspace {
  TextColumn get name => text()();
  IntColumn get target => integer()();
  TextColumn get currency => text()();
  DateTimeColumn get deadline => dateTime().nullable()();

  /// Set when the goal is for a time of year, so it can start again.
  TextColumn get season => textEnum<Season>().nullable()();

  /// An asset whose value counts toward the goal.
  IntColumn get assetId => integer().nullable().references(Assets, #id, onDelete: KeyAction.setNull)();
}

/// Money earmarked for a goal. It does not move between accounts.
class GoalContributions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get goalId => integer().references(Goals, #id, onDelete: KeyAction.cascade)();
  IntColumn get amount => integer()();
  DateTimeColumn get date => dateTime()();
}

/// Something bought often, to follow what it costs.
class PriceItems extends Table with InWorkspace {
  TextColumn get name => text()();
  TextColumn get currency => text()();
}

class PricePoints extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get itemId => integer().references(PriceItems, #id, onDelete: KeyAction.cascade)();
  IntColumn get amount => integer()();
  DateTimeColumn get date => dateTime()();
  TextColumn get place => text().withDefault(const Constant(''))();
}

@DataClassName('Warranty')
class Warranties extends Table with InWorkspace {
  TextColumn get name => text()();
  TextColumn get store => text().withDefault(const Constant(''))();
  DateTimeColumn get bought => dateTime()();
  DateTimeColumn get expires => dateTime()();
}

/// Apart from [Warranties] so lists do not load every picture.
class WarrantyPhotos extends Table {
  IntColumn get warrantyId => integer().references(Warranties, #id, onDelete: KeyAction.cascade)();

  /// Base64, so JSON backups carry it as it is.
  TextColumn get jpeg => text()();
  @override
  Set<Column> get primaryKey => {warrantyId};
}

/// Value of one unit of [currency] in the base currency, set by hand.
class ExchangeRates extends Table {
  TextColumn get currency => text()();
  RealColumn get rate => real()();
  @override
  Set<Column> get primaryKey => {currency};
}

class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

@DataClassName('SmsItem')
class SmsItems extends Table {
  /// Hash of sender, time and body, so a rescan never adds a message twice.
  TextColumn get key => text()();
  TextColumn get sender => text()();
  TextColumn get body => text()();
  DateTimeColumn get date => dateTime()();
  TextColumn get status => textEnum<SmsStatus>()();
  @override
  Set<Column> get primaryKey => {key};
}
