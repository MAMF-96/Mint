import 'dart:convert';
import 'dart:math' as math;

import '../../l10n/tr.dart';
import '../../models/enums.dart';
import '../../models/money.dart';
import '../../repositories/ledger_repository.dart';
import 'backup_service.dart';
import 'csv.dart';

/// What a column of a foreign CSV can hold.
enum CsvField {
  date('Date', {'date', 'transaction date', 'posting date', 'value date', 'التاريخ', 'تاريخ', 'تاريخ العملية', 'تاريخ المعاملة'}),
  amount('Amount', {'amount', 'value', 'transaction amount', 'المبلغ', 'مبلغ', 'القيمة', 'قيمة العملية'}),
  debit('Money out', {'debit', 'debit amount', 'withdrawal', 'withdrawals', 'paid out', 'money out', 'مدين', 'سحب', 'خصم', 'المدين'}),
  credit('Money in', {'credit', 'credit amount', 'deposit', 'deposits', 'paid in', 'money in', 'دائن', 'إيداع', 'ايداع', 'إضافة', 'الدائن'}),
  title('Title', {'title', 'description', 'details', 'merchant', 'payee', 'narrative', 'narration', 'memo', 'البيان', 'الوصف', 'وصف', 'التفاصيل', 'بيان'}),
  category('Category', {'category', 'الفئة', 'فئة', 'التصنيف', 'القسم'}),
  account('Account', {'account', 'account name', 'wallet', 'الحساب', 'حساب', 'المحفظة'}),
  currency('Currency', {'currency', 'ccy', 'العملة', 'عملة'});

  const CsvField(this.label, this.names);
  final String label;

  /// Usual headings, lower case.
  final Set<String> names;
}

/// How to read a CSV that is not Mint's own.
class CsvMapping {
  const CsvMapping(this.columns, {this.dayFirst = true, this.swap = false, this.accountId});

  /// The column index of each field that has one.
  final Map<CsvField, int> columns;
  final bool dayFirst;

  /// Money in and money out trade places, for files that mark spending as positive.
  final bool swap;

  /// Where rows without a known account go.
  final int? accountId;

  bool get isComplete =>
      columns.containsKey(CsvField.date) &&
      (columns.containsKey(CsvField.amount) || columns.containsKey(CsvField.debit) || columns.containsKey(CsvField.credit));

  String toJson() => jsonEncode({
        'columns': {for (final e in columns.entries) e.key.name: e.value},
        'dayFirst': dayFirst, 'swap': swap, 'accountId': accountId,
      });

  /// Null for text that does not fit a file with [width] columns.
  static CsvMapping? fromJson(String? text, int width) {
    try {
      final json = jsonDecode(text!) as Map;
      final columns = {
        for (final e in (json['columns'] as Map).entries) CsvField.values.byName(e.key as String): e.value as int,
      };
      if (columns.values.any((i) => i < 0 || i >= width)) return null;
      return CsvMapping(columns,
          dayFirst: json['dayFirst'] as bool, swap: json['swap'] as bool, accountId: json['accountId'] as int?);
    } catch (_) {
      return null; // Nothing remembered, or a damaged setting.
    }
  }
}

/// A CSV split into its headings and rows. Banks often put a few lines about
/// the account above the headings, and some files have no headings at all.
class CsvTable {
  CsvTable(this.rows, this.first)
      : hasHeader = !rows[first].any((c) => _looksLikeDate(c)),
        width = rows.fold(0, (w, r) => math.max(w, r.length));

  factory CsvTable.parse(String text, {String? separator}) {
    final rows = parseCsv(text, separator: separator);
    if (rows.isEmpty) throw RuleException('The file is empty.'.tr());
    int filled(List<String> r) => r.where((c) => c.trim().isNotEmpty).length;
    final top = rows.take(20).toList();
    final most = top.fold(0, (m, r) => math.max(m, filled(r)));
    return CsvTable(rows, top.indexWhere((r) => filled(r) == most));
  }

  final List<List<String>> rows;

  /// The row with the headings, or the first with data when there are none.
  final int first;
  final bool hasHeader;
  final int width;

  List<String> get header => [
        for (var i = 0; i < width; i++)
          if (hasHeader && i < rows[first].length && rows[first][i].trim().isNotEmpty)
            rows[first][i].trim()
          else
            'Column {n}'.tr({'n': i + 1}),
      ];

  /// Rows with data, each with its place in the file from 1.
  Iterable<(int, List<String>)> get data =>
      rows.indexed.skip(hasHeader ? first + 1 : first).map((r) => (r.$1 + 1, r.$2));

  String cell(List<String> row, int? column) => column == null || column >= row.length ? '' : row[column].trim();

  /// Mint's own files, and ones made for Mint, need no mapping.
  bool get isMint {
    final names = {for (final h in rows.first) h.trim().toLowerCase().replaceAll(' ', '_')};
    if (!names.containsAll(const ['date', 'amount'])) return false;
    final type = rows.first.indexWhere((h) => h.trim().toLowerCase() == 'type');
    if (type < 0) return names.every(BackupService.csvHeader.contains);
    // Banks have a "Type" column too, with "Debit" and "Credit" in it.
    final types = {for (final t in TxType.values) t.name.toLowerCase(), ''};
    return rows.skip(1).every((r) => types.contains(cell(r, type).toLowerCase()));
  }

  /// Under which setting the mapping for files with these headings is kept.
  String get settingKey => 'csvMap:${hasHeader ? rows[first].map((c) => c.trim().toLowerCase()).join('|') : 'none$width'}';

  /// The mapping its headings suggest.
  CsvMapping guess() {
    final columns = <CsvField, int>{};
    for (final f in CsvField.values) {
      final names = [for (final h in header) h.toLowerCase()];
      var i = names.indexWhere((h) => f.names.contains(h) && !columns.containsValue(names.indexOf(h)));
      // "Amount (EGP)", "Transaction Date & Time".
      if (i < 0) {
        i = names.indexed
            .where((h) => !columns.containsValue(h.$1) && f.names.any((n) => n.length > 3 && h.$2.contains(n)))
            .map((h) => h.$1)
            .firstOrNull ?? -1;
      }
      if (i >= 0) columns[f] = i;
    }
    // One of the two beside an amount is a "DR/CR" mark, not money.
    if (columns.containsKey(CsvField.debit) && columns.containsKey(CsvField.credit)) {
      columns.remove(CsvField.amount);
    } else if (columns.containsKey(CsvField.amount)) {
      columns
        ..remove(CsvField.debit)
        ..remove(CsvField.credit);
    }
    if (!columns.containsKey(CsvField.date)) {
      final i = [for (var c = 0; c < width; c++) c]
          .where((c) => !columns.containsValue(c) && data.take(5).any((r) => _looksLikeDate(cell(r.$2, c))))
          .firstOrNull;
      if (i != null) columns[CsvField.date] = i;
    }
    return CsvMapping(columns, dayFirst: dayFirst(columns[CsvField.date]) ?? true);
  }

  /// True for 31/12, false for 12/31, null when the dates fit both or neither.
  bool? dayFirst(int? column) {
    var day = false, month = false;
    for (final (_, row) in data) {
      final m = _numericDate.firstMatch(asciiDigits(cell(row, column)));
      if (m == null) continue;
      if (int.parse(m[1]!) > 12) day = true;
      if (int.parse(m[2]!) > 12) month = true;
    }
    return day == month ? null : day;
  }

  /// The rows as Mint's own format, for [BackupService.previewRows].
  ({List<(int, List<String>)> rows, List<String> problems}) read(CsvMapping m) {
    final problems = <String>[];
    final out = <(int, List<String>)>[];
    int? at(CsvField f) => m.columns[f];
    final amounts = {
      for (final f in [CsvField.amount, CsvField.debit, CsvField.credit])
        if (at(f) case final c?) f: _AmountColumn([for (final (_, r) in data) cell(r, c)]),
    };
    for (final (n, row) in data) {
      final rawDate = cell(row, at(CsvField.date));
      final date = parseCsvDate(rawDate, dayFirst: m.dayFirst);
      if (date == null) {
        problems.add('Row {n}: the date "{value}" cannot be read'.tr({'n': n, 'value': rawDate}));
        continue;
      }
      double? number(CsvField f) => amounts[f]?.read(cell(row, at(f)));
      final signed = at(CsvField.amount) != null
          ? number(CsvField.amount)
          : switch ((number(CsvField.debit)?.abs() ?? 0, number(CsvField.credit)?.abs() ?? 0)) {
              (final debit, 0) => -debit,
              (0, final credit) => credit,
              _ => null, // Both filled in: which one is meant?
            };
      if (signed == null || signed == 0) {
        problems.add('Row {n}: the amount "{value}" cannot be read'.tr({
          'n': n,
          'value': [for (final f in amounts.keys) cell(row, at(f))].where((c) => c.isNotEmpty).join(' / '),
        }));
        continue;
      }
      // Without a single minus, one column of amounts is a list of spending.
      final spending = (signed < 0 || at(CsvField.amount) != null && !amounts[CsvField.amount]!.hasNegatives) != m.swap;
      out.add((
        n,
        [
          date.toIso8601String().substring(0, 16),
          (spending ? TxType.expense : TxType.income).name,
          cell(row, at(CsvField.title)),
          signed.abs().toStringAsFixed(3),
          _currencyCode(cell(row, at(CsvField.currency))),
          cell(row, at(CsvField.account)),
          cell(row, at(CsvField.category)),
        ],
      ));
    }
    return (rows: out, problems: problems);
  }

  static const readHeader = ['date', 'type', 'title', 'amount', 'currency', 'account', 'category'];
}

final _numericDate = RegExp(r'^(\d{1,2})[-/. ](\d{1,2})[-/. ](\d{4}|\d{2})(?!\d)');
final _isoDate = RegExp(r'^(\d{4})[-/.]?(\d{2}|(?<=[-/.])\d)[-/.]?(\d{1,2})(?!\d)');
final _dayNameDate = RegExp(r'^(\d{1,2})[-/. ]*([^\d\s\-/.,]+)[-/., ]*(\d{4}|\d{2})(?!\d)');
final _nameDayDate = RegExp(r'^([^\d\s\-/.,]+)[-/. ]*(\d{1,2})(?!\d)[-/., ]*(\d{4})');
final _time = RegExp(r'(\d{1,2}):(\d{2})(?::\d{2})?\s*([AaPp][Mm]|[صم](?!\S))?');

const _months = [
  ['jan', 'يناير'], ['feb', 'فبراير'], ['mar', 'مارس'], ['apr', 'أبريل', 'ابريل', 'إبريل'], ['may', 'مايو'], //
  ['jun', 'يونيو', 'يونيه'], ['jul', 'يوليو', 'يوليه'], ['aug', 'أغسطس', 'اغسطس'], ['sep', 'سبتمبر'],
  ['oct', 'أكتوبر', 'اكتوبر'], ['nov', 'نوفمبر'], ['dec', 'ديسمبر'],
];

bool _looksLikeDate(String s) => parseCsvDate(s, dayFirst: true) != null || parseCsvDate(s, dayFirst: false) != null;

/// Reads the dates banks write: 31/12/2027, 12-31-27, 2027-12-31, 31 Dec 2027,
/// with or without a time. Null when it is no real date.
DateTime? parseCsvDate(String input, {required bool dayFirst}) {
  final s = asciiDigits(input).trim();
  int month(String name) => _months.indexWhere((m) => m.any(name.toLowerCase().startsWith)) + 1;
  final int y, mo, d;
  if (_isoDate.firstMatch(s) case final m?) {
    (y, mo, d) = (int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  } else if (_numericDate.firstMatch(s) case final m?) {
    final (a, b) = (int.parse(m[1]!), int.parse(m[2]!));
    (y, mo, d) = (int.parse(m[3]!), dayFirst ? b : a, dayFirst ? a : b);
  } else if (_dayNameDate.firstMatch(s) case final m?) {
    (y, mo, d) = (int.parse(m[3]!), month(m[2]!), int.parse(m[1]!));
  } else if (_nameDayDate.firstMatch(s) case final m?) {
    (y, mo, d) = (int.parse(m[3]!), month(m[1]!), int.parse(m[2]!));
  } else {
    return null;
  }
  final year = y < 100 ? 2000 + y : y;
  var hour = 0, minute = 0;
  if (_time.firstMatch(s) case final t?) {
    final h = int.parse(t[1]!), half = t[3]?.toLowerCase();
    hour = half == null ? h : h % 12 + (half.startsWith('p') || half == 'م' ? 12 : 0);
    minute = int.parse(t[2]!);
    if (hour > 23 || minute > 59) (hour, minute) = (0, 0);
  }
  final date = DateTime(year, mo, d, hour, minute);
  // DateTime rolls 31 Feb over to March: reject instead.
  return year > 1900 && mo > 0 && date.month == mo && date.day == d ? date : null;
}

/// A column of amounts, read the same way from top to bottom.
class _AmountColumn {
  _AmountColumn(Iterable<String> cells) {
    var comma = false, dot = false;
    for (final c in cells) {
      final (text, negative) = _bare(c);
      if (negative) hasNegatives = true;
      if (RegExp(r'\.\d{1,2}$').hasMatch(text)) dot = true;
      if (RegExp(r',\d{1,2}$').hasMatch(text)) comma = true;
    }
    _decimalComma = comma && !dot;
  }

  bool hasNegatives = false;

  /// One "12,50" shows that "1.250" further down is a thousand and not 1.25.
  late final bool _decimalComma;

  double? read(String cell) {
    final (text, negative) = _bare(cell);
    final plain = _decimalComma ? text.replaceAll('.', '').replaceAll(',', '.') : plainNumber(text);
    if (!RegExp(r'^(\d{1,12}(\.\d*)?|\.\d+)$').hasMatch(plain)) return null;
    final v = double.parse(plain);
    return negative ? -v : v;
  }

  /// Digits and separators only, and whether it is written as negative:
  /// "-5", "5-", "(5)" or "5 DR".
  static (String, bool) _bare(String cell) {
    final s = asciiDigits(cell).replaceAll('−', '-').trim();
    final negative = s.contains('-') || (s.startsWith('(') && s.endsWith(')')) || RegExp(r'\bDR\b', caseSensitive: false).hasMatch(s);
    // From the first digit to the last, so a currency at either end does no harm.
    // Letters in between mean it is no number.
    final digits = (RegExp(r'\d(?:.*\d)?').stringMatch(s) ?? '').replaceAll(RegExp(r"[\s']"), '');
    return (RegExp(r'^[-+(\s]*[.,]\d').hasMatch(s) ? '0.$digits' : digits, negative);
  }
}

/// "EGP" for what banks call the pound. Other text stays, so an unknown one is reported.
String _currencyCode(String s) {
  final t = s.replaceAll(RegExp(r'[\s.]'), '').toUpperCase();
  return const {'LE', 'جم', 'جنيه', 'جنيهمصري'}.contains(t) ? 'EGP' : t;
}
