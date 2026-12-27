import '../models/money.dart';

/// Rule-based parsing of short notes and bank SMS. Runs on device, no AI.

const _currencyWords = {
  'EGP': r'EGP|L\.?E\.?|جنيه(?:ا)?|ج\.?\s?م\.?',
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

typedef BankSms = ({int amount, String currency, bool isIncome, String merchant, String? cardDigits});

final _ignore = RegExp(
    r'\bOTP\b|one[- ]time|verification code|passcode|declined|rejected|unsuccessful|failed|insufficient|كود|رمز (?:التحقق|السري|التفعيل)|الرقم السري|رفض|مرفوض|فشل|لم تتم|غير ناجح',
    caseSensitive: false);

/// Codes to type in. "Approval code 1234" on a receipt is not one, so a code
/// counts only with its number and wording that asks for it.
final _code = RegExp(
    r'\bcode(?: is)?[ :]*\d{4,8}[ ,.]*to (?:confirm|complete|verify|authori[sz]e|approve|proceed)'
    r'|(?<!(?:approval|auth\w*|ref\w*|transaction|merchant|branch)\.? )\bcode(?: is)?[ :]*\d{4,8}[ ,.]*for\b'
    r'|\b(?:use|enter)(?: \w+){0,3} code(?: is)?[ :]*\d{4,8}\b'
    r'|\byour(?: \w+){0,2} (?<!(?:approval|auth\w*|ref\w*|transaction) )code(?: is|:)[ :]*\d{4,8}\b'
    r'|\b\d{4,8} is (?:your|the)(?: \w+){0,3} code\b'
    r"|\b(?:do not|don't|never) share (?:this code|it)\b"
    r'|رمزك?(?: (?:هو|التأكيد|الدخول))*[ :]*\d{4,8}(?!\d)',
    caseSensitive: false);
final _debit = RegExp(
    r'purchase|spent|debited|deducted|withdraw|\bpaid\b|payment|charged|used at|transferred (?:to|from your)|\bsent\b|خصم|شراء|سحب|دفع|مشتريات|تحويل مبلغ|تم تحويل',
    caseSensitive: false);
final _credit = RegExp(
    r'credited|deposit|received|refund|\bsalary\b|added to your|cashback|إيداع|ايداع|إضافة|اضافة|أضيف|استلام|استلمت|استرداد|مرتب|راتب',
    caseSensitive: false);
final _balance = RegExp(r'(?:balance|available|avl|limit|رصيد\S*|الرصيد|المتاح|الحد)[^\d]{0,30}$', caseSensitive: false);
final _card = RegExp(
    r'(?:card|account|acct?|a/c|ending|بطاق\S*|كارت|حساب\S*|المنتهي\S*|رقم)[^\d\n]{0,25}(?:\d{4}[ *xX.\-]+)?(\d{4})(?![\d,.]*\d)|[*xX]{2,}\s?(\d{4})(?!\d)',
    caseSensitive: false);
final _merchant = RegExp(
    r"(?:\bat\b|@|\bfrom\b(?! your)|(?<![\u0621-\u064A])(?:عند|لدى|من)(?![\u0621-\u064A])(?! حساب| بطاق| رصيد))\s*([A-Za-z\u0621-\u064A][A-Za-z0-9\u0621-\u064A &'*.\-_]{1,40}?)(?=\s+(?:on|using|with|via|in|dated|بتاريخ|في|يوم|باستخدام|بمبلغ|ببطاق\S*)(?:\s|$)|[,;:\n]|\.(?:\s|$)|\s+\d|$)",
    caseSensitive: false);

/// Reads a bank or wallet SMS. Null if it is not a completed money movement.
BankSms? parseBankSms(String body) {
  final text = asciiDigits(body);
  if (_ignore.hasMatch(text) || _code.hasMatch(text)) return null;
  final amount = _amounts(text).where((a) => !_balance.hasMatch(text.substring(0, a.start))).firstOrNull;
  if (amount == null) return null;
  final debit = _debit.firstMatch(text), credit = _credit.firstMatch(text);
  if (debit == null && credit == null) return null;
  // When both appear ("refund for your purchase"), the first word decides.
  final isIncome = debit == null || (credit != null && credit.start < debit.start);
  final card = _card.firstMatch(text);
  return (
    amount: amount.amount,
    currency: amount.currency,
    isIncome: isIncome,
    merchant: _merchant.firstMatch(text)?[1]?.trim() ?? '',
    cardDigits: card?[1] ?? card?[2],
  );
}

const _categoryKeywords = {
  'groceries': r'carrefour|spinneys|seoudi|metro market|kazyon|\bbim\b|hyper|grocer|supermarket|بقال|سوبر|خضار|كازيون',
  'coffee': r'coffee|cafe|starbucks|costa|cilantro|قهوة|كافيه',
  'food': r'restaurant|talabat|elmenus|mcdonald|kfc|pizza|burger|lunch|dinner|breakfast|مطعم|اكل|أكل|غدا|عشا|فطار|طلبات',
  'transport': r'uber|careem|indrive|didi|taxi|metro|fuel|petrol|gas station|parking|بنزين|اوبر|أوبر|تاكسي|مواصلات|مترو',
  'phone': r'vodafone|orange|etisalat|e&|\bwe\b|internet|فودافون|اورنج|انترنت|شحن',
  'bills': r'electric|water bill|\bgas\b|fawry|كهربا|مياه|غاز|فوري|فاتورة',
  'home': r'\brent\b|ikea|furniture|إيجار|ايجار',
  'health': r'pharmac|doctor|clinic|hospital|\blab\b|صيدل|دكتور|مستشفى|علاج',
  'subscription': r'netflix|spotify|youtube|icloud|shahid|anghami|google one|اشتراك',
  'shopping': r'amazon|noon|jumia|zara|h&m|namshi|نون|امازون|ملابس|هدوم',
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
