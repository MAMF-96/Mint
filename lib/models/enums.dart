import '../l10n/ar.dart';
import '../l10n/tr.dart';

/// Stored by name in SQLite and in backups: renaming a value needs a migration.
enum AccountType {
  cash('Cash'),
  card('Card'),
  wallet('E-wallet'),
  bank('Bank account');

  const AccountType(this._label);
  final String _label;
  String get label => _label.tr();
}

/// The group of a category that was not given one, by its icon.
const _groups = {
  'groceries': 'Food & drinks', 'food': 'Food & drinks', 'coffee': 'Food & drinks', //
  'home': 'Home & bills', 'bills': 'Home & bills', 'phone': 'Home & bills', 'installment': 'Home & bills',
  'laundry': 'Home & bills', 'restaurant': 'Food & drinks', 'delivery': 'Food & drinks', 'drinks': 'Food & drinks',
  'transport': 'Getting around', 'travel': 'Getting around', 'fuel': 'Getting around', 'car': 'Getting around',
  'clothes': 'Shopping & fun', 'pharmacy': 'Health & learning', 'sport': 'Health & learning', 'care': 'Health & learning',
  'shopping': 'Shopping & fun', 'fun': 'Shopping & fun', 'subscription': 'Shopping & fun',
  'health': 'Health & learning', 'education': 'Health & learning', 'family': 'Family & gifts',
  'kids': 'Family & gifts', 'pet': 'Family & gifts', 'gift': 'Family & gifts', 'donation': 'Family & gifts', 'device': 'Shopping & fun',
  'taxi': 'Getting around',
  'bus': 'Getting around',
  'parking': 'Getting around',
  'bike': 'Getting around',
  'hotel': 'Getting around',
  'beach': 'Getting around',
  'internet': 'Home & bills',
  'electricity': 'Home & bills',
  'water': 'Home & bills',
  'gas': 'Home & bills',
  'rent': 'Home & bills',
  'furniture': 'Home & bills',
  'cleaning': 'Home & bills',
  'repair': 'Home & bills',
  'garden': 'Home & bills',
  'guard': 'Home & bills',
  'bakery': 'Food & drinks',
  'fruit': 'Food & drinks',
  'meat': 'Food & drinks',
  'sweets': 'Food & drinks',
  'breakfast': 'Food & drinks',
  'snacks': 'Food & drinks',
  'smoking': 'Shopping & fun',
  'games': 'Shopping & fun',
  'music': 'Shopping & fun',
  'event': 'Shopping & fun',
  'hobby': 'Shopping & fun',
  'photo': 'Shopping & fun',
  'shoes': 'Shopping & fun',
  'jewelry': 'Shopping & fun',
  'app': 'Shopping & fun',
  'hair': 'Health & learning',
  'beauty': 'Health & learning',
  'dentist': 'Health & learning',
  'glasses': 'Health & learning',
  'lab': 'Health & learning',
  'football': 'Health & learning',
  'books': 'Health & learning',
  'school': 'Health & learning',
  'courses': 'Health & learning',
  'baby': 'Family & gifts',
  'wedding': 'Family & gifts',
  'parents': 'Family & gifts',
  'friends': 'Family & gifts',
  'zakat': 'Family & gifts',
  'shipping': 'Shopping & fun',
  'fine': 'Getting around',
  'carcare': 'Getting around',
  'property': 'Home & bills',
  'security': 'Home & bills',
};

/// The picture of a category that came from a file, by its name there.
const pictureByName = {
  'restaurants': 'restaurant', 'delivery': 'delivery', 'drinks': 'drinks', 'fuel': 'fuel', 'car care': 'carcare', 'car service': 'car', //
  'clothes': 'clothes', 'laundry': 'laundry', 'pharmacy': 'pharmacy', 'gym & sports': 'sport', 'personal care': 'care',
  'work': 'business', 'freelance': 'freelance', 'salary': 'salary', 'bonus': 'bonus', 'donations': 'donation',
  'transfer': 'transfer', 'refund': 'refund', 'cashback': 'cashback', 'investment': 'investment', 'certificates interests': 'certificate',
};

/// The categories that came with 1.6: name, whether it is income, picture.
const newCategories = [
  ('Restaurants', false, 'restaurant'), ('Delivery', false, 'delivery'), ('Drinks', false, 'drinks'), ('Fuel', false, 'fuel'),
  ('Car Care', false, 'carcare'), ('Laundry', false, 'laundry'), ('Clothes', false, 'clothes'), ('Electronics', false, 'device'),
  ('Pharmacy', false, 'pharmacy'), ('Gym & Sports', false, 'sport'), ('Personal Care', false, 'care'), ('Kids', false, 'kids'),
  ('Pets', false, 'pet'), ('Transfer', false, 'transfer'), ('Gifts', false, 'gift'), ('Donations', false, 'donation'), ('Work', false, 'business'),
  ('Freelance', true, 'freelance'), ('Bonus', true, 'bonus'), ('Cashback', true, 'cashback'), ('Refund', true, 'refund'),
  ('Investment', true, 'investment'),
];

final categoryGroups = {..._groups.values, 'Other'}.toList();

/// The name of the group a category is in, in English when it is one of [categoryGroups].
String groupOf(String? groupName, String? icon) => groupName ?? _groups[icon] ?? 'Other';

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

  const TxType(this._label, {required this.isOut, this.isExpense = false, this.isIncome = false});
  final String _label;
  String get label => _label.tr();
  final bool isOut, isExpense, isIncome;
}

enum Frequency {
  weekly('Weekly', 'week'),
  biweekly('Every 2 weeks', '2 weeks'),
  monthly('Monthly', 'month'),
  bimonthly('Every 2 months', '2 months'),
  quarterly('Every 3 months', '3 months'),
  halfYearly('Every 6 months', '6 months'),
  yearly('Yearly', 'year');

  const Frequency(this._label, this._unit);
  final String _label, _unit;
  String get label => _label.tr();
  String get unit => _unit.tr();
}

enum DebtDirection {
  owedToMe('Owed to me'),
  owedByMe('Owed by me');

  const DebtDirection(this._label);
  final String _label;
  String get label => _label.tr();
}

/// Times of year that cost more than usual.
enum Season {
  ramadan('Ramadan', '🌙'),
  eidFitr('Eid al-Fitr', '🎉'),
  eidAdha('Eid al-Adha', '🐑'),
  school('Back to school', '🎒');

  const Season(this._label, this.emoji);
  final String _label, emoji;
  String get label => _label.tr();

  /// Whether [name] is the name this season gives a goal, in either language.
  bool isNameOf(String name) => name == _label || name == ar[_label];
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

  const ZakatPart(this._label);
  final String _label;
  String get label => _label.tr();
}

/// What net worth is made of. Money to spend is never mixed with things owned.
enum WorthPart {
  money('Money you can use'),
  savings('Savings & investments'),
  property('Property & belongings'),
  debts('Loans & debts');

  const WorthPart(this._label);
  final String _label;
  String get label => _label.tr();
}

/// The lines of what is had and owed in Wealth.
enum WorthLine {
  accounts('Money in accounts'),
  savings('Savings & investments'),
  property('Property & belongings'),
  lent('Owed to you'),
  overdrawn('Accounts below zero'),
  cards('Credit cards'),
  loans('Installments & loans'),
  circles("Gam'eyas");

  const WorthLine(this._label);
  final String _label;
  String get label => _label.tr();
}

enum AssetKind {
  gold('Gold', 'grams', WorthPart.savings),
  silver('Silver', 'grams', WorthPart.savings),
  certificate('Bank certificate', 'certificates', WorthPart.savings),
  investment('Investment', 'units', WorthPart.savings),
  property('Property', 'items', WorthPart.property),
  vehicle('Car or vehicle', 'items', WorthPart.property),
  business('Business', 'items', WorthPart.property),
  item('Owned item', 'items', WorthPart.property);

  const AssetKind(this._label, this._unit, this.part);
  final String _label, _unit;
  final WorthPart part;

  /// One thing with one value, not a number of units with a price each.
  bool get isSingle => const {certificate, property, vehicle, business}.contains(this);

  /// How its value moves in an average year, in percent, for those that can follow one.
  /// Homes: Egypt's index rose 121 to 136% in the 10 years to 2026. Cars: 42% lost in 5 years
  /// in the iSeeCars study of 2026, from the US. Nothing like it was found for Egypt.
  int? get yearly => const {property: 9, vehicle: -10}[this];

  /// For a list made before the language is known.
  String get english => _label;
  String get label => _label.tr();
  String get unit => _unit.tr();
}

enum SmsStatus { pending, imported, ignored }

/// What looks like spending but is not: chosen among the categories, it turns
/// the form into the right one.
enum MoneyMove {
  withdrawal('ATM withdrawal'),
  cardPayment('Credit card payment'),
  refund('Refund'),
  loan('Loan');

  const MoneyMove(this._label);
  final String _label;
  String get label => _label.tr();
}

/// What a bank message is about.
enum CaptureKind {
  expense('Expense'),
  income('Income'),
  transfer('Transfer between my accounts'),
  ignore('Always ignore');

  const CaptureKind(this._label);
  final String _label;
  String get label => _label.tr();
}
