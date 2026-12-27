import 'dart:convert';

import 'package:drift/drift.dart';

import '../../data/db/database.dart';
import '../../models/dates.dart';
import '../../models/money.dart';
import '../../repositories/ledger_repository.dart';
import 'csv.dart';

class CsvImport {
  final List<TransactionsCompanion> rows = [];
  final List<String> problems = [];
  int duplicates = 0;
}

/// Builds and reads backup files. Choosing where they go is the UI's job (SAF).
class BackupService {
  BackupService(this.db);
  final MintDatabase db;

  Future<String> exportJson() => db.transaction(() async {
        final tables = <String, Object>{};
        for (final t in db.allTables) {
          final rows = await db.customSelect('SELECT * FROM "${t.actualTableName}"').get();
          tables[t.actualTableName] = [for (final r in rows) r.data];
        }
        return jsonEncode({
          'app': 'mint',
          'schemaVersion': db.schemaVersion,
          'exportedAt': DateTime.now().toIso8601String(),
          'tables': tables,
        });
      });

  /// Replaces everything with the backup. On any problem nothing changes.
  Future<void> restoreJson(String text) async {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw RuleException('This file is not a Mint backup.');
    }
    if (json is! Map || json['app'] != 'mint' || json['tables'] is! Map || json['schemaVersion'] is! int) {
      throw RuleException('This file is not a Mint backup.');
    }
    final version = json['schemaVersion'] as int;
    if (version > db.schemaVersion) {
      throw RuleException('This backup is from a newer version of Mint. Update the app first.');
    }
    final tables = json['tables'] as Map;
    try {
      await db.transaction(() async {
        if (version == 1) _dropStaffLedger(tables);
        for (final t in db.allTables.toList().reversed) {
          await db.customStatement('DELETE FROM "${t.actualTableName}"');
        }
        for (final t in db.allTables) {
          for (final row in (tables[t.actualTableName] as List? ?? const [])) {
            final values = (row as Map).cast<String, Object?>();
            if (values.keys.any((k) => !t.columnsByName.containsKey(k))) {
              throw FormatException('Unknown column in ${t.actualTableName}');
            }
            await db.customStatement(
              'INSERT INTO "${t.actualTableName}" (${values.keys.map((k) => '"$k"').join(',')}) '
              'VALUES (${List.filled(values.length, '?').join(',')})',
              values.values.toList(),
            );
          }
          // Reads every row back, so bad enum names or types fail here.
          await db.select(t).get();
        }
        await db.select(db.workspaces).getSingle();
      });
    } catch (_) {
      throw RuleException('The backup is damaged. Your current data was not changed.');
    }
    db.markTablesUpdated(db.allTables);
  }

  /// Version 1 kept a second workspace for staff. The database migration drops
  /// it in the same way.
  static void _dropStaffLedger(Map tables) {
    List rows(String table) => tables[table] as List? ?? const [];
    Set idsOf(Iterable rows) => {for (final r in rows) r['id']};
    final staff = idsOf(rows('workspaces').where((w) => w['kind'] == 'hr'));
    final goals = idsOf(rows('goals').where((g) => staff.contains(g['workspace_id'])));
    for (final t in tables.values) {
      (t as List).removeWhere((r) => staff.contains(r['workspace_id']));
    }
    rows('goal_contributions').removeWhere((c) => goals.contains(c['goal_id']));
    rows('workspaces')
      ..removeWhere((w) => staff.contains(w['id']))
      ..forEach((w) => w.remove('kind'));
    rows('settings').removeWhere((s) => s['key'] == 'workspaceId');
    for (final t in rows('transactions')) {
      for (final c in ['employee_id', 'staff_entry_id', 'settlement_id']) {
        t.remove(c);
      }
    }
  }

  static const csvHeader = [
    'date', 'type', 'title', 'amount', 'currency', 'account', 'to_account', 'to_amount', 'category', 'note', //
  ];

  /// The transaction log. The BOM makes Excel read Arabic correctly.
  Future<String> exportCsv(int ws) async {
    final accounts = {for (final a in await db.select(db.accounts).get()) a.id: a};
    final categories = {for (final c in await db.select(db.categories).get()) c.id: c.name};
    final txns = await db.ledgerDao.watchTransactions(ws).first;
    return '\uFEFF${toCsv([
          csvHeader,
          for (final t in txns)
            [
              t.date.toIso8601String().substring(0, 16).replaceFirst('T', ' '),
              t.type.name,
              t.title,
              moneyToInput(t.amount, t.currency),
              t.currency,
              accounts[t.accountId]?.name ?? '',
              accounts[t.toAccountId]?.name ?? '',
              t.toAmount == null ? '' : moneyToInput(t.toAmount!, accounts[t.toAccountId]!.currency),
              categories[t.categoryId] ?? '',
              t.note,
            ],
        ])}';
  }

  /// Checks a CSV without saving anything. Only `date` and `amount` columns are
  /// required; rows without a known account go to [fallback].
  Future<CsvImport> previewCsv(String text, int ws, Account fallback, Rates rates) async {
    final result = CsvImport();
    final rows = parseCsv(text);
    if (rows.isEmpty) throw RuleException('The file is empty.');
    final header = [for (final h in rows.first) h.trim().toLowerCase().replaceAll(' ', '_')];
    if (!header.contains('date') || !header.contains('amount')) {
      throw RuleException('The first row must name the columns, with at least "date" and "amount".');
    }
    String cell(List<String> row, String name) {
      final i = header.indexOf(name);
      return i >= 0 && i < row.length ? row[i].trim() : '';
    }

    final accounts = await (db.select(db.accounts)..where((a) => a.workspaceId.equals(ws))).get();
    final categories = await db.ledgerDao.watchCategories(ws).first;
    Account? accountNamed(String name) =>
        accounts.where((a) => a.name.toLowerCase() == name.toLowerCase()).firstOrNull;
    String identity(DateTime d, TxType t, int amount, String title) => '${dayOf(d)}|${t.name}|$amount|$title';
    final existing = {
      for (final t in await db.ledgerDao.watchTransactions(ws).first) identity(t.date, t.type, t.amount, t.title),
    };

    // Without a type column, a file with signed amounts uses minus for spending.
    final hasNegatives = rows.skip(1).any((r) => cell(r, 'amount').startsWith('-'));
    for (final (i, row) in rows.indexed.skip(1)) {
      void skip(String why) => result.problems.add('Row ${i + 1}: $why');
      final date = _parseDate(cell(row, 'date'));
      if (date == null) {
        skip('date "${cell(row, 'date')}" is not YYYY-MM-DD or DD/MM/YYYY');
        continue;
      }
      final account = accountNamed(cell(row, 'account')) ?? fallback;
      final currency = cell(row, 'currency').isEmpty ? account.currency : cell(row, 'currency').toUpperCase();
      final signed = parseMoney(cell(row, 'amount'), currency);
      if (signed == null || signed == 0) {
        skip('amount "${cell(row, 'amount')}" is not a number');
        continue;
      }
      final typeName = cell(row, 'type').toLowerCase();
      final type = typeName.isEmpty
          ? (signed < 0 || !hasNegatives ? TxType.expense : TxType.income)
          : [TxType.expense, TxType.income, TxType.transfer].where((t) => t.name == typeName).firstOrNull;
      if (type == null) {
        skip('type "$typeName" cannot be imported (use expense, income or transfer)');
        continue;
      }
      final to = type == TxType.transfer ? accountNamed(cell(row, 'to_account')) : null;
      if (type == TxType.transfer && (to == null || to.id == account.id)) {
        skip('transfer needs two existing accounts');
        continue;
      }
      final amount = signed.abs();
      final accountAmount = rates.convert(amount, currency, account.currency);
      final toAmount = to == null
          ? null
          : parseMoney(cell(row, 'to_amount'), to.currency) ?? rates.convert(amount, currency, to.currency);
      if (accountAmount == null || (to != null && toAmount == null)) {
        skip('no exchange rate for $currency');
        continue;
      }
      final title = cell(row, 'title');
      if (existing.contains(identity(date, type, amount, title))) {
        result.duplicates++;
        continue;
      }
      result.rows.add(TransactionsCompanion.insert(
        workspaceId: ws,
        type: type,
        amount: amount,
        currency: currency,
        accountId: Value(account.id),
        accountAmount: accountAmount,
        toAccountId: Value(to?.id),
        toAmount: Value(toAmount),
        categoryId: Value(type == TxType.transfer
            ? null
            : categories
                .where((c) =>
                    c.isIncome == type.isIncome && c.name.toLowerCase() == cell(row, 'category').toLowerCase())
                .firstOrNull
                ?.id),
        date: date,
        title: Value(title),
        note: Value(cell(row, 'note')),
      ));
    }
    return result;
  }

  Future<void> saveCsv(CsvImport import) => db.batch((b) => b.insertAll(db.transactions, import.rows));

  static DateTime? _parseDate(String s) {
    final iso = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T](\d{1,2}):(\d{2}))?').firstMatch(s);
    final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})').firstMatch(s);
    int part(RegExpMatch m, int i) => int.parse(m[i] ?? '0');
    final (y, mo, d, h, mi) = iso != null
        ? (part(iso, 1), part(iso, 2), part(iso, 3), part(iso, 4), part(iso, 5))
        : dmy != null
            ? (part(dmy, 3), part(dmy, 2), part(dmy, 1), 0, 0)
            : (0, 0, 0, 0, 0);
    final date = DateTime(y, mo, d, h, mi);
    // DateTime rolls 31 Feb over to March: reject instead.
    return y > 1900 && date.month == mo && date.day == d ? date : null;
  }
}
