import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/services/backup/csv.dart';
import 'package:mint/services/text_parser.dart';

import 'helpers.dart';

final day = DateTime(2027, 1, 10);
Matcher breaksRule(String text) =>
    throwsA(isA<RuleException>().having((e) => e.message, 'message', contains(text)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MintDatabase db;
  late BackupService backup;
  late SettingsRepository settings;
  late int ws;
  late Account cash;

  setUp(() async {
    db = await openTestDb();
    backup = BackupService(db);
    settings = SettingsRepository(db);
    ws = await db.ws();
    cash = await db.cash(ws);
  });
  tearDown(() => db.close());

  Future<void> spend(int amount, {String note = ''}) => LedgerRepository(db).saveTxn(
      workspaceId: ws, type: TxType.expense, amount: amount, currency: 'EGP', account: cash, date: day, note: note, rates: egp);
  Future<Map<String, dynamic>> exported() async => jsonDecode(await backup.exportJson());
  Future<AppSettings> read() async => AppSettings(await db.settingsDao.readSettings());

  group('restore', () {
    test('rejects a backup without one of its tables and keeps the data', () async {
      await spend(1234);
      final before = await exported();
      for (final table in (before['tables'] as Map).keys) {
        for (final value in [null, 'x']) {
          final bad = await exported();
          value == null ? bad['tables'].remove(table) : bad['tables'][table] = value;
          await expectLater(backup.restoreJson(jsonEncode(bad)), breaksRule('damaged'), reason: table);
        }
      }
      expect((await exported())['tables'], before['tables']);
    });

    test('version 1 may lack only the tables added in version 2', () async {
      await spend(1234);
      final v1 = await exported()
        ..['schemaVersion'] = 1;
      for (final t in ['circles', 'price_items', 'price_points', 'warranties', 'warranty_photos']) {
        v1['tables'].remove(t);
      }
      await backup.restoreJson(jsonEncode(v1));
      expect(await db.balance(cash), -1234);
      v1['tables'].remove('debts');
      await expectLater(backup.restoreJson(jsonEncode(v1)), breaksRule('damaged'));
      v1['tables']['debts'] = [1]; // Not a row.
      await expectLater(backup.restoreJson(jsonEncode(v1)), breaksRule('damaged'));
    });

    test('a full disk is not called a damaged backup', () async {
      await spend(1234);
      final big = await exported();
      big['tables']['transactions'][0]['note'] = 'x' * 5000000;
      await db.customStatement('PRAGMA max_page_count = 200');
      await expectLater(backup.restoreJson(jsonEncode(big)), breaksRule('out of space'));
      expect(await db.balance(cash), -1234);
    });

    test('the file says when it was made and what it holds, and that becomes the last backup', () async {
      await spend(1);
      await spend(2);
      await db.settingsDao.put('lastBackupAt', '2026-05-05T00:00:00.000');
      final json = await exported()
        ..['exportedAt'] = '2026-12-03T10:00:00.000';
      final file = backup.readBackup(jsonEncode(json));
      expect((file.exportedAt, file.transactions), (DateTime(2026, 12, 3, 10), 2));
      expect((await read()).lastBackupAt, DateTime(2026, 5, 5)); // Looking changes nothing.
      await backup.restore(file);
      expect((await read()).lastBackupAt, DateTime(2026, 12, 3, 10));

      json.remove('exportedAt');
      expect(backup.readBackup(jsonEncode(json)).exportedAt, isNull);
      await backup.restoreJson(jsonEncode(json));
      expect((await read()).lastBackupAt, isNull);
    });
  });

  test('settings with bad values fall back', () {
    for (final (stored, value) in [('0', 1), ('-4', 1), ('31', 28), ('abc', 1), ('25', 25)]) {
      expect(AppSettings({'monthStartDay': stored}).monthStartDay, value, reason: stored);
    }
    for (final (stored, value) in [('', 'system'), ('blue', 'system'), ('dark', 'dark')]) {
      expect(AppSettings({'themeMode': stored}).themeMode, value, reason: stored);
    }
    expect(AppSettings({'lastBackupAt': 'soon'}).lastBackupAt, isNull);
    expect(AppSettings({'smsScannedTo': '99999999999999999'}).smsScannedTo, isNull);
  });

  test('CSV quotes', () {
    expect(parseCsv('a,b\n12" pipe,5\n"x, ""y""",6\n"",7'), [['a', 'b'], ['12" pipe', '5'], ['x, "y"', '6'], ['', '7']]);
    expect(() => parseCsv('a,b\n1,2\n"open,3\n4,5'), breaksRule('Row 3'));
    expect(toCsv([['a;b', 'c']]), '"a;b",c');
  });

  test('CSV duplicates need the same account and currency', () async {
    await db.into(db.accounts).insert(
        AccountsCompanion.insert(workspaceId: ws, name: 'CIB', type: AccountType.bank, currency: 'EGP'));
    const head = 'date,title,amount,currency,account\n';
    const row = '2027-01-05,Lunch,100,EGP,Cash\n';
    await backup.saveCsv(await backup.previewCsv('$head$row', ws, cash, egp));
    final next = await backup.previewCsv(
        '$head${row}2027-01-05,Lunch,100,USD,Cash\n2027-01-05,Lunch,100,EGP,CIB\n', ws, cash, egp);
    expect((next.duplicates, next.problems.length, next.rows.length), (1, 0, 2));
  });

  test('a bank message is imported once, then forgotten', () async {
    const body = 'Card ****9876 charged EGP 100 at NOON';
    await db.settingsDao.addSms([
      for (final key in ['a', 'b'])
        SmsItemsCompanion.insert(key: key, sender: 'CIB', body: body, date: day, status: SmsStatus.pending),
    ]);
    final items = await db.settingsDao.watchPendingSms().first;
    final a = items.firstWhere((s) => s.key == 'a'), b = items.firstWhere((s) => s.key == 'b');
    Future<void> import(SmsItem s) => settings.importSms(s, parseBankSms(s.body)!, cash, const [], egp);
    await Future.wait([import(a), import(a)]);
    expect(await db.balance(cash), -10000);

    expect(await db.settingsDao.setSmsStatus('b', SmsStatus.ignored), isTrue);
    await import(b);
    expect(await db.balance(cash), -10000);
    expect({for (final s in await db.select(db.smsItems).get()) s.key: (s.status, s.body)},
        {'a': (SmsStatus.imported, ''), 'b': (SmsStatus.ignored, '')});
  });

  test('a message that cannot be imported stays pending with its text', () async {
    const body = 'Card ****9876 charged EUR 100 at NOON';
    await db.settingsDao.addSms([
      SmsItemsCompanion.insert(key: 'a', sender: 'CIB', body: body, date: day, status: SmsStatus.pending),
    ]);
    final s = (await db.settingsDao.watchPendingSms().first).single;
    await expectLater(settings.importSms(s, parseBankSms(body)!, cash, const [], egp), breaksRule('exchange rate'));
    expect((await db.settingsDao.watchPendingSms().first).single.body, body);
  });

  test('codes to type in are not purchases', () {
    for (final body in [
      'Use code 123456 to confirm purchase of EGP 500 at NOON',
      'Your code is 123456 for purchase of EGP 500 at NOON',
      'code 123456 to confirm purchase of EGP 500',
      'Code: 123456 for your payment of EGP 500 at NOON',
      '123456 is your security code. Purchase of EGP 500 at NOON',
      'To confirm the purchase of EGP 500 at NOON enter the code 123456',
      'Purchase of EGP 500 at NOON. Code 123456. Do not share it.',
      'كود 123456 لتأكيد شراء بمبلغ 500 جنيه',
      'رمز ١٢٣٤٥٦ لتأكيد عملية شراء بمبلغ ٥٠٠ جنيه',
      'Your authentication code is 482913 to pay EGP 500 purchase',
      'Transaction code 482913. Enter it to complete your payment of EGP 900',
      'رمز العملية 482913 لتأكيد دفع 500 جنيه',
    ]) {
      expect(parseBankSms(body), isNull, reason: body);
    }
    for (final body in [
      'Purchase of EGP 500 at NOON, approval code 123456',
      'Approval code 123456 for purchase of EGP 500 at NOON',
      'Your card 1234 was charged EGP 500 at NOON. Ref code 99881234',
      'Paid EGP 500 at NOON. Auth code: 482913',
      'Paid EGP 500 at NOON. Use code SAVE10 to get 10% off next time',
      'تم خصم 500 جنيه عند نون رمز العملية 123456',
    ]) {
      expect(parseBankSms(body)?.amount, 50000, reason: body);
    }
  });

  test('an SMS scan starts a day before the last one, or before now if that was in the future', () async {
    const channel = MethodChannel('mint/native');
    final asked = <DateTime>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'readSms');
      asked.add(DateTime.fromMillisecondsSinceEpoch(call.arguments as int));
      return <Map>[];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final last in [DateTime(2027, 1, 8), DateTime(2030)]) {
      await settings.scanSms(AppSettings({'smsScannedTo': '${last.millisecondsSinceEpoch}'}), day);
    }
    expect(asked, [DateTime(2027, 1, 7), DateTime(2027, 1, 9)]);
    expect((await read()).smsScannedTo, day);
  });
}
