import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart' show SqliteException;

import '../../data/db/daos/ledger_dao.dart' show TxFilter;
import '../../data/db/database.dart';
import '../../l10n/tr.dart';
import '../../models/dates.dart';
import '../../models/money.dart';
import '../../repositories/ledger_repository.dart';
import 'csv.dart';

class CsvImport {
  final List<TransactionsCompanion> rows = [];
  final List<String> problems = [];
  int duplicates = 0;

  /// Other categories and tags of some [rows], by their place there.
  final Map<int, ({List<({int? categoryId, int amount})> parts, List<String> tags})> extras = {};
}

/// A backup file that passed every check that does not need the database.
typedef BackupFile = ({Map tables, DateTime? exportedAt, int transactions});

/// Builds and reads backup files. Choosing where they go is the UI's job (SAF).
class BackupService {
  BackupService(this.db);
  final MintDatabase db;

  /// When this phone last made or tried a backup is not data: restore takes it from exportedAt.
  static const _ofThisPhone = {'lastBackupAt', 'autoBackupTriedAt'};

  Future<String> exportJson() async {
    final text = StringBuffer();
    await _export(text.write);
    return '$text';
  }

  /// Writes a backup to [file] a few rows at a time: hundreds of photos do not fit in memory.
  Future<void> exportTo(File file) async {
    final out = await file.open(mode: FileMode.write);
    try {
      await _export((s) => out.writeStringSync(s));
    } finally {
      await out.close();
    }
  }

  Future<void> _export(void Function(String) write) => db.transaction(() async {
        final head = jsonEncode({'app': 'mint', 'schemaVersion': db.schemaVersion, 'exportedAt': DateTime.now().toIso8601String()});
        write('${head.substring(0, head.length - 1)},"tables":{');
        for (final (i, t) in db.allTables.indexed) {
          write('${i == 0 ? '' : ','}${jsonEncode(t.actualTableName)}:[');
          final step = t.actualTableName.endsWith('_photos') ? 4 : 500;
          var first = true;
          for (var from = 0;; from += step) {
            final rows = await db.customSelect('SELECT * FROM "${t.actualTableName}" ORDER BY rowid LIMIT $step OFFSET $from').get();
            for (final r in rows) {
              if (_ofThisPhone.contains(r.data['key'])) continue;
              write('${first ? '' : ','}${jsonEncode(r.data)}');
              first = false;
            }
            if (rows.length < step) break;
          }
          write(']');
        }
        write('}}');
      });

  /// The version that added each table. Those not listed were there from the start.
  static const _addedIn = {
    'circles': 2, 'price_items': 2, 'price_points': 2, 'warranties': 2, 'warranty_photos': 2, //
    'txn_photos': 3, 'budget_categories': 3, 'capture_rules': 3, //
    'refunds': 5, 'asset_points': 5, 'goal_sources': 5, //
    'txn_parts': 6, 'tags': 6, 'txn_tags': 6, 'templates': 6,
  };
  static RuleException _damaged() => RuleException('The backup is damaged. Your current data was not changed.'.tr());

  /// Checks the file and says what is in it, without changing anything.
  BackupFile readBackup(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw RuleException('This file is not a Mint backup.'.tr());
    }
    if (json is! Map || json['app'] != 'mint' || json['tables'] is! Map || json['schemaVersion'] is! int) {
      throw RuleException('This file is not a Mint backup.'.tr());
    }
    final version = json['schemaVersion'] as int;
    if (version > db.schemaVersion) {
      throw RuleException('This backup is from a newer version of Mint. Update the app first.'.tr());
    }
    final tables = json['tables'] as Map;
    for (final t in db.allTables) {
      final name = t.actualTableName;
      // Without this, a missing table would restore as an empty one.
      if (tables[name] is! List && version >= (_addedIn[name] ?? 1)) throw _damaged();
    }
    try {
      if (version == 1) _dropStaffLedger(tables);
    } on Error {
      throw _damaged(); // Rows that are not what they should be.
    }
    return (
      tables: tables,
      exportedAt: DateTime.tryParse('${json['exportedAt']}'),
      transactions: (tables['transactions'] as List).length,
    );
  }

  Future<void> restoreJson(String text) async => restore(readBackup(text));

  /// Settings that say what this phone may read or write. A file never changes
  /// them: it could turn on reading of messages, or make encrypted backups plain.
  static bool _ownedByPhone(String key) =>
      key.startsWith('autoBackup') || const {'widgetAmounts', 'smsImport', 'autoCashSince', 'autoSmsSince', 'liveSms', 'notificationImport', 'checkUpdates', 'onlinePrices', 'findLogos'}.contains(key);

  /// Replaces everything with the backup, except what [_ownedByPhone] names. On
  /// any problem nothing changes.
  Future<void> restore(BackupFile backup) async {
    final tables = backup.tables;
    try {
      await db.transaction(() async {
        final before = await db.settingsDao.readSettings();
        for (final t in db.allTables.toList().reversed) {
          await db.customStatement('DELETE FROM "${t.actualTableName}"');
        }
        for (final t in db.allTables) {
          await db.batch((b) {
            for (final row in (tables[t.actualTableName] as List? ?? const [])) {
              final values = (row as Map).cast<String, Object?>();
              if (values.keys.any((k) => !t.columnsByName.containsKey(k))) {
                throw FormatException('Unknown column in ${t.actualTableName}');
              }
              if (t == db.settings && _ownedByPhone('${values['key']}')) continue;
              b.customStatement(
                'INSERT INTO "${t.actualTableName}" (${values.keys.map((k) => '"$k"').join(',')}) '
                'VALUES (${List.filled(values.length, '?').join(',')})',
                values.values.toList(),
              );
            }
          });
          // Reads every row back, so bad enum names or types fail here.
          await db.select(t).get();
        }
        await db.select(db.workspaces).getSingle();
        await db.addNewCategories();
        await db.joinInstapayFees();
        await db.keepOldRates(DateTime.now());
        for (final MapEntry(:key, :value) in before.entries) {
          // A new phone has no list of apps never to read, so there the file's stays.
          if (_ownedByPhone(key) || key == 'blockedApps') await db.settingsDao.put(key, value);
        }
        // From before 1.9, when the user typed every price.
        if (tables['templates'] is! List) await db.askAboutPrices();
        if (backup.exportedAt case final at?) await db.settingsDao.put('lastBackupAt', at.toIso8601String());
      });
    } catch (e) {
      if (_isDamage(e)) throw _damaged();
      throw RuleException('The backup could not be restored. Your phone may be out of space. '
          'Your current data was not changed.'.tr());
    }
    db.markTablesUpdated(db.allTables);
  }

  /// Whether the file is to blame, rather than the phone.
  static bool _isDamage(Object e) => switch (e) {
        CouldNotRollBackException(:final cause) => _isDamage(cause),
        DriftRemoteException(:final remoteCause) => _isDamage(remoteCause),
        // SQL error, value too big, broken constraint, wrong type.
        SqliteException(:final resultCode) => const {1, 18, 19, 20}.contains(resultCode),
        _ => e is FormatException || e is Error, // Errors: casts, unknown enum names, no workspace.
      };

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
    'date', 'type', 'title', 'amount', 'currency', 'account', 'to_account', 'to_amount', 'category', 'note', 'counted', 'split', 'tags', //
  ];

  /// The transaction log. The BOM makes Excel read Arabic correctly.
  /// [from] inclusive, [to] exclusive; null is no limit.
  Future<String> exportCsv(int ws, {DateTime? from, DateTime? to}) async {
    final accounts = {for (final a in await db.select(db.accounts).get()) a.id: a};
    final categories = {for (final c in await db.select(db.categories).get()) c.id: c.name};
    final txns = await db.ledgerDao.watchTransactions(ws, TxFilter(from: from, to: to)).first;
    final parts = <int, List<TxnPart>>{};
    for (final p in await db.ledgerDao.watchParts().first) {
      (parts[p.txnId] ??= []).add(p);
    }
    final tagged = await db.ledgerDao.watchTxnTags().first;
    final tags = {for (final t in await db.ledgerDao.watchTags(ws).first) t.id: t.name};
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
              t.uncounted ? 'no' : 'yes',
              [for (final p in parts[t.id] ?? const <TxnPart>[]) '${categories[p.categoryId] ?? ''}=${moneyToInput(p.amount, t.currency)}'].join('; '),
              [for (final id in tagged[t.id] ?? const <int>{}) tags[id]].join('; '),
            ],
        ])}';
  }

  /// Checks a CSV without saving anything. Only `date` and `amount` columns are
  /// required; rows without a known account go to [fallback],
  /// but a transfer must name both of its own.
  Future<CsvImport> previewCsv(String text, int ws, Account fallback, Rates rates) async {
    final rows = parseCsv(text);
    if (rows.isEmpty) throw RuleException('The file is empty.'.tr());
    final header = [for (final h in rows.first) h.trim().toLowerCase().replaceAll(' ', '_')];
    if (!header.contains('date') || !header.contains('amount')) {
      throw RuleException('The first row must name the columns, with at least "date" and "amount".'.tr());
    }
    return previewRows(header, [for (final (i, r) in rows.indexed.skip(1)) (i + 1, r)], ws, fallback, rates);
  }

  /// [previewCsv] for rows already split, each with its place in the file.
  Future<CsvImport> previewRows(
      List<String> header, List<(int, List<String>)> rows, int ws, Account fallback, Rates rates) async {
    final result = CsvImport();
    String cell(List<String> row, String name) {
      final i = header.indexOf(name);
      return i >= 0 && i < row.length ? row[i].trim() : '';
    }

    final accounts = await (db.select(db.accounts)..where((a) => a.workspaceId.equals(ws))).get();
    final categories = await db.ledgerDao.watchCategories(ws).first;
    Account? accountNamed(String name) =>
        accounts.where((a) => a.name.toLowerCase() == name.toLowerCase()).firstOrNull;
    // Accounts by name: a CSV cannot tell two with the same name apart.
    final names = {for (final a in accounts) a.id: a.name.toLowerCase()};
    Object identity(DateTime d, TxType t, int amount, String currency, int? from, int? to, String title) =>
        (dayOf(d), t, amount, currency, names[from], names[to], title);
    // How many of each: two equal coffees in a day are two.
    final existing = <Object, int>{};
    for (final t in await db.ledgerDao.watchTransactions(ws).first) {
      existing.update(identity(t.date, t.type, t.amount, t.currency, t.accountId, t.toAccountId, t.title), (n) => n + 1,
          ifAbsent: () => 1);
    }

    // Without a type column, a file with signed amounts uses minus for spending.
    final hasNegatives = rows.any((r) => cell(r.$2, 'amount').startsWith('-'));
    for (final (n, row) in rows) {
      final date = _parseDate(cell(row, 'date'));
      if (date == null) {
        result.problems.add('Row {n}: date "{value}" is not YYYY-MM-DD or DD/MM/YYYY'.tr({'n': n, 'value': cell(row, 'date')}));
        continue;
      }
      final named = accountNamed(cell(row, 'account'));
      final account = named ?? fallback;
      final currency = cell(row, 'currency').isEmpty ? account.currency : cell(row, 'currency').toUpperCase();
      final signed = parseMoney(cell(row, 'amount'), currency);
      if (signed == null || signed == 0) {
        result.problems.add('Row {n}: amount "{value}" is not a number'.tr({'n': n, 'value': cell(row, 'amount')}));
        continue;
      }
      final typeName = cell(row, 'type').toLowerCase();
      final type = typeName.isEmpty
          ? (signed < 0 || !hasNegatives ? TxType.expense : TxType.income)
          : [TxType.expense, TxType.income, TxType.transfer].where((t) => t.name == typeName).firstOrNull;
      if (type == null) {
        result.problems.add('Row {n}: type "{value}" cannot be imported (use expense, income or transfer)'.tr({'n': n, 'value': typeName}));
        continue;
      }
      // Mint's own files have transfers with one account, such as an asset sold.
      if (type == TxType.transfer && (cell(row, 'account').isEmpty || cell(row, 'to_account').isEmpty)) {
        result.problems.add('Row {n}: this transfer names only one account, so it cannot be imported'.tr({'n': n}));
        continue;
      }
      final to = type == TxType.transfer ? accountNamed(cell(row, 'to_account')) : null;
      if (type == TxType.transfer && (named == null || to == null || to.id == named.id)) {
        result.problems.add('Row {n}: transfer needs two existing accounts'.tr({'n': n}));
        continue;
      }
      final amount = signed.abs();
      final accountAmount = rates.convert(amount, currency, account.currency);
      final toAmount = to == null
          ? null
          : parseMoney(cell(row, 'to_amount'), to.currency) ?? rates.convert(amount, currency, to.currency);
      if (accountAmount == null || (to != null && toAmount == null)) {
        result.problems.add('Row {n}: no exchange rate for {currency}'.tr({'n': n, 'currency': currency}));
        continue;
      }
      final title = cell(row, 'title');
      final same = identity(date, type, amount, currency, account.id, to?.id, title);
      if (existing[same] case final n? when n > 0) {
        existing[same] = n - 1;
        result.duplicates++;
        continue;
      }
      List<String> list(String name) => [for (final x in cell(row, name).split(';')) if (x.trim().isNotEmpty) x.trim()];
      int? categoryNamed(String name) => categories
          .where((c) => c.isIncome == type.isIncome && c.name.toLowerCase() == name.trim().toLowerCase())
          .firstOrNull
          ?.id;
      final parts = [
        if (type != TxType.transfer)
          for (final p in list('split'))
            if (parseMoney(p.substring(p.lastIndexOf('=') + 1), currency) case final v? when v > 0 && p.contains('='))
              (categoryId: categoryNamed(p.substring(0, p.lastIndexOf('='))), amount: v),
      ];
      final tags = list('tags');
      final fits = parts.fold(0, (s, p) => s + p.amount) < amount;
      if (tags.isNotEmpty || parts.isNotEmpty && fits) {
        result.extras[result.rows.length] = (parts: fits ? parts : const [], tags: tags);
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
            : categoryNamed(cell(row, 'category'))),
        date: date,
        title: Value(title),
        note: Value(cell(row, 'note')),
        uncounted: Value(cell(row, 'counted').toLowerCase() == 'no'),
      ));
    }
    return result;
  }

  /// How many receipt photos there are and roughly what they add to a backup file.
  Stream<({int count, int bytes})> watchPhotoSize() => db.customSelect(
        'SELECT COUNT(*) AS n, COALESCE(SUM(size), 0) AS size FROM ('
        'SELECT octet_length(jpeg) AS size FROM txn_photos UNION ALL SELECT octet_length(jpeg) FROM warranty_photos)',
        readsFrom: {db.txnPhotos, db.warrantyPhotos},
      ).watchSingle().map((r) => (count: r.read<int>('n'), bytes: r.read<int>('size')));

  Future<void> saveCsv(CsvImport import) => db.transaction(() async {
        await db.batch((b) => b.insertAll(db.transactions, [
              for (final (i, r) in import.rows.indexed) if (!import.extras.containsKey(i)) r,
            ]));
        final ledger = LedgerRepository(db);
        final tags = <String, int>{}, parts = <TxnPartsCompanion>[], links = <TxnTagsCompanion>[];
        for (final MapEntry(key: i, value: x) in import.extras.entries) {
          final id = await db.into(db.transactions).insert(import.rows[i]);
          for (final p in x.parts) {
            parts.add(TxnPartsCompanion.insert(txnId: id, categoryId: Value(p.categoryId), amount: p.amount));
          }
          for (final tag in {for (final name in x.tags) tags[name] ??= await ledger.tag(import.rows[i].workspaceId.value, name)}) {
            links.add(TxnTagsCompanion.insert(txnId: id, tagId: tag));
          }
        }
        await db.batch((b) => b
          ..insertAll(db.txnParts, parts)
          ..insertAll(db.txnTags, links));
      });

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
