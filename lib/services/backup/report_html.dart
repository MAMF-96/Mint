import 'dart:convert';

import '../../data/db/database.dart';
import '../../l10n/tr.dart';
import '../../models/insights.dart';
import '../../models/money.dart';
import '../../models/reports.dart';

String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

/// A report to print or keep: one file, no scripts, nothing loaded from
/// elsewhere. Every text goes through [HtmlEscape], because titles can come from bank messages.
String reportHtml({
  required List<Txn> txns,
  List<Refund> refunds = const [],
  List<TxnPart> parts = const [],
  required Map<int, String> categories,
  required Map<int, String> accounts,
  required Rates rates,

  /// [from] is the first day and [to] the last. Null is no limit.
  DateTime? from,
  DateTime? to,
  required DateTime madeOn,
}) {
  final base = rates.base;
  final counted = countedTxns(txns, refunds, parts);
  final s = Summary(counted, rates);
  String e(String v) => const HtmlEscape().convert(v);
  // Amounts and dates read left to right inside Arabic too.
  String money(int v, String currency, {bool sign = false}) =>
      '<td class="n"><bdi dir="ltr">${e(moneyText(v, currency, sign: sign))}</bdi></td>';
  String day(DateTime d) => '<bdi dir="ltr">${_iso(d)}</bdi>';
  String heads(List<String> names) => '<tr>${[for (final n in names) '<th>${e(n.tr())}</th>'].join()}</tr>';

  String table(String title, String first, List<Slice<Object?>> rows, String Function(Slice<Object?>) name) => rows.isEmpty
      ? ''
      : '<h2>${e(title.tr())}</h2><table><thead>${heads([first, 'Transactions', 'Total'])}</thead><tbody>${[
          for (final r in rows)
            '<tr><td dir="auto">${e(name(r))}</td><td class="n">${r.count}</td>${money(r.total, base)}</tr>',
        ].join()}</tbody></table>';

  final range = from == null && to == null
      ? e('All dates'.tr())
      : '${from == null ? '…' : day(from)} – ${to == null ? '…' : day(to)}';
  final title = e('Mint report'.tr());
  return '''
<!DOCTYPE html>
<html lang="${useArabic ? 'ar' : 'en'}" dir="${useArabic ? 'rtl' : 'ltr'}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<style>
body { font: 14px/1.5 sans-serif; color: #26332d; margin: 24px auto; max-width: 900px; padding: 0 16px; }
h1 { font-size: 24px; margin-bottom: 0; } h2 { font-size: 17px; margin: 28px 0 8px; }
table { border-collapse: collapse; width: 100%; }
th, td { text-align: start; vertical-align: top; padding: 6px 8px; border-bottom: 1px solid #d5dbd6; }
th { border-bottom: 2px solid #2f6f5a; } .n { text-align: end; white-space: nowrap; }
.warn { border: 1px solid #a8483f; padding: 8px 12px; }
thead { display: table-header-group; } tr { break-inside: avoid; }
@media print { body { margin: 0; max-width: none; } }
</style>
</head>
<body>
<h1>$title</h1>
<p>$range<br>${e('Made on'.tr())} ${day(madeOn)}</p>
${s.missingRates.isEmpty ? '' : '<p class="warn">${e('{currencies} not included in totals: no exchange rate was set.'.tr({'currencies': s.missingRates.join(', ')}))}</p>'}
<table><tbody>
<tr><td>${e('Income'.tr())}</td>${money(s.income, base)}</tr>
<tr><td>${e('Spending'.tr())}</td>${money(s.expense, base)}</tr>
<tr><td>${e('Saved'.tr())}</td>${money(s.income - s.expense, base)}</tr>
</tbody></table>
${table('Spending by category', 'Category', slices(counted, rates, (t) => t.categoryId), (r) => (categories[r.key] ?? 'No category').tr())}
${table('Income by category', 'Category', slices(counted, rates, (t) => t.categoryId, type: TxType.income), (r) => (categories[r.key] ?? 'No category').tr())}
${table('Spending by account', 'Account', slices(counted, rates, (t) => t.accountId), (r) => (accounts[r.key] ?? 'No account').tr())}
<h2>${e('Transactions'.tr())}</h2>
<table><thead>${heads(['Date', 'Title', 'Category', 'Account', 'Amount'])}</thead><tbody>
${[
    for (final t in txns)
      '<tr><td>${day(t.date)}</td>'
          '<td dir="auto">${e(t.title)}${t.note.isEmpty ? '' : '<br><small>${e(t.note)}</small>'}</td>'
          '<td dir="auto">${e((categories[t.categoryId] ?? t.type.label).tr())}</td>'
          '<td dir="auto">${e([(accounts[t.accountId] ?? '').tr(), if (t.toAccountId != null) (accounts[t.toAccountId] ?? '').tr()].join(' > '))}</td>'
          '${money(t.type.isOut && t.type != TxType.transfer ? -t.amount : t.amount, t.currency, sign: t.type != TxType.transfer)}</tr>',
  ].join('\n')}
</tbody></table>
</body>
</html>
''';
}
