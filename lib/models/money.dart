import 'dart:math';

import 'package:intl/intl.dart';

import '../l10n/tr.dart';

/// Currencies offered in pickers. Any other code still displays correctly.
const currencies = [
  'EGP', 'USD', 'EUR', 'GBP', 'SAR', 'AED', 'KWD', 'QAR', 'BHD', 'OMR', 'JOD', 'LYD', 'TRY', 'CHF', 'CAD', 'CNY', 'JPY', //
];

const _decimals = {'KWD': 3, 'BHD': 3, 'OMR': 3, 'JOD': 3, 'LYD': 3, 'TND': 3, 'IQD': 3, 'JPY': 0};

int decimalsOf(String currency) => _decimals[currency] ?? 2;
int minorUnits(String currency) => pow(10, decimalsOf(currency)).toInt();

/// The user hid all amounts. Set by hideAmountsProvider. Only text for display
/// reads it: [formatMoney], [formatCompact] and [hideDigits]. Fields, CSV and
/// backups use [moneyToInput], which never hides anything.
bool hideAmounts = false;

/// Text that is not ours, such as a bank message, without its numbers while amounts are hidden.
String hideDigits(String text) =>
    hideAmounts ? text.replaceAll(RegExp('[0-9٠-٩۰-۹][0-9٠-٩۰-۹.,٫٬]*'), '•••') : text;

/// Keeps [text] in one left-to-right piece inside Arabic: amounts, file names.
String ltr(String text) => useArabic ? '\u2066$text\u2069' : text;

/// 123450 EGP minor units -> "EGP 1,234.5".
String formatMoney(int minor, String currency, {bool sign = false}) =>
    useArabic && currency == 'EGP'
        // The number first and then the pound, as it is read.
        ? '\u2067\u2066${hideAmounts ? '•••' : _number(minor, currency, sign: sign)}\u2069 ج.م\u2069'
        : ltr(hideAmounts ? '$currency •••' : moneyText(minor, currency, sign: sign));

/// What stands next to an amount being typed.
String currencySign(String currency) => useArabic && currency == 'EGP' ? 'ج.م' : currency;

/// [formatMoney] for files, which never hide anything.
String moneyText(int minor, String currency, {bool sign = false}) {
  final number = _number(minor, currency, sign: sign), at = number.startsWith(RegExp('[−+]')) ? 1 : 0;
  return '${number.substring(0, at)}$currency ${number.substring(at)}';
}

String _number(int minor, String currency, {bool sign = false}) {
  final digits = decimalsOf(currency);
  final whole = minor % minorUnits(currency) == 0;
  final text = NumberFormat.currency(symbol: '', decimalDigits: whole ? 0 : digits, locale: 'en_US')
      .format(minor.abs() / minorUnits(currency));
  final prefix = minor < 0 ? '−' : (sign && minor > 0 ? '+' : '');
  return '$prefix$text';
}

/// For axis ticks and tight spaces: "12.5K".
String formatCompact(int minor, String currency) => hideAmounts
    ? '•••'
    : ltr(NumberFormat.compact(locale: 'en_US').format(minor / minorUnits(currency)));

/// Plain number for text fields and CSV, without grouping.
String moneyToInput(int minor, String currency) {
  final digits = decimalsOf(currency);
  final text = (minor / minorUnits(currency)).toStringAsFixed(digits);
  return digits > 0 && text.endsWith('.${'0' * digits}') ? text.substring(0, text.length - digits - 1) : text;
}

/// Arabic-Indic and Persian digits and separators to ASCII.
String asciiDigits(String s) => s
    .replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}')
    .replaceAllMapped(RegExp('[۰-۹]'), (m) => '${m[0]!.codeUnitAt(0) - 0x6F0}')
    .replaceAll('٫', '.')
    .replaceAll('٬', ',');

/// ASCII digits with a dot for decimals and no grouping. A comma groups
/// thousands ("1,250") unless it can only be a decimal comma ("12,50", "1.250,75").
String plainNumber(String input) {
  final s = asciiDigits(input).replaceAll(RegExp(r'\s'), '');
  final decimalComma = s.contains('.')
      ? s.lastIndexOf(',') > s.lastIndexOf('.')
      : RegExp(r'^-?(0?,\d+|\d+,(\d{1,2}|\d{4,}))$').hasMatch(s);
  return decimalComma ? s.replaceAll('.', '').replaceAll(',', '.') : s.replaceAll(',', '');
}

/// Parses user input to minor units. Null if it is not a plain number.
int? parseMoney(String input, String currency) {
  final s = plainNumber(input);
  if (!RegExp(r'^-?(\d{1,12}(\.\d*)?|\.\d+)$').hasMatch(s)) return null;
  return (double.parse(s) * minorUnits(currency)).round();
}

/// What InstaPay takes from a transfer in EGP: 0.1%, at least 50 piastres and
/// at most 20 pounds. The user can change it, because banks may charge differently.
int instapayFee(int amount) => (amount / 1000).round().clamp(50, 2000);

/// Exchange rates, from the internet or typed in: one unit of a currency in [base].
class Rates {
  const Rates(this.base, this.perUnit);
  final String base;
  final Map<String, double> perUnit;

  double? rateOf(String currency) => currency == base ? 1 : perUnit[currency];

  /// Null when a rate is missing. Callers must surface that, not assume 1:1.
  int? convert(int minor, String from, String to) {
    if (from == to) return minor;
    final a = rateOf(from), b = rateOf(to);
    if (a == null || b == null) return null;
    return (minor / minorUnits(from) * a / b * minorUnits(to)).round();
  }

  int? toBase(int minor, String from) => convert(minor, from, base);
}
