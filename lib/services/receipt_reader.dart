import 'package:flutter/services.dart';

import '../l10n/tr.dart';
import '../models/brands.dart';
import '../models/money.dart';
import '../repositories/ledger_repository.dart';

/// What a receipt says. [amount] is in minor units of the currency asked for.
typedef Receipt = ({int? amount, DateTime? date, String shop});

const _channel = MethodChannel('mint/receipt');

/// Reads a receipt photo on the phone itself. See Receipts.kt.
Future<Receipt> readReceipt(Uint8List photo, String currency) async {
  try {
    final text = await _channel.invokeListMethod<String>('read', photo);
    return parseReceipt(text![0], currency, english: text[1]);
  } on PlatformException {
    throw RuleException('This photo could not be read. Type the amount yourself.'.tr());
  }
}

final _marks = RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069\u064B-\u0652\u0640]');

String _fold(String s) =>
    s.toLowerCase().replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ى', 'ي').replaceAll('ة', 'ه');

const _total = r'\bt[o0]ta[l1i|](?:\b|amount)|(?:ال)?اجما[لا]*ي|المجموع';
final _surely = RegExp(
    r'grand ?t[o0]ta[l1i|]|\b(?:amount|balance|total) ?(?:due|payable)|to pay\b|المطلوب|المستحق|اجمالي الفاتوره|الاجمالي النهائي');
final _maybe = RegExp('$_total|\\bnet(?:\\b|amount|total)|(?:ال)?صافي');

/// Lines whose amount is not the price of the whole purchase.
final _not = RegExp(
    r'sub.?t[o0]ta|\bcash|change|tender|\bpaid|discount|saving|you saved|items|\bqty|weight|points|before|excl|visa|master ?card'
    r'|الفرعي|المدفوع|الباقي|المتبقي|نقدي|كاش|خصم|عدد|الاصناف|قبل|وزن|نقاط|فيزا');
final _tax = RegExp(r'\btax|\bvat\b|ضريب');
final _taxIncluded = RegExp(r'incl|شامل');

final _number = RegExp(r'(?<![\d.,/:*-])\d+(?:[.,]\d+)*(?![\d/:*%-]|\s*%)');

/// The amounts in a line. [exact] ones show their decimals.
List<({int amount, bool exact})> _amounts(String line, String currency) => [
      for (final m in _number.allMatches(line))
        if (_amount(m[0]!, currency) case final a? when a > 0) (amount: a, exact: RegExp(r'[.,]\d{1,2}$|\.\d{3}$').hasMatch(m[0]!)),
    ];

int? _amount(String s, String currency) {
  // "18.249,00" and "18.249.00": only the last mark can be the decimal one.
  final last = s.lastIndexOf(RegExp('[.,]'));
  final decimals = last < 0 ? 0 : s.length - last - 1;
  if (last >= 0 && s.indexOf(RegExp('[.,]')) < last && decimals < 3) {
    return parseMoney('${s.substring(0, last).replaceAll(RegExp('[.,]'), '')}.${s.substring(last + 1)}', currency);
  }
  return parseMoney(s, currency);
}

/// Letters taken for digits inside an amount ("62O.67"), and spaces around its
/// marks ("620 .67", "18, 499.00").
// shortcut: "18 499.00" is read as 499, because "Total 3 620.67" counts items; revisit if shops here group with spaces.
String _repair(String line) => line
    .replaceAllMapped(RegExp(r'(?<![A-Za-z\d])[\dOoIl|SB]*\d[\dOoIl|SB]*\s?[.,]\s?[\dOoIl|SB]{2}(?![A-Za-z\d])|(?<![A-Za-z\d])[OoIl|SB][\dOoIl|SB]*[.,][\dOoIl|SB]*\d[\dOoIl|SB]*(?![A-Za-z\d])'),
        (m) => m[0]!.replaceAll(RegExp('[Oo]'), '0').replaceAll(RegExp('[Il|]'), '1').replaceAll('S', '5').replaceAll('B', '8'))
    .replaceAllMapped(RegExp(r'(\d) ?([.,]) ?(?=\d{2,3}(?!\d))'), (m) => '${m[1]}${m[2]}');

List<String> _lines(String text) => [
      for (final l in asciiDigits(text).replaceAll(_marks, '').split('\n')) l.replaceAll(RegExp(r'\s+'), ' ').trim(),
    ];

/// Finds the total, the day and the shop in the text of a receipt. [english] is
/// the same photo read as English only: Arabic words come out as noise, but
/// numbers beside them come out right far more often.
Receipt parseReceipt(String text, String currency, {String english = '', DateTime? now}) {
  var lines = _lines(text), numbers = _lines(english);
  if (numbers.length != lines.length) numbers = lines;
  final used = [for (var i = 0; i < lines.length; i++) if (lines[i].isNotEmpty || numbers[i].isNotEmpty) i];
  lines = [for (final i in used) lines[i]];
  numbers = [for (final i in used) numbers[i]];
  return (
    amount: _findTotal(lines, numbers, currency),
    date: _findDate([...lines, ...numbers], now ?? DateTime.now()),
    shop: _findShop(lines),
  );
}

/// The first total can be the one before tax: price, tax and total add up.
int _withTax(int total, List<int> below) =>
    below.length > 1 && total + below[0] == below[1] ? below[1] : total;

int? _findTotal(List<String> lines, List<String> numbers, String currency) {
  List<({int amount, bool exact})> read(String l) => _findDates(l).isEmpty ? _amounts(_repair(l), currency) : const [];
  final rows = [
    for (final (i, l) in lines.indexed)
      (text: _fold(l), amounts: read(numbers[i]).any((a) => a.exact) ? read(numbers[i]) : read(l)),
  ];
  // Beside prices with decimals, a number without them lost its dot or is not a price.
  final exact = rows.any((r) => r.amounts.any((a) => a.exact));
  int? largest(Iterable<({int amount, bool exact})> amounts) =>
      amounts.where((a) => a.exact || !exact && a.amount >= 10 * minorUnits(currency)).map((a) => a.amount).fold<int?>(null, (m, a) => m == null || a > m ? a : m);
  bool counts(String s) => !_not.hasMatch(s) && (!_tax.hasMatch(s) || _taxIncluded.hasMatch(s));

  // The last one: a net after a discount, or a total after the net and the tax.
  var named = false;
  for (final words in [_surely, _maybe]) {
    for (var i = rows.length - 1; i >= 0; i--) {
      if (!words.hasMatch(rows[i].text) || !counts(rows[i].text)) continue;
      named = true;
      final own = largest(rows[i].amounts);
      if (own != null) return _withTax(own, rows.skip(i + 1).where((r) => !_not.hasMatch(r.text)).map((r) => largest(r.amounts)).nonNulls.toList());
    }
  }
  if (!exact) return null;
  // The words were not readable: total, cash and change, or price, tax and total, still add up.
  final sums = [for (final r in rows) ?largest(r.amounts)];
  for (var i = sums.length - 3; i >= 0; i--) {
    if (sums[i + 1] - sums[i + 2] == sums[i]) return sums[i];
  }
  for (var i = sums.length - 3; i >= 0; i--) {
    if (sums[i] + sums[i + 1] == sums[i + 2]) return sums[i + 2];
  }
  // The largest of several was wrong more often than right: the cash paid, or an item.
  final all = {for (final r in rows) if (counts(r.text)) ?largest(r.amounts)};
  return all.length == 1 && !named ? all.single : null;
}

const _mark = r' ?[/\\.|\[\]-]{1,3} ?';
final _yearFirst = RegExp('(?<!\\d)(20\\d\\d)$_mark(\\d{1,2})$_mark(\\d{1,2})(?!\\d)');
final _dayFirst = RegExp('(?<![\\d.,])(\\d{1,2})$_mark(\\d{1,2})$_mark(20\\d\\d|\\d\\d)(?![\\d.,]*\\d)');

List<DateTime> _findDates(String line) => [
      for (final (y, m, d) in [
        for (final x in _yearFirst.allMatches(line)) (x[1]!, x[2]!, x[3]!),
        for (final x in _dayFirst.allMatches(line)) (x[3]!, x[2]!, x[1]!),
      ])
        if (DateTime(int.parse(y) % 100 + 2000, int.parse(m), int.parse(d)) case final date
            when date.month == int.parse(m) && date.day == int.parse(d))
          date,
    ];

/// Not in the future, and not older than a year.
DateTime? _findDate(List<String> lines, DateTime now) => [
      for (final l in lines) ..._findDates(l),
    ].where((d) => !d.isAfter(now) && d.isAfter(DateTime(now.year - 1, now.month, now.day - 1))).firstOrNull;

final _notShop = RegExp(
    r'\btax|\bvat\b|\btel|phone|mobile|hotline|invoice|receipt|\border|\bdate|\btime|cashier|branch|welcome|thank'
    r'|ضريب|تليفون|هاتف|موبايل|فاتوره|ايصال|التاريخ|الوقت|كاشير|(?<![\u0621-\u064A])(?:فرع|شارع|رقم|بسم)|مرحبا|اهلا|شكرا');

String _findShop(List<String> lines) {
  final top = [
    for (final l in lines.take(8).takeWhile((l) => !_maybe.hasMatch(_fold(l))))
      if (!_notShop.hasMatch(_fold(l)))
        if (l.replaceAll(RegExp('^[^A-Za-z0-9\u0621-\u064A]+|[^A-Za-z0-9\u0621-\u064A)]+\$'), '') case final name
            when RegExp('[A-Za-z\u0621-\u064A]').allMatches(name).length >= 3 && name.length <= 40)
          name,
  ];
  // Mostly letters: anything else is an address, an item or noise.
  return top.where((l) => brandOf(l) != null).firstOrNull ??
      top.take(3).where((l) => RegExp('[A-Za-z\u0621-\u064A ]').allMatches(l).length >= l.length * .8 && RegExp('[A-Za-z\u0621-\u064A]{3}').hasMatch(l)).firstOrNull ??
      '';
}
