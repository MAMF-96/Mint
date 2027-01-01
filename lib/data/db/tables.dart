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

  /// The day the card's statement closes. Spending after it is due a month later.
  IntColumn get statementDay => integer().nullable()();

  /// The least the bank accepts, as a percentage of the statement.
  IntColumn get minPercent => integer().nullable()();

  /// Comma-separated last-4 digits, used to match bank SMS.
  TextColumn get cardDigits => text().withDefault(const Constant(''))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();

  /// Its balance stays out of totals.
  BoolColumn get excluded => boolean().withDefault(const Constant(false))();

  /// Listed first, so new transactions start with it.
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();

  // Credit cards only: what the bank says the bill that closed on [billClosed] is.
  IntColumn get billAmount => integer().nullable()();
  DateTimeColumn get billClosed => dateTime().nullable()();

  /// Credit cards only: the interest on what is not paid, in percent a year.
  RealColumn get rate => real().nullable()();
}

@DataClassName('Category')
class Categories extends Table with InWorkspace {
  TextColumn get name => text()();
  BoolColumn get isIncome => boolean().withDefault(const Constant(false))();
  TextColumn get icon => text().withDefault(const Constant('other'))();

  /// Which categories it is shown and summed with. Null follows the icon.
  TextColumn get groupName => text().nullable()();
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

  /// The part of [principal] that is interest and fees.
  IntColumn get fees => integer().withDefault(const Constant(0))();

  /// The credit card the bank charges each installment to.
  IntColumn get cardId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.setNull)();

  /// How far apart the installments are.
  TextColumn get frequency => textEnum<Frequency>().withDefault(const Constant('monthly'))();

  /// Every payment as `2027-01-15:50000`, comma-separated, when they are not
  /// all the same. Empty when they are.
  TextColumn get schedule => text().withDefault(const Constant(''))();
  TextColumn get note => text().withDefault(const Constant(''))();

  /// What was taken off the debt of [cardId] because its balance had the whole
  /// purchase in it, in the card's currency. Deleting the plan puts it back.
  IntColumn get corrected => integer().withDefault(const Constant(0))();

  /// The purchases the installments stand for, as JSON. They come back with it.
  TextColumn get replaced => text().withDefault(const Constant(''))();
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

  /// Comma-separated turns of the other shares I hold, if I hold more than one.
  TextColumn get extraTurns => text().withDefault(const Constant(''))();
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
@TableIndex(name: 'txn_category', columns: {#categoryId})
@TableIndex(name: 'txn_debt', columns: {#debtId})
@TableIndex(name: 'txn_circle', columns: {#circleId})
@TableIndex(name: 'txn_recurring', columns: {#recurringId})
// For LedgerDao.lastWithTitle.
@TableIndex.sql('CREATE INDEX txn_title ON transactions (workspace_id, lower(title), date)')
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

  /// Moves the balance but stays out of spending, income and budgets.
  BoolColumn get uncounted => boolean().withDefault(const Constant(false))();

  /// What one minor unit of [amount] was worth in minor units of the base
  /// currency, so past months do not change with today's rate. Null follows it.
  RealColumn get baseRate => real().nullable()();

  /// What InstaPay took, in pounds like [amount], which has it in it already.
  IntColumn get fee => integer().withDefault(const Constant(0))();
}

/// Money that came in ([refundId]) for something paid before ([expenseId]).
/// [amount] is in their currency, which is the same. It lowers that spending
/// and is not income.
@TableIndex(name: 'refund_expense', columns: {#expenseId})
class Refunds extends Table {
  @ReferenceName('refundsGiven')
  IntColumn get refundId => integer().references(Transactions, #id, onDelete: KeyAction.cascade)();
  @ReferenceName('refundsGot')
  IntColumn get expenseId => integer().references(Transactions, #id, onDelete: KeyAction.cascade)();
  IntColumn get amount => integer()();
  @override
  Set<Column> get primaryKey => {refundId, expenseId};
}

/// The part of a transaction that belongs to another category than its own. What
/// the parts leave stays with [Transactions.categoryId], so they add up to less
/// than the transaction.
@TableIndex(name: 'part_txn', columns: {#txnId})
@TableIndex(name: 'part_category', columns: {#categoryId})
class TxnParts extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get txnId => integer().references(Transactions, #id, onDelete: KeyAction.cascade)();
  IntColumn get categoryId => integer().nullable().references(Categories, #id, onDelete: KeyAction.setNull)();

  /// In the transaction's currency.
  IntColumn get amount => integer()();
}

/// A word that brings transactions of different categories together, such as a trip.
class Tags extends Table with InWorkspace {
  TextColumn get name => text()();
}

@TableIndex(name: 'txn_tag', columns: {#tagId})
class TxnTags extends Table {
  IntColumn get txnId => integer().references(Transactions, #id, onDelete: KeyAction.cascade)();
  IntColumn get tagId => integer().references(Tags, #id, onDelete: KeyAction.cascade)();
  @override
  Set<Column> get primaryKey => {txnId, tagId};
}

/// A transaction that one tap adds again, dated now.
class Templates extends Table with InWorkspace {
  TextColumn get title => text()();
  TextColumn get type => textEnum<TxType>()();
  IntColumn get amount => integer()();
  TextColumn get currency => text()();

  /// Null uses the first account.
  IntColumn get accountId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.setNull)();
  @ReferenceName('templateTransfersIn')
  IntColumn get toAccountId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.setNull)();
  IntColumn get categoryId => integer().nullable().references(Categories, #id, onDelete: KeyAction.setNull)();
}

/// A limit in the base currency, for each month unless [start] is set. With no
/// category it covers the whole month or, when it has a name, the categories in
/// [BudgetCategories].
///
/// One for other dates always has a name. It covers all spending when it has
/// neither categories nor a tag.
class Budgets extends Table with InWorkspace {
  IntColumn get categoryId => integer().nullable().references(Categories, #id, onDelete: KeyAction.cascade)();
  IntColumn get amount => integer()();
  IntColumn get alertPercent => integer().withDefault(const Constant(80))();
  TextColumn get name => text().nullable()();

  /// A day in the only budget month this is for. It replaces the usual limit
  /// then. Null is every month.
  DateTimeColumn get month => dateTime().nullable()();

  /// Set when it is not for a month: the first day it covers.
  DateTimeColumn get start => dateTime().nullable()();

  /// The last day it covers, included. Null when it starts again [every] so often.
  DateTimeColumn get lastDay => dateTime().nullable()();
  TextColumn get every => textEnum<Frequency>().nullable()();

  /// Counts only what has this tag.
  IntColumn get tagId => integer().nullable().references(Tags, #id, onDelete: KeyAction.cascade)();

  /// Set when what is left moves to the next month: a day in the first month it
  /// counts from, and what had been left over before that month.
  DateTimeColumn get rolloverFrom => dateTime().nullable()();
  IntColumn get carried => integer().withDefault(const Constant(0))();
}

class BudgetCategories extends Table {
  IntColumn get budgetId => integer().references(Budgets, #id, onDelete: KeyAction.cascade)();
  IntColumn get categoryId => integer().references(Categories, #id, onDelete: KeyAction.cascade)();
  @override
  Set<Column> get primaryKey => {budgetId, categoryId};
}

/// Apart from [Transactions] so lists do not load every picture.
class TxnPhotos extends Table {
  IntColumn get txnId => integer().references(Transactions, #id, onDelete: KeyAction.cascade)();

  /// Base64, so JSON backups carry it as it is.
  TextColumn get jpeg => text()();
  @override
  Set<Column> get primaryKey => {txnId};
}

/// What the user taught Mint about bank messages that contain [phrase].
class CaptureRules extends Table with InWorkspace {
  TextColumn get phrase => text()();

  /// Null leaves the kind to the parser.
  TextColumn get kind => textEnum<CaptureKind>().nullable()();
  IntColumn get categoryId => integer().nullable().references(Categories, #id, onDelete: KeyAction.setNull)();
  IntColumn get accountId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.setNull)();
  @ReferenceName('captureTransfersIn')
  IntColumn get toAccountId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.setNull)();

  /// The account whose messages it is for. Null is for every message.
  @ReferenceName('captureWords')
  IntColumn get onlyAccountId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.cascade)();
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

  /// For a certificate, interest in percent a year, paid every [payout] counted from [start].
  /// For a home or a car, how much its value moves in percent a year, below zero when it
  /// falls, and [start] is the day [unitPrice] was worked out for.
  RealColumn get rate => real().nullable()();
  TextColumn get payout => textEnum<Frequency>().nullable()();
  DateTimeColumn get start => dateTime().nullable()();

  // Bank certificates only.

  /// Payouts already recorded or passed over, as [RecurringRules.occurrence].
  IntColumn get payouts => integer().withDefault(const Constant(0))();

  /// Where the interest and, at maturity, the money itself go. Null: recorded by hand.
  IntColumn get accountId => integer().nullable().references(Accounts, #id, onDelete: KeyAction.setNull)();
}

/// What an asset was on a day: each price typed in, purchase and sale.
@TableIndex(name: 'asset_point_date', columns: {#assetId, #date})
class AssetPoints extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get assetId => integer().references(Assets, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get date => dateTime()();

  /// Held after this, and the price of one then.
  RealColumn get quantity => real()();
  IntColumn get unitPrice => integer()();

  /// Bought (above zero) or sold (below), for [total]. Zero for a new price only.
  RealColumn get units => real().withDefault(const Constant(0))();
  IntColumn get total => integer().withDefault(const Constant(0))();
}

class Goals extends Table with InWorkspace {
  TextColumn get name => text()();
  IntColumn get target => integer()();
  TextColumn get currency => text()();
  DateTimeColumn get deadline => dateTime().nullable()();

  /// Set when the goal is for a time of year, so it can start again.
  TextColumn get season => textEnum<Season>().nullable()();

  /// An asset whose value counts toward the goal. Mint 1.4 allowed only one;
  /// [GoalSources] has the rest, and saving a goal moves this one there.
  IntColumn get assetId => integer().nullable().references(Assets, #id, onDelete: KeyAction.setNull)();
}

/// An asset or a gam'eya that counts toward a goal: one of the two is set.
@TableIndex(name: 'goal_source_goal', columns: {#goalId})
class GoalSources extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get goalId => integer().references(Goals, #id, onDelete: KeyAction.cascade)();
  IntColumn get assetId => integer().nullable().references(Assets, #id, onDelete: KeyAction.cascade)();
  IntColumn get circleId => integer().nullable().references(Circles, #id, onDelete: KeyAction.cascade)();
}

/// Money earmarked for a goal. It does not move between accounts.
@TableIndex(name: 'goal_contribution_goal', columns: {#goalId})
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
@TableIndex(name: 'sms_status_date', columns: {#status, #date})
class SmsItems extends Table {
  /// Hash of sender, time and body, so a rescan never adds a message twice.
  TextColumn get key => text()();
  TextColumn get sender => text()();
  TextColumn get body => text()();
  DateTimeColumn get date => dateTime()();
  TextColumn get status => textEnum<SmsStatus>()();

  /// The package that showed it, when it came from a notification.
  TextColumn get app => text().nullable()();
  @override
  Set<Column> get primaryKey => {key};
}
