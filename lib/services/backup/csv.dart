import '../../repositories/ledger_repository.dart';

/// RFC 4180 CSV.
String toCsv(List<List<String>> rows) => rows.map((r) => r.map(_cell).join(',')).join('\r\n');

String _cell(String v) {
  // Excel runs cells that start with these characters as formulas. SMS
  // merchants are outside input, so make such text inert.
  if (RegExp(r'^[=+\-@\t\r]').hasMatch(v) && num.tryParse(v) == null) v = "'$v";
  return RegExp('[",;\r\n]').hasMatch(v) ? '"${v.replaceAll('"', '""')}"' : v;
}

/// Accepts comma or semicolon files, quoted cells and a UTF-8 BOM.
List<List<String>> parseCsv(String input) {
  final text = input.startsWith('\uFEFF') ? input.substring(1) : input;
  final header = text.split('\n').first;
  final separator = ';'.allMatches(header).length > ','.allMatches(header).length ? ';' : ',';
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
  if (quoted) throw RuleException('Row $quotedRow has a cell that opens with a quote (") and never closes it.');
  endRow();
  return rows;
}
