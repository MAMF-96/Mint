import '../models/enums.dart';
import '../models/money.dart';

/// Rule-based parsing of short notes and bank SMS. Runs on device, no AI.

const _currencyWords = {
  'EGP': r'EGP|L\.?E\.?|جنيه(?:ا|ات)?|ج\.?\s?م\.?',
  'USD': r'USD|US\$|\$|دولار',
  'EUR': r'EUR|€|يورو',
  'GBP': r'GBP|£',
  'SAR': r'SAR|SR|ريال(?: سعودي)?|ر\.?س\.?',
  'AED': r'AED|درهم',
  'KWD': r'KWD|KD|دينار كويتي',
  'QAR': r'QAR|ريال قطري',
};
const _number = r'\d+(?:,\d{2,3})*(?:\.\d{1,3})?';

final _amountPatterns = [
  for (final e in _currencyWords.entries)
    (e.key, RegExp('(?:(?<![A-Za-z])(?:${e.value})\\s*($_number)(?!\\d))|(?:(?<![\\d.,])($_number)\\s*(?:${e.value})(?![A-Za-z\\u0621-\\u064A]))', caseSensitive: false)),
];

/// All amounts with a currency, in order of appearance.
List<({int start, int end, int amount, String currency})> _amounts(String text) {
  final found = <({int start, int end, int amount, String currency})>[];
  for (final (currency, re) in _amountPatterns) {
    for (final m in re.allMatches(text)) {
      final amount = parseMoney(m[1] ?? m[2]!, currency);
      if (amount == null || amount <= 0) continue;
      if (found.any((f) => m.start < f.end && f.start < m.end)) continue;
      found.add((start: m.start, end: m.end, amount: amount, currency: currency));
    }
  }
  return found..sort((a, b) => a.start.compareTo(b.start));
}

typedef QuickNote = ({String title, int amount, String currency, bool isIncome});

/// "coffee 85", "salary 20000", "قهوة ٨٥" or "hotel 120 usd".
QuickNote? parseQuickNote(String input, String defaultCurrency) {
  final text = asciiDigits(input).trim();
  int start, end, amount;
  String currency;
  if (_amounts(text).firstOrNull case final a?) {
    (start, end, amount, currency) = (a.start, a.end, a.amount, a.currency);
  } else {
    final m = RegExp('(?<![\\w.])$_number(?![\\w])').allMatches(text).lastOrNull;
    final value = m == null ? null : parseMoney(m[0]!, defaultCurrency);
    if (value == null || value <= 0) return null;
    (start, end, amount, currency) = (m!.start, m.end, value, defaultCurrency);
  }
  final title = text.replaceRange(start, end, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final isIncome = RegExp(r'\b(salary|income|received|refund|bonus)\b|مرتب|راتب|دخل|استلمت|قبضت', caseSensitive: false)
      .hasMatch(title);
  return (title: title, amount: amount, currency: currency, isIncome: isIncome);
}

/// What the wording says about where the money went.
enum SmsShape { purchase, withdrawal, cardPayment, ownTransfer, other }

/// [otherDigits] is the second account of a transfer, and [intoCard] says that
/// the money went to [cardDigits]. [sure] is false when the wording leaves the
/// kind open. [balance] is what the bank says is left, and [available] what is left to
/// spend on a credit card; its currency is null when the message does not say.
/// [known] is false when only a keyword of the user says that money moved.
typedef BankSms = ({
  int amount,
  String currency,
  bool isIncome,
  String merchant,
  String? cardDigits,
  String? otherDigits,
  bool intoCard,
  SmsShape shape,
  bool sure,
  bool known,
  ({int amount, String currency})? balance,
  ({int amount, String? currency})? available,
});

final _ignore = RegExp(
    r'\bOTP\b|one[- ]time|verification code|passcode|declined|rejected|unsuccessful|failed|insufficient|كود|رمز (?:التحقق|السري|التفعيل)|الرقم السري|رفض|مرفوض|فشل|لم تتم|غير ناجح',
    caseSensitive: false);

/// Codes to type in. "Approval code 1234" on a receipt is not one, so a code
/// counts only with its number and wording that asks for it. Keep in step with
/// Capture.kt.
final _code = RegExp(
    r'\bcode(?: is)?[ :]*\d{4,8}[ ,.]*to (?:pay|confirm|complete|verify|authori[sz]e|approve|proceed)'
    r'|(?<!(?:approval|auth(?:ori[sz]ation)?|ref(?:erence)?|merchant|branch)\.? )\bcode(?: is)?[ :]*\d{4,8}[ ,.]*for\b'
    r'|\b(?:use|enter)(?: \w+){0,3} code(?: is)?[ :]*\d{4,8}\b'
    r'|\byour(?: \w+){0,2} (?<!(?:approval|auth(?:ori[sz]ation)?|ref(?:erence)?) )code(?: is|:)[ :]*\d{4,8}\b'
    r'|\b\d{4,8} is (?:your|the)(?: \w+){0,3} code\b'
    r"|\b(?:do not|don't|never) share (?:this code|it)\b"
    r'|رمزك?(?: (?:هو|التأكيد|الدخول))*[ :]*\d{4,8}(?!\d)',
    caseSensitive: false);

/// Any code with its number. With [_ask] beside it, even an approval code is one to type in.
final _numbered = RegExp(r'\bcode\b[^\d\n]{0,20}\d{4,8}(?!\d)|رمز[^\d\n]{0,20}\d{4,8}(?!\d)', caseSensitive: false);
final _ask = RegExp(r'\b(?:enter|confirm)\b|(?<![\u0621-\u064A])[أا]دخل|لتأكيد|ل[إا]تمام', caseSensitive: false);
final _debit = RegExp(
    r'purchase|IPN[ -]+outward|spent|debited|deducted|withdraw|\bpaid\b|payment|charged|used (?:at|for)|transferred (?:to(?! your)|from your)|\bsent\b|خصم|شراء|سحب|دفع|سداد|استخدام|مشتريات|[إا]رسال|تحويل مبلغ|تم تحويل',
    caseSensitive: false);
final _credit = RegExp(
    r'credited|IPN[ -]+inward|deposit|received|refund|\bsalary\b|added to your|transferred (?:in)?to your|cashback|[إا]يداع|[إا]ضاف[ةه]|[أا]ضيف|استلام|استلمت|استرداد|مرتب|راتب',
    caseSensitive: false);

/// A transfer that came in, although it says "تم تحويل".
final _incoming = RegExp(
    r'(?<!من )(?<!من حسابك )(?:إلى |الى |ل)(?:حسابك|محفظتك|حسابكم|بطاقتك)(?![\u0621-\u064A])|تحويل (?:\S+ )?وارد|حوالة واردة|incoming transfer|inward',
    caseSensitive: false);

/// "لبطاقتك" in these is the card that paid, unless the money came back.
final _taken = RegExp('خصم|${_purchase.pattern}', caseSensitive: false);
final _givenBack = RegExp(r'refund|revers|(?<![\u0621-\u064A])(?:رد|عكس|استرجاع|استرداد|إلغاء|الغاء)(?![\u0621-\u064A])', caseSensitive: false);
final _outgoing = RegExp(r'من (?:حساب|محفظ|بطاق)\S*|from your', caseSensitive: false);
/// How banks name a transfer by InstaPay, out and in.
final _ipnOut = RegExp(r'\bIPN[ -]+outward', caseSensitive: false), _ipnIn = RegExp(r'\bIPN[ -]+inward', caseSensitive: false);
final _transfer = RegExp(r'\bIPN[ -]+(?:out|in)ward|\btransfer|تحويل|حوالة', caseSensitive: false);
final _sent = RegExp(r'\bsent\b|instapay|[إا]رسال|انستا ?باي', caseSensitive: false);
final _earned = RegExp(r'\bsalary\b|refund|cashback|مرتب|راتب|استرداد', caseSensitive: false);

final _notYet = RegExp(
    r'\bdue\b|\bwill be\b|minimum payment|\breminder\b|revers|cancel|مستحق|استحقاق|سيتم|سوف|تذكير|[إا]لغاء|عكس',
    caseSensitive: false);

/// Whether a message is about money that has yet to move, or moved back.
bool saysNotYet(String body) => _notYet.hasMatch(body);

/// Whether a message may be about one side of a transfer.
bool saysTransfer(String body) => _transfer.hasMatch(body) || _sent.hasMatch(body);

/// Whether money that came in is a salary or given back, not just "credited".
bool saysEarned(String body) => _earned.hasMatch(body);
final _purchase = RegExp(r'purchase|\bPOS\b|\bspent\b|\bcharged\b|used (?:at|for(?! (?:an? )?(?:cash|ATM)))|شراء|مشتريات', caseSensitive: false);
final _withdrawal = RegExp(r'\bATM\b|cash withdraw|withdraw\w* (?:of )?cash|سحب.{0,40}نقد|سحب كاش|صراف|ماكين[ةه]', caseSensitive: false);
final _maybeWithdrawal = RegExp(r'withdraw|سحب', caseSensitive: false);
final _withdrawalFee = RegExp(
    r'(?:fees?|charges?|رسوم|عمول[ةه]|مصاريف)\s+(?:\S+\s+)?(?:withdraw|cash withdraw|ATM|(?:ال)?سحب|ماكين)|(?:withdrawal|ATM) (?:fee|charge)',
    caseSensitive: false);

/// Paying a credit card's bill, as told by the bank account or by the card. Not
/// a payment made with the card.
final _cardBill = RegExp(
    r'received.{0,40}\bpayment\b.{0,50}\bcard\b|\bpayment\b.{0,50}\breceived\b.{0,50}\bcard\b|\bcard\b.{0,40}\bpayment\b.{0,30}\breceived\b'
    r'|\bcredit card (?:bill |statement )?(?:payment|settlement)|(?:payment|paid|settlement)(?: of)?(?: \S+){0,3} (?:to|towards|for|of) (?:your )?(?:credit )?card'
    r'|سداد(?:(?!فاتور|من (?!حساب)|باستخدام|بواسط).){0,45}?(?<![\u0621-\u064A])(?:لل|ل|ال)?بطاق',
    caseSensitive: false);
final _own = RegExp(
    r'between your (?:own )?(?:bank )?accounts|\b(?:to|from) your (?:own|other) |\bown account|from your (?:(?! at ).){0,40} to your |to your (?:(?! at ).){0,40} from your (?:account|card|wallet|savings|current)'
    r'|بين حسابات(?:ك|كم)(?![\u0621-\u064A])|حسابك ال[آأا]خر|من حساب(?:ك|كم) .{0,30}(?:إلى |الى |ل)حساب(?:ك|كم)(?![\u0621-\u064A])',
    caseSensitive: false);

final _balance = RegExp(r'(?:balance|available|avl|limit|رصيد\S*|الرصيد|المتاح|الحد)[^\d]{0,30}$', caseSensitive: false);
final _card = RegExp(
    r'(?:card|account|acct?|a/c|ending|بطاق\S*|كارت|حساب\S*|المنتهي\S*|رقم(?!\s*(?:ال)?(?:مرجع|عملي|معامل|هاتف|تليفون|موبايل|محمول)))[^\d\n]{0,25}(?:\d{4}[ *xX.\-]+)?(\d{4})(?![\d,.]*\d)|[*xX]{2,}\s?(\d{4})(?!\d)',
    caseSensitive: false);
final _merchant = RegExp(
    r"(?:\bat\b|@|\bfrom\b(?! your)|(?<![\u0621-\u064A])(?:عند|لدى|من)(?![\u0621-\u064A])(?! حساب| بطاق| رصيد| محفظ| كارت| رقم))(?!\s+(?:an? |the )?(?:account|acct|a/c|card)\b)\s*([A-Za-z\u0621-\u064A][A-Za-z0-9\u0621-\u064A &'*.\-_]{1,40}?)(?=\s+(?:on|using|with|via|in|dated|بتاريخ|في|يوم|باستخدام|بمبلغ|ببطاق\S*|(?:و?ال)?رصيد\S*|available|avl|balance)(?:[\s.:,]|$)|[,;:\n]|\.(?:\s|$)|\s+\d|$)",
    caseSensitive: false);

/// Who got an instant transfer: "إلى Name رقم مرجعي 123".
final _payee = RegExp(r'(?:إلى|الى)\s+(?!حساب|محفظ|بطاق|رقم)([^\d\n]{2,60}?)\s+ب?رقم مرجعي');

/// Who sent one: "من Name رقم مرجعي 123". Hidden names are left out.
final _payer = RegExp(r'من\s+(?!حساب|محفظ|بطاق|رقم)([^\d\s*][^\d\n]{1,60}?)\s+ب?رقم مرجعي');

/// The company that runs the card machine, put before the shop's name.
final _machine = RegExp(r'^(?:geidea|paymob)\w*\s*\*\s*(?=\S)', caseSensitive: false);

/// "Debited from your balance": the amount after it is what moved.
final _fromBalance = RegExp(
    r'(?:balance (?:was |has been |is )?(?:debited|credited)|(?:خصم|سحب|[إا]ضافة|[إا]يداع) (?:من |[إا]لى |في |ل)?رصيد\S*)[^\d]{0,30}$',
    caseSensitive: false);

/// Reads a bank or wallet SMS. Null if it is not a completed money movement. A
/// [keyword] is what the user says a message like this is, for wording Mint does not know.
BankSms? parseBankSms(String body, {CaptureKind? keyword}) {
  final text = asciiDigits(body);
  if (_ignore.hasMatch(text) || _code.hasMatch(text) || (_numbered.hasMatch(text) && _ask.hasMatch(text))) return null;
  final amounts = _amounts(text);
  final amount = amounts.where((a) {
    final before = text.substring(0, a.start);
    return !_balance.hasMatch(before) || _fromBalance.hasMatch(before);
  }).firstOrNull;
  if (amount == null) return null;
  final debit = _debit.firstMatch(text), credit = _credit.firstMatch(text);
  final known = debit != null || credit != null || _transfer.hasMatch(text);
  if (!known && keyword == null) return null;
  // When both appear ("refund for your purchase"), the first word decides.
  final cameIn = _incoming.hasMatch(text) && !_outgoing.hasMatch(text) && (!_taken.hasMatch(text) || _givenBack.hasMatch(text));
  final isIncome = !_ipnOut.hasMatch(text) &&
      (_ipnIn.hasMatch(text) || cameIn || !known && keyword == CaptureKind.income ||
          (credit != null && (debit == null || credit.start < debit.start)));
  final merchant = ((isIncome ? _payer : _payee).firstMatch(text)?[1] ?? _merchant.firstMatch(text)?[1] ?? '').trim().replaceFirst(_machine, '');
  // "Card payment received: EGP 5000" has no card number.
  final card = _card.allMatches(text).where((m) => !amounts.any((a) => m.end > a.start && m.end <= a.end && m.start < a.start)).firstOrNull;
  final digits = card?[1] ?? card?[2];
  final rest = card == null ? '' : text.substring(card.end);
  final second = RegExp(r'^\s*(?:and|to|و|إلى|الى)\s*[*xX. ]*(\d{4})(?![\d,./:]*\d)').firstMatch(rest)?[1] ??
      _card.allMatches(rest).where((m) => !_amounts(rest).any((a) => m.end > a.start && m.end <= a.end)).map((m) => m[1] ?? m[2]).where((d) => d != digits).firstOrNull;
  bool into(String before) => RegExp(
          r'(?:\b(?:to|into|for|towards)\b(?:\s+[a-z]+){0,3}\s*|(?:إلى|الى|على)\s+(?:\S+\s+)?|(?<![\u0621-\u064A])لل?)$',
          caseSensitive: false)
      .hasMatch(before);
  final (shape, sure) = _shapeOf(text, amount.end, isIncome, merchant);
  return (
    amount: amount.amount,
    currency: amount.currency,
    isIncome: isIncome,
    merchant: merchant,
    cardDigits: digits,
    otherDigits: second,
    intoCard: card != null && into(text.substring(0, card.start)),
    shape: shape,
    sure: sure,
    known: known,
    balance: _readBalance(text, amounts, amount.currency),
    available: _readAvailable(text, amounts),
  );
}

(SmsShape, bool) _shapeOf(String text, int amountEnd, bool isIncome, String merchant) {
  if (_purchase.hasMatch(text)) return (SmsShape.purchase, true);
  if (_own.hasMatch(text)) return (SmsShape.ownTransfer, true);
  if (_cardBill.hasMatch(text)) return merchant.isEmpty ? (SmsShape.cardPayment, true) : (SmsShape.other, false);
  // A fee named after the amount's own sentence is another amount.
  final stop = RegExp(r'\.\s|\n').firstMatch(text.substring(amountEnd))?.start;
  final fee = _withdrawalFee.hasMatch(stop == null ? text : text.substring(0, amountEnd + stop));
  if (fee) return (SmsShape.other, true);
  // Cash put in at a machine may be the user's own.
  if (_withdrawal.hasMatch(text)) return isIncome ? (SmsShape.other, false) : (SmsShape.withdrawal, true);
  if (!isIncome && _maybeWithdrawal.hasMatch(text)) {
    return (merchant.isEmpty ? SmsShape.withdrawal : SmsShape.other, false);
  }
  return (SmsShape.other, true);
}

final _balanceWord = RegExp(r'(?:\bbalance|\bbal\b|\bavl\b|رصيد\S*|الرصيد|(?<!الحد )المتاح)([^\d\n]{0,30})$', caseSensitive: false);
final _bareBalance = RegExp('(?:\\bbalance|\\bbal\\b|رصيد\\S*|الرصيد)([^\\d\\n]{0,30})($_number)(?![\\d/:-]|[.,]\\d)', caseSensitive: false);

/// Words after "balance" that mean the number is something else, or its sign unclear.
final _notBalance = RegExp(r'limit|\b(?:on|at|as of|dated|card|account|ending|due|points)\b|الحد|بتاريخ|يوم|رقم|بطاق|المنتهي|نقاط|[-−]$', caseSensitive: false);

({int amount, String currency})? _readBalance(
    String text, List<({int start, int end, int amount, String currency})> amounts, String currency) {
  for (final a in amounts) {
    final m = _balanceWord.firstMatch(text.substring(0, a.start));
    if (m != null && !_notBalance.hasMatch(m[1]!)) return (amount: a.amount, currency: a.currency);
  }
  final m = _bareBalance.firstMatch(text);
  if (m == null || _notBalance.hasMatch(m[1]!)) return null;
  final amount = parseMoney(m[2]!, currency);
  return amount == null ? null : (amount: amount, currency: currency);
}

final _available = RegExp(
    '(?:\\b(?:available|avail|avl|remaining)\\b\\.?\\s*(?:(?:credit|card)\\s*)?(?:limit|credit|balance)\\b|\\blimit (?:available|remaining)\\b'
    '|(?:(?:الحد|الرصيد|رصيدك|حدك)\\s+(?:الائتمان[يى]\\s+)?)?(?<![\\u0621-\\u064A])المتاح(?![\\u0621-\\u064A]))([^\\d\\n]{0,25})($_number)(?![\\d/:-]|[.,]\\d)',
    caseSensitive: false);

/// Words that make it a part of the limit, such as what can be spent abroad.
final _notAvailable = RegExp(r'\b(?:international|intl|abroad|cash|total|for|before)\b|دولي|خارج|نقد', caseSensitive: false);

/// What is left to spend on the credit card the message is about.
({int amount, String? currency})? _readAvailable(
    String text, List<({int start, int end, int amount, String currency})> amounts) {
  for (final m in _available.allMatches(text)) {
    final before = text.substring(0, m.start), last = before.substring(before.length > 15 ? before.length - 15 : 0);
    if (_notBalance.hasMatch(m[1]!) || _notAvailable.hasMatch(m[1]!) || _notAvailable.hasMatch(last)) continue;
    final number = m.end - m[2]!.length;
    if (amounts.where((a) => a.start < m.end && number < a.end).firstOrNull case final a?) return (amount: a.amount, currency: a.currency);
    final amount = parseMoney(m[2]!, 'EGP');
    if (amount != null) return (amount: amount, currency: null);
  }
  return null;
}

const _categoryKeywords = {
  'groceries': r'carrefour|spinneys|seoudi|metro market|kazyon|\bbim\b|hyper|grocer|supermarket|بقال|سوبر|خضار|كازيون',
  'coffee': r'coffee|cafe|starbucks|costa|cilantro|قهوة|كافيه',
  'food': r'restaurant|tabali|zooba|felfela|cook door|bazooka|hardee|papa john|koshary|kosheri|shawerma|shawarma|كشري|شاورما|طبلي|talabat|elmenus|mcdonald|kfc|pizza|burger|lunch|dinner|breakfast|مطعم|اكل|أكل|غدا|عشا|فطار|طلبات',
  'fuel': r'\bfuel|petrol|gas station|بنزين|سولار',
  'transport': r'uber|careem|indrive|didi|taxi|metro|parking|اوبر|أوبر|تاكسي|مواصلات|مترو',
  'phone': r'vodafone|orange|etisalat|e&|\bwe\b|internet|فودافون|اورنج|انترنت|شحن|^وي$',
  'bills': r'electric|water bill|\bgas\b|fawry|كهربا|مياه|غاز|فوري|فاتورة',
  'home': r'\brent\b|ikea|furniture|إيجار|ايجار',
  'pharmacy': r'pharmac|صيدل',
  'health': r'doctor|clinic|hospital|\blab\b|دكتور|مستشفى|علاج',
  'subscription': r'claude|chatgpt|openai|netflix|spotify|youtube|icloud|shahid|anghami|google one|اشتراك',
  'clothes': r'zara|h&m|namshi|ملابس|هدوم',
  'shopping': r'amazon|noon|jumia|نون|امازون',
  'education': r'school|university|course|udemy|books?\b|مدرسة|جامعة|كورس|دروس',
  'fun': r'cinema|movie|game|playstation|steam|سينما',
  'travel': r'hotel|booking\.com|airbnb|flight|egyptair|فندق|طيران',
  'salary': r'salary|مرتب|راتب',
};

/// Icon key of the category a title most likely belongs to.
String? guessCategoryIcon(String title) {
  for (final e in _categoryKeywords.entries) {
    if (RegExp(e.value, caseSensitive: false).hasMatch(title)) return e.key;
  }
  return null;
}
