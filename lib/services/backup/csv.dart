import '../../l10n/tr.dart';
import '../../repositories/ledger_repository.dart';

/// RFC 4180 CSV.
String toCsv(List<List<String>> rows) => rows.map((r) => r.map(_cell).join(',')).join('\r\n');

String _cell(String v) {
  // Excel runs cells that start with these characters as formulas. SMS
  // merchants are outside input, so make such text inert.
  if (RegExp(r'^[=+\-@\t\r]').hasMatch(v) && num.tryParse(v) == null) v = "'$v";
  return RegExp('[",;\r\n]').hasMatch(v) ? '"${v.replaceAll('"', '""')}"' : v;
}

/// What parts the cells: a comma, a semicolon or a tab, by the first line that has one.
String detectSeparator(String text) {
  final header = text.split('\n').take(20).firstWhere((l) => l.contains(RegExp('[,;\t]')), orElse: () => '');
  int count(String c) => c.allMatches(header).length;
  if (count('\t') > count(',') && count('\t') > count(';')) return '\t';
  return count(';') > count(',') ? ';' : ',';
}

/// Accepts comma, semicolon or tab files, quoted cells and a UTF-8 BOM.
List<List<String>> parseCsv(String input, {String? separator}) {
  final text = input.startsWith('\uFEFF') ? input.substring(1) : input;
  separator ??= detectSeparator(text);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false, quotedRow = 0;
  void endCell() {
    final v = cell.toString();
    row.add(RegExp(r"^'[=+\-@]").hasMatch(v) ? v.substring(1) : v);
    cell.clear();
  }

  void endRow() {
    endCell();
    if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
      quotedRow = rows.length + 1;
    } else if (c == separator) {
      endCell();
    } else if (c == '\n') {
      endRow();
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (quoted) throw RuleException('Row {n} has a cell that opens with a quote (") and never closes it.'.tr({'n': quotedRow}));
  endRow();
  return rows;
}
