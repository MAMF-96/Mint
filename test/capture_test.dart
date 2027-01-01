import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/daos/ledger_dao.dart' show TxFilter;
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/capture_repository.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/capture_rules_screen.dart';
import 'package:mint/screens/settings_screen.dart';
import 'package:mint/screens/sms_review_screen.dart';
import 'package:mint/screens/transfer_question.dart';
import 'package:mint/services/capture.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/services/capture_native.dart';
import 'package:mint/services/text_parser.dart';
import 'package:mint/widgets/fields.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

class _Unlocked extends LockNotifier {
  @override
  AppLock build() => const AppLock(LockStatus.unlocked);
}

final _day = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day - 1, 12);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what a bank message is about', () {
    void check(String body, SmsShape shape, {bool sure = true, bool? income, int? amount, String? card, String? other, bool? into, String? merchant}) {
      final p = parseBankSms(body);
      expect(p, isNotNull, reason: body);
      expect((p!.shape, p.sure), (shape, sure), reason: body);
      if (income != null) expect(p.isIncome, income, reason: body);
      if (amount != null) expect(p.amount, amount, reason: body);
      if (card != null) expect(p.cardDigits, card, reason: body);
      expect(p.otherDigits, other, reason: body);
      if (into != null) expect(p.intoCard, into, reason: body);
      if (merchant != null) expect(p.merchant, merchant, reason: body);
    }

    test('cash withdrawals', () {
      const s = SmsShape.withdrawal;
      check('CIB: ATM withdrawal of EGP 2,000.00 from your account ending 1122 on 12/11 at 14:05. Available balance EGP 5,230.00', s,
          amount: 200000, card: '1122', income: false);
      check('Your debit card **1122 was used for a cash withdrawal of EGP 500 on 12/11', s, card: '1122');
      check('Cash withdrawal of EGP 500 using card ending 1122', s, card: '1122');
      check('EGP 3000 was debited from card 1122 at ATM NASR CITY on 03/12', s, card: '1122');
      check('البنك الأهلي: تم سحب نقدي بمبلغ 1000 جم من بطاقتك المنتهية ب 1122 من ماكينة مدينة نصر بتاريخ 12/11 الرصيد المتاح 4000 جم', s,
          amount: 100000, card: '1122');
      check('تم سحب مبلغ ٢٠٠٠ جنيه نقدا من حسابكم رقم 1122', s, amount: 200000);
      check('بنك مصر: تم سحب 1500 جنيه من بطاقة رقم **** 1122 من الصراف الآلي', s, amount: 150000);
      check('تم سحب 500 جنيه من محفظتك', s, sure: false);
      check('QNB: EGP 700 withdrawn from your account 1122', s, sure: false);
    });

    test('machine fees, deposits and shops are not withdrawals', () {
      check('تم خصم 5 جنيه رسوم سحب نقدي من بطاقة 1122', SmsShape.other, amount: 500);
      check('EGP 5 debited from card 1122 as ATM withdrawal fee', SmsShape.other);
      check('ATM withdrawal of EGP 2000 from card 1122. Withdrawal fee EGP 5', SmsShape.withdrawal, amount: 200000);
      check('تم إيداع 5000 جنيه في حسابك 1122 من ماكينة ATM', SmsShape.other, sure: false, income: true);
      check('تم سحب مبلغ 200 جم من بطاقة 1122 عند كارفور', SmsShape.other, sure: false, merchant: 'كارفور');
      check('POS purchase of EGP 200 at ATM CAFE with card 1122', SmsShape.purchase);
    });

    test('credit card bills', () {
      const s = SmsShape.cardPayment;
      check('CIB: We have received your payment of EGP 5,000.00 for credit card ending 5678. Available limit EGP 20,000.00', s,
          amount: 500000, card: '5678');
      check('Payment of EGP 5000 received on your credit card **5678. Thank you', s, card: '5678');
      check('Card payment received: EGP 5000, card 5678', s, card: '5678');
      check('EGP 5000 was debited from your account 1122 for credit card payment 5678', s, card: '1122', other: '5678');
      check('تم سداد مبلغ 3000 جم لبطاقتك الائتمانية المنتهية ب 5678', s, card: '5678', amount: 300000);
      check('سداد بطاقة 5678 بمبلغ 3000 جنيه', s, card: '5678');
      check('تم استلام سداد مستحقات بطاقتكم رقم 5678 بمبلغ 3000 جنيه', s, card: '5678');
      check('تم خصم 3000 جنيه من حساب 1122 لسداد بطاقة 5678', s, card: '1122', other: '5678');
    });

    test('paying with a card is spending', () {
      check('Card payment of EGP 100 at NOON with card 5678', SmsShape.other, income: false);
      check('Payment of EGP 100 using card 5678 at KFC', SmsShape.other, income: false);
      check('تم سداد فاتورة فوري بمبلغ 300 جنيه من بطاقة 5678', SmsShape.other, income: false, amount: 30000);
      check('تم سداد 300 جنيه باستخدام بطاقتك 5678', SmsShape.other, income: false);
      check('تم سداد 300 جنيه ببطاقتك 5678', SmsShape.other, income: false);
      check('تم استخدام بطاقتكم الائتمانية رقم 5678 بمبلغ 500 جم لدى كارفور', SmsShape.other, income: false, merchant: 'كارفور');
    });

    test('between own accounts', () {
      const s = SmsShape.ownTransfer;
      check('Transfer of EGP 1000 between your accounts 1122 and 3344 was successful', s, card: '1122', other: '3344');
      check('EGP 1000 transferred from your account 1122 to your account 3344', s, card: '1122', other: '3344', into: false);
      check('EGP 1000 transferred to your account 3344 from your account 1122', s, card: '3344', other: '1122', into: true);
      check('تم تحويل مبلغ 1000 جنيه بين حساباتك من حساب 1122 إلى حساب 3344', s, card: '1122', other: '3344', into: false);
      check('تم تحويل 1000 جم من حسابك 1122 إلى حسابك 3344', s, card: '1122', other: '3344');
    });

    test('to and from other people', () {
      const s = SmsShape.other;
      check('InstaPay: You have sent EGP 500 to AHMED ALI from your account 1122. Ref 998877665544', s, income: false, card: '1122');
      check('CIB: Your account **1122 was debited with IPN transfer of EGP 500.00 on 12-11 at 14:05', s, income: false, card: '1122');
      check('CIB: Your account **1122 was credited with IPN transfer of EGP 500.00 from MONA SAID on 12-11', s, income: true, card: '1122', merchant: 'MONA SAID');
      check('EGP 500 has been transferred to your account 1122 from AHMED', s, income: true, card: '1122');
      check('Your transfer of EGP 500 to AHMED was successful', s, income: false);
      check('فودافون كاش: تم تحويل 200 جنيه لرقم 01012345678؛ رصيدك الحالي 1500.5 جنيه', s, income: false, amount: 20000);
      check('فودافون كاش: تم استلام مبلغ 300 جنيه من رقم 01098765432 المسجل باسم MONA. رصيدك 1800 جنيه', s, income: true, amount: 30000);
      check('تم تحويل مبلغ 500 جنيه إلى حسابك 1122 من أحمد', s, income: true, card: '1122');
      check('تم تحويل مبلغ 500 جنيه من حسابك 1122 إلى أحمد عبر انستاباي', s, income: false, card: '1122');
      check('تم إضافة تحويل لحظي لحسابكم رقم 1122 بمبلغ 750 جم من منى سعيد', s, income: true, amount: 75000);
      check('تم إرسال مبلغ 250 جنيه الى أحمد', s, income: false, amount: 25000);
      check('تم خصم مبلغ 100 جم رسوم لبطاقتك 1234', s, income: false, amount: 10000, card: '1234');
      check('تم رد مبلغ الخصم 100 جم إلى بطاقتك 1234', s, income: true, amount: 10000, card: '1234');
      check('تم رد مبلغ 100 جم قيمة شراء إلى بطاقتك 1234', SmsShape.purchase, income: true, amount: 10000, card: '1234');
    });

    test('InstaPay by the words of the banks', () {
      for (final (body, income, shape) in [
        ('IPN outward EGP 500 from your account 1122 to AHMED', false, SmsShape.other),
        ('Your account 1122 is debited with IPN Outward transfer of EGP 500', false, SmsShape.other),
        ('IPN inward EGP 500 to your account 1122 from AHMED', true, SmsShape.other),
        ('Your account 1122 is credited with IPN Inward transfer of EGP 500', true, SmsShape.other),
        ('IPN inward transfer: EGP 500 sent by AHMED to account 1122', true, SmsShape.other),
        ('IPN purchase EGP 500 from your account 1122', false, SmsShape.purchase),
      ]) {
        final p = parseBankSms(body);
        expect((p?.amount, p?.isIncome, p?.shape, p?.cardDigits), (50000, income, shape, '1122'), reason: body);
        expect(saysTransfer(body), shape == SmsShape.other, reason: body);
      }
    });

    test('ordinary purchases and money in from several banks', () {
      check('Dear Customer, EGP 250.00 has been deducted from your QNB card ending 1234 at CARREFOUR on 12/11', SmsShape.other,
          income: false, card: '1234', merchant: 'CARREFOUR');
      check('بنك مصر: تم خصم مبلغ 150 جنيه من بطاقتك رقم 1234 لدى KFC الرصيد المتاح 2500 جنيه', SmsShape.other, income: false, merchant: 'KFC');
      check('NBE: Purchase transaction of EGP 99.50 at SPINNEYS using card 1234', SmsShape.purchase, amount: 9950, merchant: 'SPINNEYS');
      check('تم اضافه مرتب بمبلغ 20000 جنيه الى حسابكم رقم 1234', SmsShape.other, income: true);
    });
  });

  test('the balance a message tells', () {
    for (final (body, amount) in [
      ('EGP 100 debited from card 1234 at NOON. Available balance 5,230', 523000),
      ('EGP 100 debited from card 1234 at NOON. Available balance is EGP 5,230.75', 523075),
      ('تم خصم 100 جنيه من بطاقة 1234 عند نون. رصيدك 5230 جنيه', 523000),
      ('تم خصم ١٠٠ جنيه من بطاقة 1234 عند نون. رصيدك الحالي ٥٢٣٠', 523000),
      ('تم خصم 100 جنيه عند نون الرصيد المتاح 1000 جم', 100000),
      ('EGP 100 debited at NOON. Avl bal: 0', 0),
      ('EGP 100 debited from card 1234 at NOON. Available limit EGP 5,230', null),
      ('تم خصم 100 جنيه من بطاقة 1234 عند نون الحد المتاح 5000 جنيه', null),
      ('EGP 100 debited at NOON. Balance on 12/11 was changed', null),
      ('EGP 100 debited at NOON. Balance: -500', null),
      ('EGP 100 debited at NOON', null),
    ]) {
      expect(parseBankSms(body)?.balance?.amount, amount, reason: body);
    }
  });

  late MintDatabase db;
  late int ws;
  late Account cash, bank, nbe, visa;
  final native = <MethodCall>[];
  var kept = <String>[];

  Future<Account> account(String name, AccountType type, String digits, {String currency = 'EGP'}) async =>
      db.ledgerDao.account(await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: name, type: type, currency: currency, cardDigits: Value(digits))));

  Future<void> open() async {
    db = await openTestDb();
    ws = await db.ws();
    cash = await db.cash(ws);
    bank = await account('CIB', AccountType.bank, '1122');
    nbe = await account('NBE', AccountType.bank, '3344');
    visa = await account('Visa', AccountType.card, '5678');
    native.clear();
    kept = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('mint/capture'), (call) async {
      native.add(call);
      switch (call.method) {
        case 'readNotifications':
          return kept;
        case 'forgetNotifications':
          kept = [for (final l in kept) if (!(call.arguments as List).contains(l)) l];
      }
      return null;
    });
  }

  var next = 0;
  Future<void> message(String body, {String sender = 'BANK', DateTime? at, String? app}) => db.settingsDao.addSms([
        SmsItemsCompanion.insert(
            key: 'k${next++}', sender: sender, body: body, date: at ?? _day, status: SmsStatus.pending, app: Value(app)),
      ]);

  Future<List<Capture>> read({Set<String> apart = const {}}) async => readCaptures(
      items: await db.settingsDao.watchPendingSms().first,
      accounts: await db.ledgerDao.watchAccounts(ws).first,
      rules: await db.select(db.captureRules).get(),
      txns: await db.ledgerDao.watchTransactions(ws).first,
      apart: apart);

  Future<bool> add(Capture c) => SettingsRepository(db).importSms(c.sms, c.parsed, c.account!, const [], egp,
      type: c.type, to: c.to, categoryId: c.categoryId, other: c.other?.sms);

  Future<int> spend(int amount, {String title = '', Account? from, DateTime? at, TxType type = TxType.expense}) =>
      LedgerRepository(db).saveTxn(
          workspaceId: ws, type: type, amount: amount, currency: 'EGP', account: from ?? bank, date: at ?? _day, title: title, rates: egp);

  (CaptureKind, int?, int?, bool) shape(Capture c) => (c.kind, c.account?.id, c.to?.id, c.isCertain);

  group('proposals', () {
    setUp(open);
    tearDown(() => db.close());

    Future<Capture> one(String body) async {
      await message(body);
      return (await read()).single;
    }

    test('a withdrawal goes to cash and is not spending', () async {
      final c = await one('تم سحب نقدي بمبلغ 1000 جم من بطاقتك المنتهية ب 1122');
      expect(shape(c), (CaptureKind.transfer, bank.id, cash.id, true));
      expect(await add(c), isTrue);
      expect(await db.balance(bank), -100000);
      expect(await db.balance(cash), 100000);
      expect((await db.ledgerDao.watchTransactions(ws).first).single.type, TxType.transfer);
    });

    test('clear messages are recorded by themselves only when that is on, and from then', () async {
      final repo = SettingsRepository(db);
      Future<int> run() async => repo.addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
      const body = 'ATM withdrawal of EGP 1000 from card 1122';
      await message(body, at: _day.subtract(const Duration(days: 3)));
      await message(body);
      await message('EGP 250 purchase at KFC with card 1122');
      await message('Your salary of EGP 9000 was credited to account 1122');
      await message('EGP 700 withdrawn from your account 1122'); // Home asks what it was.
      await message(body.replaceAll('1000', '300'), app: 'com.bank'); // Any app can post one.
      await message('EGP 80 purchase at KFC with card 9999'); // No such account: in the likeliest, and Home asks.
      // Recorded, and Home asks about the other end.
      await message('InstaPay: You have sent EGP 500 to AHMED ALI from your account 1122');
      await message('EGP 600 was credited to your account 3344');
      // Nothing has moved, or it came back.
      await message('Your purchase of EGP 210 at KFC with card ending 1122 was reversed');
      await message('Your card 1122 will be charged EGP 220 at Netflix');
      await message('سيتم خصم مبلغ 230 جنيه من بطاقتك المنتهية ب 1122 عند KFC');
      await db.settingsDao.put('smsImport', 'true');
      expect(await run(), 0, reason: 'only from the first time on');
      await db.settingsDao.put('autoSmsSince', '');
      expect(await run(), 0, reason: 'turned off');
      await db.settingsDao.put('autoSmsSince', '${_day.subtract(const Duration(hours: 1)).millisecondsSinceEpoch}');
      expect(await run(), 7);
      expect(await run(), 0);
      final guessed = AppSettings(await db.settingsDao.readSettings()).askAccounts.values.single;
      expect(guessed.key, '#9999');
      expect((await db.balance(bank), await db.balance(cash)), (900000 - 100000 - 25000 - 70000 - 50000 - (guessed.account == bank.id ? 8000 : 0), 100000));
      expect(await db.settingsDao.watchPendingSms().first, hasLength(5));
      final asked = AppSettings(await db.settingsDao.readSettings()).askTransfers;
      expect({for (final t in await db.ledgerDao.watchTransactions(ws).first) if (asked.contains(t.id)) t.amount}, {50000, 60000, 70000});
      expect(AppSettings({'autoCashSince': ''}).autoSms, isFalse, reason: 'it was off for withdrawals');
    });

    test('the wording of CIB and the National Bank of Egypt', () async {
      Future<(TxType, int?, int, String, bool)> one(String body) async {
        await db.delete(db.smsItems).go();
        await message(body);
        final c = (await read()).single;
        return (c.type, c.account?.id, c.parsed.amount, c.parsed.merchant, c.isPlain(oneAccount: false));
      }

      expect(await one('Your credit card #5678 was charged for EGP 1234.50 at Some Shop b on 29/12/26  at 08:00. Available limit is  7000.50 and the available international limit to use is EGP 150000'),
          (TxType.expense, visa.id, 123450, 'Some Shop b', true));
      expect(await one('تم خصم 310 EGP  من بطاقة الخصم المباشر رقم 3344  عند GEIDEAE*CORNER HUB  يوم 25/12/26  الساعه 13:00  المتاح 5000.25EGP  للمزيد إتصل ب ١٩٦٢٣'),
          (TxType.expense, nbe.id, 31000, 'CORNER HUB', true));
      expect((await read()).single.parsed.balance?.amount, 500025);
      // These may be between the user's own accounts, so they wait.
      expect(await one('Your account ending with ********1122 is debited with amount EGP 17,000.06DR On 27 DEC 2026 with transfer to  another account.  For more information, please contact 19666. '),
          (TxType.expense, bank.id, 1700006, '', false));
      expect(await one('يرجى العلم انه تم تنفيذ تحويل لحظي بمبلغ 2000.00 جم إلى حسابك المنتهي بـ ********1122 من ***************** برقم مرجعي 12ab3456c7 بتاريخ 24-12-2026 20:12 للمزيد، برجاء الاتصال بـ 19666'),
          (TxType.income, bank.id, 200000, '', false));
      expect(await one('تم تنفيذ تحويل لحظي من حسابكم رقم 3344 بمبلغ 500.00 جم إلى Omar H* S**** رقم مرجعي 123456789012 يوم 12-25 الساعة 13:33 للمزيد اتصل بـ 19623'),
          (TxType.expense, nbe.id, 50000, 'Omar H* S****', false));
    });

    test('the last 4 digits of what was typed', () {
      for (final (typed, kept) in [
        ('1000123457382', ['7382']), ('1234 5678 9012 3456', ['3456']), ('1234, 5678', ['1234', '5678']), ('1234 5678', ['1234', '5678']), //
        ('****7382', ['7382']), ('١٢٣٤', ['1234']), ('EG38 0019 0005 0000 0000 2631 8000 2', ['0002']), ('100-012-3457382، 9001', ['7382', '9001']),
        ('', <String>[]), ('123', null), ('1234, 56', null),
      ]) {
        expect(lastFours(typed), kept, reason: typed);
      }
    });

    group('without the card number in Mint', () {
      const buy = 'EGP 80 purchase at KFC with card 9999';
      setUp(() async {
        await db.settingsDao.put('smsImport', 'true');
        await db.settingsDao.put('autoSmsSince', '0');
      });
      Future<int> run() async => SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
      Future<void> noDigits(Account a) => (db.update(db.accounts)..where((x) => x.id.equals(a.id))).write(const AccountsCompanion(cardDigits: Value('')));

      test('the bank that sent it says which account', () async {
        await message(buy, sender: 'CIB');
        await noDigits(bank);
        expect(await run(), 1);
        expect(AppSettings(await db.settingsDao.readSettings()).askAccounts, isEmpty);
        await message('تم خصم 310 EGP من بطاقة الخصم المباشر عند BIM المتاح 5000 EGP', sender: 'BanK-AlAhly');
        expect(await run(), 1);
        expect((await db.balance(bank), await db.balance(nbe)), (-8000, -31000));
      });

      test('not for a credit card, an offer or another sender', () async {
        await noDigits(bank);
        await message('Your credit card #9999 was charged for EGP 90 at KFC', sender: 'CIB');
        await message('خصم 50% عند الشراء بمبلغ 500 جنيه من BIM', sender: 'CIB');
        await message('EGP 500 paid at our new branch', sender: 'CIB');
        await message('Now transfer EGP 70,000 per transaction with InstaPay', sender: 'CIB');
        await message('EGP 70 paid at SHOP ref 123456', sender: 'SomeShop');
        await message('تم دفع فاتورة 300 جنيه رقم العملية 12345678', sender: 'Vodafone');
        await account('Vodafone', AccountType.wallet, '');
        expect(await run(), 1, reason: 'the credit card, for which Home asks');
        expect(AppSettings(await db.settingsDao.readSettings()).askAccounts.values.single, (account: visa.id, key: '#9999'));
      });

      const real = [
        ('CIB', 'Your credit card #5679 was charged for EGP 1234.50 at Some Shop b on 29/12/26  at 08:00. Available limit is  7000.50 and the available international limit to use is EGP 150000'),
        ('CIB', 'Your account ending with ********7382 is debited with amount EGP 17,000.06DR On 27 DEC 2026 with transfer to  another account.  For more information, please contact 19666. '),
        ('CIB', 'يرجى العلم انه تم تنفيذ تحويل لحظي بمبلغ 2000.00 جم إلى حسابك المنتهي بـ ********7382 من ***************** برقم مرجعي 12ab3456c7 بتاريخ 24-12-2026 20:12 للمزيد، برجاء الاتصال بـ 19666'),
        ('BanK-AlAhly', 'تم خصم 310 EGP  من بطاقة الخصم المباشر رقم 3345  عند GEIDEAE*CORNER HUB  يوم 25/12/26  الساعه 13:00  المتاح 5000.25EGP  للمزيد إتصل ب ١٩٦٢٣'),
        ('BanK-AlAhly', 'تم تنفيذ تحويل لحظي من حسابكم رقم 0450 بمبلغ 500.00 جم إلى Omar H* S**** رقم مرجعي 123456789012 يوم 12-25 الساعة 13:33 للمزيد اتصل بـ 19623'),
      ];
      for (final MapEntry(key: how, value: accounts) in <String, List<(String, AccountType, String)>>{
        'without numbers': [('CIB', AccountType.bank, ''), ('NBE', AccountType.bank, '')],
        'with the numbers of the cards only': [('CIB', AccountType.bank, '9001'), ('CIB Credit', AccountType.card, '5679'), ('NBE', AccountType.bank, '3345')],
        'under names of the user': [('Salary', AccountType.bank, ''), ('My card', AccountType.card, ''), ('Savings', AccountType.bank, '')],
        'two at each bank': [('CIB', AccountType.bank, ''), ('CIB Savings', AccountType.bank, ''), ('NBE', AccountType.bank, ''), ('NBE 2', AccountType.bank, '')],
      }.entries) {
        test('every real message is recorded at once: accounts $how', () async {
          await db.delete(db.accounts).go();
          for (final (name, type, digits) in accounts) {
            await account(name, type, digits);
          }
          for (final (sender, body) in real) {
            await message(body, sender: sender);
          }
          expect(await run(), real.length);
          expect(await db.settingsDao.pendingSms(), isEmpty);
        });
      }

      test('one answer moves what was recorded in the likeliest account, and the next ones need none', () async {
        final other = await account('CIB Savings', AccountType.bank, '');
        for (final (sender, body) in real.sublist(1, 3)) {
          await message(body, sender: sender);
        }
        expect(await run(), 2);
        Future<Map<int, ({int account, String key})>> asked() async => AppSettings(await db.settingsDao.readSettings()).askAccounts;
        final asks = await asked();
        expect({for (final a in asks.values) a.key}, {'#7382'});
        await CaptureRepository(db).answerAccount(asks.keys, '#7382', bank, egp);
        expect(await asked(), isEmpty);
        expect((await db.balance(bank), await db.balance(other)), (200000 - 1700006, 0));
        await message('Your account ending with ********7382 is debited with amount EGP 10.00 with transfer to another account', sender: 'CIB');
        expect(await run(), 1);
        expect(((await asked()).length, await db.balance(bank)), (0, 200000 - 1700006 - 1000));
      });

      test('not twice when it was already entered in another account', () async {
        await spend(8000, from: nbe);
        await message(buy, sender: 'CIB');
        expect(await run(), 0);
      });

      test('the end of a number that was cut before tells the likeliest account', () async {
        await account('CIB Savings', AccountType.bank, '');
        final cut = await account('CIB Current', AccountType.bank, '1000,1234,5738');
        await message(real[1].$2, sender: 'CIB');
        expect(await run(), 1);
        expect(AppSettings(await db.settingsDao.readSettings()).askAccounts.values.single.account, cut.id);
      });

      test('the choice of the user is learned, by number or by sender', () async {
        final capture = CaptureRepository(db);
        await message(buy);
        expect(await capture.learnAccount((await read()).single, bank), '9999');
        expect(await run(), 1);
        const ref = 'EGP 70 paid at SHOP ref 123456';
        await message(ref, sender: 'MyBank');
        final c = (await read()).single;
        expect(c.account, isNull);
        expect(await capture.learnAccount(c, nbe), 'MyBank');
        expect(await run(), 1);
        expect((await db.balance(bank), await db.balance(nbe)), (-8000, -7000));
        expect(await capture.learnAccount(c, bank), isNull);
        await message(ref, sender: 'MyBank', at: _day.add(const Duration(days: 5)));
        expect(await run(), 0, reason: 'it writes about two accounts');
      });

      test('nothing is learned from the number of who got the money', () async {
        final capture = CaptureRepository(db);
        for (final (body, learned) in [
          ('EGP 500 transferred to account 7777', null),
          ('EGP 500 was transferred from your account. Beneficiary account: 7777', null),
          ('EGP 500 was transferred from your account to account 7777', null),
          ('Your account ending with ****7777 is debited with amount EGP 500 with transfer to another account', '7777'),
        ]) {
          await db.delete(db.smsItems).go();
          await message(body);
          expect((body, await capture.learnAccount((await read()).single, bank)), (body, learned));
        }
      });

      test('a phone company is not learned as a bank', () async {
        const credit = 'تم خصم 10 جنيه من رصيدك. رصيدك 5 جنيه';
        await message(credit, sender: 'Vodafone');
        expect(await CaptureRepository(db).learnAccount((await read()).single, bank), isNull);
        await db.settingsDao.put('smsSenders', '{"vodafone": ${bank.id}}');
        expect(await run(), 0);
      });

      test('a purchase without a number is recorded, and the choice of the user wins over the guess', () async {
        await message('تم خصم 200 جنيه لشراء من Store', sender: 'NBE');
        final c = (await read()).single;
        expect((c.account?.id, c.matched), (nbe.id, null), reason: 'a guess is not a match');
        await CaptureRepository(db).learnAccount(c, bank);
        expect(await run(), 1);
        expect((await db.balance(bank), await db.balance(nbe)), (-20000, 0));
      });
    });

    test('the same amount again is another payment, unless told within minutes', () async {
      await db.settingsDao.put('smsImport', 'true');
      await db.settingsDao.put('autoSmsSince', '0');
      Future<int> run() async => SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
      const metro = 'EGP 10 purchase at METRO with card 1122';
      await message(metro);
      expect(await run(), 1);
      await message('EGP 10 purchase at KFC with card 1122', at: _day.add(const Duration(minutes: 1)));
      await message(metro, at: _day.add(const Duration(minutes: 2)));
      expect(await run(), 0);
      await message(metro, at: _day.add(const Duration(hours: 5)));
      expect(await run(), 1);
      await spend(2500, title: 'Lunch', at: _day.add(const Duration(hours: 3)));
      await message('EGP 25 purchase at KFC with card 1122', at: _day.add(const Duration(hours: 1)));
      expect(await run(), 0, reason: 'typed by the user');
    });

    group('money sent or received', () {
      const out = 'تم تنفيذ تحويل لحظي من حسابكم رقم 3344 بمبلغ 500.00 جم إلى Omar H* S**** رقم مرجعي 123456789012',
          into = 'تم تنفيذ تحويل لحظي بمبلغ 500.00 جم إلى حسابك المنتهي بـ ********1122 من ***** برقم مرجعي 12ab';
      final later = _day.add(const Duration(minutes: 5));
      late CaptureRepository capture;
      setUp(() async {
        capture = CaptureRepository(db);
        await db.settingsDao.put('smsImport', 'true');
        await db.settingsDao.put('autoSmsSince', '0');
      });
      Future<Set<int>> asked() async => AppSettings(await db.settingsDao.readSettings()).askTransfers;
      Future<int> run() async => SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
      Future<List<Txn>> all() => db.ledgerDao.watchTransactions(ws).first;
      Future<Txn> of(TxType type) async => (await all()).singleWhere((t) => t.type == type);
      Future<void> moved(Account from, Account to) async {
        final t = (await all()).single;
        expect((t.type, t.accountId, t.toAccountId, t.title), (TxType.transfer, from.id, to.id, 'Omar H* S****'));
        expect((await db.balance(from), await db.balance(to)), (-50000 - 50, 50000), reason: 'and what InstaPay took');
        expect(((await asked()).length, (await read()).length), (0, 0));
      }

      for (final outFirst in [true, false]) {
        for (final aboutOut in [true, false]) {
          test('is one transfer after a yes about ${aboutOut ? 'what left' : 'what came'}, ${outFirst ? 'sent' : 'received'} first', () async {
            await message(outFirst ? out : into);
            expect(await run(), 1);
            await message(outFirst ? into : out, at: later);
            expect(await run(), 1);
            expect((await db.balance(nbe), await db.balance(bank)), (-50050, 50000));
            expect(await asked(), hasLength(2));
            await capture.answerTransfer(await of(aboutOut ? TxType.expense : TxType.income), aboutOut ? bank : nbe, egp);
            await moved(nbe, bank);
          });
        }
      }

      test('is recorded at both ends when the messages come together', () async {
        await message(out);
        await message(into, at: later);
        expect(await run(), 2);
        await capture.answerTransfer(await of(TxType.income), nbe, egp);
        await moved(nbe, bank);
      });

      test('needs no message from the other account', () async {
        await message('EGP 600 was credited to your account 1122');
        await run();
        await capture.answerTransfer(await of(TxType.income), cash, egp);
        expect((await db.balance(cash), await db.balance(bank)), (-60000, 60000));
      });

      test('takes the waiting message about the other end with it', () async {
        await message(out);
        await run();
        await message(into, at: later, app: 'com.bank'); // Never recorded by itself.
        expect(await run(), 0);
        final t = (await all()).single;
        final c = readCaptures(items: await db.settingsDao.pendingSms(), accounts: await db.ledgerDao.watchAccounts(ws).first,
            rules: const [], txns: [t], asked: await asked()).single;
        expect((c.isOtherEnd, c.isDuplicate, c.sameAs?.id), (true, true, t.id));
        await capture.answerTransfer(t, c.side, egp);
        await moved(nbe, bank);
      });

      test('stays as it is on a no', () async {
        await message(out);
        await message(into, at: later);
        await run();
        await capture.answerTransfer(await of(TxType.expense), null, egp);
        expect({for (final t in await all()) t.type}, {TxType.expense, TxType.income});
        expect((await asked()).single, (await of(TxType.income)).id);
      });

      test('is not counted twice when the user typed the other end', () async {
        await message(out);
        await run();
        final t = (await all()).single;
        await spend(50000, from: bank, type: TxType.income, at: _day);
        await expectLater(capture.answerTransfer(t, bank, egp), throwsA(isA<RuleException>()));
        expect((await asked()).single, t.id, reason: 'the question stays');
      });

      test('is not asked about with a rule that says it is spending', () async {
        await capture.saveRule(CaptureRulesCompanion.insert(workspaceId: ws, phrase: 'omar', kind: const Value(CaptureKind.expense)));
        await message(out);
        expect((await run(), (await asked()).length), (1, 0));
      });
    });

    group('what InstaPay takes', () {
      const sent = 'تم تنفيذ تحويل لحظي من حسابكم رقم 1122 بمبلغ 5000.00 جم إلى Omar H* S**** رقم مرجعي 123456789012';
      setUp(() async {
        await db.settingsDao.put('smsImport', 'true');
        await db.settingsDao.put('autoSmsSince', '0');
      });
      Future<void> run() async => SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
      Future<List<Txn>> all() => db.ledgerDao.watchTransactions(ws).first;
      Future<List<(int?, int)>> fees() async => [for (final t in await all()) if (t.fee > 0) (t.accountId, t.fee)];
      Future<Txn> transfer() async => (await all()).single;

      test('is added only to money sent that the message calls تحويل لحظي', () async {
        final wallet = await account('Vodafone Cash', AccountType.wallet, '4455'), savings = await account('CIB Savings', AccountType.bank, '6677');
        expect(instapayCharges(bank, await account('HSBC', AccountType.bank, '', currency: 'USD')), isFalse);
        for (final (body, fee) in [
          (sent, 500),
          ('تم تنفيذ تحويل لحظي من حسابكم رقم 1122 بمبلغ 30000.00 جم إلى Omar H* S****', 2000),
          ('InstaPay: You have sent EGP 5000 to AHMED ALI from your account 1122', 0),
          ('EGP 750 was debited from your account 1122 by IPN', 0),
          ('IPN outward transfer of EGP 750 from your account 1122', 75),
          ('Your account 1122 was debited with EGP 750 for IPN Outward', 75),
          ('IPN inward transfer of EGP 750 to your account 1122', 0),
          ('IPN purchase of EGP 750 at Vodafone from your account 1122', 75),
          ('Your account ending with ********1122 is debited with amount EGP 100.00DR On 27 DEC 2026 with transfer to  another account.', 0),
          ('تم تنفيذ تحويل لحظي من حسابكم رقم 3344 بمبلغ 2000.00 جم إلى Omar H* S**** رقم مرجعي 123456789012', 200),
          ('تم تنفيذ تحويل لحظي بمبلغ 2000.00 جم إلى حسابك المنتهي بـ ********1122 من ***** برقم مرجعي 12ab', 0),
          ('تم تنفيذ تحويل لحظي من حسابكم رقم 1122 بمبلغ 5000.00 جم والرسوم 5 جم', 0),
          ('EGP 900 purchase at KFC with card 1122', 0),
          ('ATM withdrawal of EGP 1000 from card 1122', 0),
          ('EGP 700 withdrawn from your account 1122', 0),
          ('You have sent USD 100 from your account 1122', 0),
          ('You have sent EGP 100 from your wallet 4455', 0),
          ('تم التحويل اللحظي بمبلغ 2000.00 جم من حسابك رقم 1122', 200),
          ('تم تحويل مبلغ 2000.00 جم من حسابك رقم 1122', 0),
          ('تم تنفيذ تحويل لحظي من حسابكم رقم 1122 بمبلغ 800.00 جم إلى حساب رقم 6677', 0), // One bank.
          ('تم تنفيذ تحويل لحظي من حسابكم رقم 1122 بمبلغ 800.00 جم إلى حساب رقم 3344', 80),
          ('EGP 800 was transferred from your account 1122 to account 3344', 0),
          ('EGP 800 was transferred between your accounts 1122 and 3344', 0),
        ]) {
          final p = parseBankSms(body)!;
          final accounts = [bank, nbe, wallet, savings];
          final from = matchAccount(accounts, p.cardDigits) ?? wallet;
          expect(p.isIncome ? 0 : instapayFeeOf(SmsItem(key: '', sender: 'BANK', body: body, date: _day, status: SmsStatus.pending), p, from, matchAccount(accounts, p.otherDigits)),
              fee, reason: body);
        }
      });

      test('is added to a bill paid by InstaPay, which Home does not ask about', () async {
        await message('IPN purchase of EGP 750 at Vodafone from your account 1122');
        await run();
        expect(await fees(), [(bank.id, 75)]);
        expect(await db.balance(bank), -75000 - 75);
        expect((await transfer()).amount, 75075, reason: 'one transaction');
        expect(AppSettings(await db.settingsDao.readSettings()).askTransfers, isEmpty);
      });

      test('follows the transfer', () async {
        await message(sent);
        await run();
        expect(await fees(), [(bank.id, 500)]);
        final t = await transfer();
        Future<void> change({Account? from, DateTime? at}) => LedgerRepository(db).saveTxn(
            id: t.id, workspaceId: ws, type: TxType.expense, amount: t.amount, currency: 'EGP', account: from ?? bank, date: at ?? t.date, title: t.title, rates: egp);
        await change(from: nbe, at: _day.add(const Duration(days: 1)));
        expect(((await fees()).single, await db.balance(nbe), await db.balance(bank)), ((nbe.id, 500), -500500, 0));
        final savings = await account('NBE Savings', AccountType.bank, '8899');
        await LedgerRepository(db).saveTxn(id: t.id, workspaceId: ws, type: TxType.transfer, amount: 500500, currency: 'EGP', account: nbe, toAccount: savings, date: t.date, rates: egp);
        expect(((await fees()).length, await db.balance(nbe), await db.balance(savings)), (0, -500000, 500000), reason: 'free inside one bank');
        await LedgerRepository(db).deleteTxn(await transfer());
        expect(await all(), isEmpty);
      });

      test('is not another payment, nor part of a loan of the same moment', () async {
        await message(sent);
        await run();
        await message('EGP 5 purchase at KFC with card 1122', at: _day.add(const Duration(hours: 1)));
        await run();
        expect({for (final t in await all()) t.amount: t.title}, {500500: 'Omar H* S****', 500: 'KFC'}, reason: 'the fee and the purchase are both 5 pounds');
        await message('EGP 5 InstaPay fee was debited from your account 1122', at: _day.add(const Duration(minutes: 1)));
        expect((await read()).single.isDuplicate, isTrue);
        final lent = await spend(100000, type: TxType.debtOut);
        await LedgerRepository(db).deleteTxns([lent]);
        expect(await fees(), [(bank.id, 500)]);
      });

      test('is the only part of a transfer between two banks that was spent', () async {
        await message(sent);
        await run();
        await CaptureRepository(db).answerTransfer(await transfer(), nbe, egp);
        final t = await transfer();
        expect((t.type, t.amount, t.toAmount, t.fee), (TxType.transfer, 500500, 500000, 500));
        expect((await db.balance(bank), await db.balance(nbe)), (-500500, 500000));
        final counted = countedTxns([t], const []);
        expect((Summary(counted, egp).expense, wholeTxns(counted).length), (500, 2));
        expect(await db.ledgerDao.watchTransactions(ws, TxFilter(types: const {TxType.expense}, categoryId: t.categoryId)).first, hasLength(1));
        await LedgerRepository(db).addAgain(t, egp);
        expect((await db.balance(bank), await db.balance(nbe)), (-1001000, 1000000));
        await message('تم إضافة مبلغ 5000 جنيه الى حسابكم رقم 3344', at: _day.add(const Duration(hours: 1)));
        expect((await read()).single.isDuplicate, isTrue);
      });

      test('goes when the money stayed in one bank', () async {
        final savings = await account('CIB Savings', AccountType.bank, '6677');
        await message(sent);
        await run();
        await CaptureRepository(db).answerTransfer(await transfer(), savings, egp);
        expect(await fees(), isEmpty);
        expect((await transfer()).type, TxType.transfer);
      });

      test('is left out when the user turned it off', () async {
        await db.settingsDao.put('instapayFees', 'false');
        await message(sent);
        await run();
        expect(await fees(), isEmpty);
        expect(await db.balance(bank), -500000);
      });
    });

    test('an SMS that just came is recorded, waits, or is nothing', () async {
      final repo = SettingsRepository(db);
      final now = DateTime.now().subtract(const Duration(seconds: 2));
      final inbox = <Map<String, Object>>[];
      var reads = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('mint/native'), (call) async => call.method == 'readSms' && ++reads > 1 ? inbox : const []);
      late Arrival told;
      Future<Arrived> arrive(String body) async {
        reads = 0;
        inbox.add({'sender': 'CIB', 'body': body, 'date': now.millisecondsSinceEpoch + inbox.length});
        told = await repo.recordArrived(body, wait: Duration.zero);
        return told.outcome;
      }

      const kfc = 'EGP 250 purchase at KFC with card 1122';
      expect(AppSettings(const {}).liveSms, isTrue, reason: 'told of until the user says no');
      expect(AppSettings(const {'liveSms': 'false'}).liveSms, isFalse);
      expect(await arrive(kfc), Arrived.waiting, reason: 'not turned on');
      await db.settingsDao.put('smsImport', 'true');
      await db.settingsDao.put('autoSmsSince', '${now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch}');
      expect(await arrive('EGP 90 purchase at Cilantro with card 1122'), Arrived.added);
      expect((told.title, told.text), ('−EGP 90 · Cilantro', 'Recorded in CIB.'));
      expect(await arrive('EGP 80 purchase at KFC with card 9999'), Arrived.added);
      expect((told.title, told.text), ('−EGP 80 · KFC', 'Which account is it? Tap to choose.'));
      expect(await arrive('تم تنفيذ تحويل لحظي من حسابكم رقم 1122 بمبلغ 2000.00 جم إلى Omar H* S**** رقم مرجعي 123456789012'), Arrived.added);
      expect(told.text, 'Recorded in CIB. With a fee of EGP 2.');
      expect(await arrive('EGP 500 paid at our new branch'), Arrived.waiting);
      expect(await arrive('Your OTP is 1234 for EGP 50'), Arrived.nothing);
      expect(await db.balance(bank), -25000 - 9000 - 8000 - 200000 - 200);
      expect((await repo.recordArrived('EGP 10 purchase at KFC with card 1122', wait: Duration.zero)).outcome, Arrived.late,
          reason: 'never reached the inbox');
    });

    test('the notification changes the category, which the shop keeps, or leaves it out', () async {
      final now = DateTime.now(), repo = SettingsRepository(db);
      final inbox = <Map<String, Object?>>[];
      const native = MethodChannel('mint/native');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (_) async => inbox);
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      await db.settingsDao.put('smsImport', 'true');
      await db.settingsDao.put('autoSmsSince', '${now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch}');
      Future<Map<String, Object?>> arrive(int amount, String shop) {
        final body = 'EGP $amount purchase at $shop with card 1122';
        inbox.add({'sender': 'CIB', 'body': body, 'date': now.millisecondsSinceEpoch + inbox.length});
        return CaptureNative.answer({'text': body, 'minutes': 1}, repo);
      }

      Future<Map<String, Object?>> tap(Object? txn, String id) => CaptureNative.answer({'txn': txn, 'answer': id}, repo);
      List<String> buttons(Map<String, Object?> told) => [for (final a in told['actions']! as List) (a as Map)['label'] as String];
      String id(Map<String, Object?> told, String label) =>
          (told['actions']! as List).cast<Map>().singleWhere((a) => (a['label'] as String).contains(label))['id'] as String;

      var told = await arrive(213, 'Corner Shop 12');
      expect((told['about'], buttons(told).length, buttons(told).last), ('', 3, 'Not an expense'));
      told = await tap(told['txn'], id(told, 'Shopping'));
      expect((told['about'], told['text']), ('Shopping', 'Moved to Shopping. Next time Corner Shop goes there by itself.'));
      expect(buttons(told).where((b) => b.contains('Shopping')), isEmpty);

      // Another till of the same shop, and another shop.
      expect((await arrive(70, 'CORNER SHOP 7'))['about'], 'Shopping');
      expect((await arrive(71, 'Cornish Tools'))['about'], '');

      // The newest choice wins, also when it was made on an older payment.
      final older = await arrive(1, 'Uber'), newer = await arrive(2, 'Uber');
      expect((older['about'], newer['about']), ('Transport', 'Transport'));
      await tap(older['txn'], id(older, 'Shopping'));
      expect((await arrive(3, 'UBER'))['about'], 'Shopping');
      expect((await arrive(4, 'Uber Eats'))['about'], isNot('Shopping'));

      told = await arrive(60, 'Corner Shop 12');
      told = await tap(told['txn'], 'skip');
      expect(buttons(told), ['Count it as spending']);
      final t = await (db.select(db.transactions)..where((x) => x.id.equals(told['txn']! as int))).getSingle();
      expect((t.uncounted, await db.balance(bank)), (true, -21300 - 7000 - 7100 - 1000 - 6000));
      told = await tap(t.id, 'count');
      expect((told['about'], buttons(told).length), ('Shopping', 3));
      expect((await tap(9999, 'skip'))['outcome'], 'nothing', reason: 'deleted since');
    });

    test('a withdrawal is not certain with two cash accounts or loose wording', () async {
      expect((await one('EGP 700 withdrawn from your account 1122')).isCertain, isFalse);
      await account('Safe', AccountType.cash, '');
      await message('Cash withdrawal of EGP 500 using card ending 1122', at: _day.add(const Duration(hours: 1)));
      expect((await read()).first.isCertain, isFalse);
    });

    test('a card payment goes to the card; the paying account is asked for unless named', () async {
      expect(shape(await one('We have received your payment of EGP 5,000 for credit card ending 5678')),
          (CaptureKind.transfer, null, visa.id, false));
      await message('EGP 900 was debited from your account 1122 for credit card payment 5678', at: _day.add(const Duration(hours: 1)));
      expect(shape((await read()).first), (CaptureKind.transfer, bank.id, visa.id, true));
    });

    test('own accounts, either order, make one transfer', () async {
      expect(shape(await one('EGP 1000 transferred to your account 3344 from your account 1122')),
          (CaptureKind.transfer, bank.id, nbe.id, true));
      await message('تم تحويل 2000 جنيه من حساب 3344 إلى حساب 1122', at: _day.add(const Duration(hours: 1)));
      expect(shape((await read()).first), (CaptureKind.transfer, nbe.id, bank.id, true));
    });

    test('a transfer to a person stays an expense', () async {
      expect(shape(await one('InstaPay: You have sent EGP 500 to AHMED ALI from your account 1122')),
          (CaptureKind.expense, bank.id, null, true));
    });

    test('money leaving one account and reaching another within a day is one transfer', () async {
      await message('EGP 750 was debited from your account 1122 by IPN');
      await message('تم إضافة مبلغ 750 جنيه الى حسابكم رقم 3344', at: _day.add(const Duration(hours: 20)));
      final c = (await read()).single;
      expect(shape(c), (CaptureKind.transfer, bank.id, nbe.id, false), reason: 'chance is possible, so it is only offered');
      expect(await read(apart: {c.sms.key}), hasLength(2));
      expect(await add(c), isTrue);
      expect((await db.balance(bank), await db.balance(nbe)), (-75000, 75000));
      expect(await db.settingsDao.watchPendingSms().first, isEmpty);
    });

    test('the bank and the card telling one card payment are certain', () async {
      await message('EGP 5000 debited from account 1122 by transfer');
      await message('Payment of EGP 5000 received on your credit card **5678', at: _day.add(const Duration(hours: 2)));
      expect(shape((await read()).single), (CaptureKind.transfer, bank.id, visa.id, true));
    });

    test('purchases, other amounts and later days do not pair', () async {
      await message('Purchase of EGP 750 at NOON using card 1122');
      await message('EGP 600 debited from your account 1122');
      await message('EGP 600 credited to your account 3344', at: _day.subtract(const Duration(hours: 25)));
      await message('EGP 750 credited to your account 3344');
      expect([for (final c in await read()) c.other], everyElement(isNull));
    });
  });

  group('duplicates', () {
    setUp(open);
    tearDown(() => db.close());

    Future<Capture> netflix() async {
      await message('Card 1122 charged EGP 200 at NETFLIX.COM');
      return (await read()).single;
    }

    test('same account, amount and direction within two days', () async {
      await spend(20000, title: 'Netflix', at: _day.subtract(const Duration(days: 2)));
      final c = await netflix();
      expect((c.sameAs?.title, c.isDuplicate, c.isCertain), ('Netflix', true, true));
    });

    test('not another account, amount, direction or week', () async {
      await spend(20000, from: nbe);
      await spend(20100);
      await spend(20000, type: TxType.income);
      await spend(20000, at: _day.subtract(const Duration(days: 3)));
      expect((await netflix()).isDuplicate, isFalse);
    });

    test('a transfer typed by hand matches the message', () async {
      await LedgerRepository(db).saveTxn(workspaceId: ws, type: TxType.transfer, amount: 100000, currency: 'EGP',
          account: bank, toAccount: cash, date: _day, rates: egp);
      await message('Cash withdrawal of EGP 1000 using card ending 1122');
      expect((await read()).single.isDuplicate, isTrue);
    });

    test('an unknown account matches any', () async {
      await spend(20000, title: 'Netflix');
      await message('EGP 200 paid to Netflix');
      expect((await read()).single.sameAs?.title, 'Netflix');
    });

    test('an SMS and a notification about one payment: the SMS stays', () async {
      await message('Card 1122 charged EGP 200 at NETFLIX.COM', sender: 'CIB', app: 'com.cib');
      await message('Card 1122 charged EGP 200 at NETFLIX.COM', sender: 'CIB', at: _day.add(const Duration(minutes: 1)));
      final all = await read();
      expect({for (final c in all) c.sms.app: c.isDuplicate}, {null: false, 'com.cib': true});
    });

    test('one transfer told by both banks, each naming both accounts', () async {
      await message('EGP 1000 transferred from your account 1122 to your account 3344', at: _day);
      await message('EGP 1000 transferred to your account 3344 from your account 1122', at: _day.add(const Duration(hours: 1)));
      await message('EGP 1000 transferred to your account 1122 from your account 3344', at: _day.add(const Duration(hours: 2)));
      await message('Cash withdrawal of EGP 500 using card ending 1122', at: _day.add(const Duration(hours: 3)));
      await message('Cash withdrawal of EGP 500 using card ending 1122', at: _day.add(const Duration(hours: 4)));
      expect([for (final c in await read()) c.isDuplicate], [false, false, false, true, false]);
    });

    test('two equal messages from one source are two payments', () async {
      await message('Card 1122 charged EGP 10 at METRO');
      await message('Card 1122 charged EGP 10 at METRO', at: _day.add(const Duration(hours: 5)));
      expect([for (final c in await read()) c.isDuplicate], [false, false]);
    });
  });

  group('rules', () {
    late CaptureRepository repo;
    setUp(() async {
      await open();
      repo = CaptureRepository(db);
    });
    tearDown(() => db.close());

    Future<void> rule(String phrase, {CaptureKind? kind, int? category, int? account, int? to, int? only}) =>
        repo.saveRule(CaptureRulesCompanion.insert(
            workspaceId: ws, phrase: phrase, kind: Value(kind), categoryId: Value(category), accountId: Value(account), toAccountId: Value(to), onlyAccountId: Value(only)));

    test('set the kind, category and accounts', () async {
      final fun = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.icon == 'fun');
      await rule('netflix', category: fun.id, account: nbe.id);
      await rule('Thndr', kind: CaptureKind.transfer, to: nbe.id);
      await message('EGP 200 paid at NETFLIX.COM');
      await message('EGP 300 debited from account 1122 at THNDR', at: _day.add(const Duration(hours: 1)));
      final [thndr, netflix] = await read();
      expect(shape(thndr), (CaptureKind.transfer, bank.id, nbe.id, true));
      expect((shape(netflix), netflix.categoryId), ((CaptureKind.expense, nbe.id, null, true), fun.id));
      await SettingsRepository(db).importSms(netflix.sms, netflix.parsed, nbe, [fun], egp, categoryId: netflix.categoryId);
      expect((await db.ledgerDao.watchTransactions(ws).first).single.categoryId, fun.id);
    });

    test('the longest phrase wins, and short ones match whole words', () async {
      await rule('noon', kind: CaptureKind.income);
      await rule('noon food', kind: CaptureKind.expense);
      await rule('we');
      final rules = await db.select(db.captureRules).get();
      expect(ruleFor(rules, 'BANK', 'Paid at NOON FOOD')?.phrase, 'noon food');
      expect(ruleFor(rules, 'BANK', 'We were'), isNotNull);
      expect(ruleFor(rules, 'BANK', 'You were'), isNull);
      expect(ruleFor(rules, 'WE', 'فاتورة'), isNotNull);
    });

    test('of one account are only for its messages', () async {
      await rule('zoomed', kind: CaptureKind.income, only: bank.id);
      await message('Zoomed EGP 200 on card 1122');
      await message('Zoomed EGP 300 on card 3344', at: _day.add(const Duration(hours: 1)));
      await message('Zoomed EGP 400 on card 9999', at: _day.add(const Duration(hours: 2)));
      await message('Zoomed EGP 500', at: _day.add(const Duration(hours: 3)));
      expect([for (final c in await read()) (c.parsed.amount, c.kind, c.account?.id)],
          [(50000, CaptureKind.income, bank.id), (20000, CaptureKind.income, bank.id)]);
    });

    test('may be the same for two accounts and mean something else', () async {
      await rule('zoomed', kind: CaptureKind.income, only: bank.id);
      await rule('zoomed', kind: CaptureKind.expense, only: nbe.id);
      await rule('zoomed', kind: CaptureKind.ignore);
      await expectLater(rule('ZOOMED', kind: CaptureKind.income, only: bank.id), completes);
      expect(await db.select(db.captureRules).get(), hasLength(3));
      await message('Zoomed EGP 200 on card 1122');
      await message('Zoomed EGP 300 on card 3344', at: _day.add(const Duration(hours: 1)));
      await message('Zoomed EGP 500', at: _day.add(const Duration(hours: 2)));
      final [unknown, second, first] = await read();
      expect((first.kind, second.kind), (CaptureKind.income, CaptureKind.expense));
      expect((unknown.account, unknown.isCertain), (null, false), reason: 'the user says whose it is');
    });

    test('that only one of several accounts has suggest it, and the user confirms', () async {
      await rule('zoomed', kind: CaptureKind.expense, only: bank.id);
      await message('Zoomed EGP 500. Ref no 123456');
      final c = (await read()).single;
      expect((c.account?.id, c.isCertain, c.mayBeOwn), (bank.id, false, false));
    });

    test('of one account ignore nothing that may be of another', () async {
      await rule('kfc', kind: CaptureKind.ignore, only: bank.id);
      await message('EGP 200 paid at KFC');
      await message('EGP 300 paid at KFC with card 1122', at: _day.add(const Duration(hours: 1)));
      expect([for (final c in await read()) c.parsed.amount], [20000]);
    });

    test('learned from a message change the word its account has', () async {
      await rule('kfc', kind: CaptureKind.expense, only: bank.id);
      final row = CaptureRulesCompanion.insert(workspaceId: ws, phrase: 'KFC', kind: const Value(CaptureKind.income));
      await repo.saveRule(row, learnedFrom: bank.id);
      await repo.saveRule(row, learnedFrom: nbe.id);
      expect({for (final r in await db.select(db.captureRules).get()) r.onlyAccountId: r.kind},
          {bank.id: CaptureKind.income, null: CaptureKind.income});
    });

    test('of an account go with it', () async {
      await rule('zoomed', kind: CaptureKind.income, only: nbe.id);
      await (db.delete(db.accounts)..where((a) => a.id.equals(nbe.id))).go();
      expect(await db.select(db.captureRules).get(), isEmpty);
    });

    test('ignore clears waiting messages and stops later ones', () async {
      await message('EGP 200 paid at KFC', sender: 'Ads');
      await rule('ads', kind: CaptureKind.ignore);
      expect(await db.settingsDao.watchPendingSms().first, isEmpty);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('mint/native');
      messenger.setMockMethodCallHandler(channel, (_) async => [
            {'sender': 'Ads', 'body': 'EGP 300 paid at KFC', 'date': _day.millisecondsSinceEpoch},
            {'sender': 'CIB', 'body': 'EGP 300 paid at KFC', 'date': _day.millisecondsSinceEpoch},
          ]);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(await SettingsRepository(db).scanSms(AppSettings(const {}), DateTime.now()), 1);
    });

    test('one rule for a phrase', () async {
      await rule('KFC', kind: CaptureKind.income);
      await rule('kfc', kind: CaptureKind.expense);
      expect((await db.select(db.captureRules).get()).single.kind, CaptureKind.expense);
      expect(() => rule(' '), throwsA(isA<RuleException>()));
    });
  });

  group('payment notifications', () {
    late CaptureRepository repo;
    setUp(() async {
      await open();
      repo = CaptureRepository(db);
    });
    tearDown(() => db.close());

    String line(String app, String text) =>
        jsonEncode({'app': app, 'label': 'Wallet $app', 'text': text, 'date': _day.millisecondsSinceEpoch});

    test('move to the review list once and are deleted from the file', () async {
      final lines = [line('a', 'Paid\nEGP 50 at KFC'), line('a', 'Your OTP is 1234 to pay EGP 50'), '{"app":"a'];
      for (var i = 0; i < 2; i++) {
        kept = [...lines];
        await repo.drainNotifications();
        expect(kept, isEmpty);
      }
      final s = (await db.select(db.smsItems).get()).single;
      expect((s.app, s.sender, s.date), ('a', 'Wallet a', _day));
    });

    test('a blocked app is dropped and Android is told', () async {
      await message('Paid EGP 50 at KFC', app: 'a');
      await message('Paid EGP 60 at KFC', app: 'b');
      await repo.blockApp('a', 'Wallet a');
      expect((await db.select(db.smsItems).get()).single.app, 'b');
      expect((native.last.arguments as Map)['blocked'], ['a']);
      kept = [line('a', 'Paid EGP 70 at KFC')];
      await repo.drainNotifications();
      expect(await db.select(db.smsItems).get(), hasLength(1));
      await repo.unblockApp('a');
      expect((native.last.arguments as Map)['blocked'], isEmpty);
    });

    test('turning it off deletes what waits, but not SMS', () async {
      await repo.setNotificationImport(true);
      expect((native.last.arguments as Map)['notifications'], isTrue);
      await message('Paid EGP 50 at KFC', app: 'a');
      await message('Paid EGP 50 at KFC');
      expect(await repo.waitingNotifications(), 1);
      await repo.setNotificationImport(false);
      expect((await db.select(db.smsItems).get()).single.app, isNull);
      expect((native.last.arguments as Map)['notifications'], isFalse);
    });

    test('turning SMS off deletes what waits, and on again looks from the start', () async {
      await message('Paid EGP 50 at KFC', app: 'a');
      await message('Paid EGP 50 at KFC');
      await db.settingsDao.put('smsScannedTo', '${_day.millisecondsSinceEpoch}');
      await repo.setSmsImport(false);
      expect((await db.select(db.smsItems).get()).single.app, 'a');
      final s = AppSettings(await db.settingsDao.readSettings());
      expect((s.smsImport, s.smsScannedTo), (false, null));
    });

    test('messages waiting for more than 90 days are forgotten', () async {
      await message('Paid EGP 50 at KFC', at: _day.subtract(const Duration(days: 95)));
      await message('Paid EGP 60 at KFC', at: _day.subtract(const Duration(days: 80)));
      await repo.drainNotifications();
      expect((await db.select(db.smsItems).get()).single.body, contains('60'));
    });

    test('a keyword reads messages whose wording Mint does not know', () async {
      const body = 'Zapped EGP 45 with 1122x card 1122', offer = 'Zapped! Win EGP 45';
      await db.settingsDao.put('smsScannedTo', '5');
      expect(parseBankSms(body), isNull);
      await repo.saveRule(CaptureRulesCompanion.insert(workspaceId: ws, phrase: 'zapped', kind: const Value(CaptureKind.income), accountId: Value(bank.id)));
      expect((native.last.arguments as Map)['keywords'], ['zapped']);
      expect(AppSettings(await db.settingsDao.readSettings()).smsScannedTo, isNull, reason: 'the inbox is read again');
      await message(body);
      final c = (await read()).single;
      expect((shape(c), c.parsed.amount, c.isPlain(oneAccount: false)), ((CaptureKind.income, bank.id, null, true), 4500, true));
      await message(offer);
      expect([for (final c in await read()) if (c.sms.body == offer) c.isPlain(oneAccount: true)], [false], reason: 'it names no card');
      const code = 'Zapped: your OTP is 1234 for EGP 45';
      await message(code);
      expect(await read(), hasLength(2), reason: 'never a code');
      await repo.deleteRule((await db.select(db.captureRules).get()).single);
      expect(await read(), isEmpty);
      expect((await db.select(db.smsItems).get()).map((s) => s.body), [code]);
    });

    test('the SMS alert needs SMS import', () async {
      await db.settingsDao.put('liveSms', 'true');
      await repo.applySettings();
      expect((native.last.arguments as Map)['liveSms'], isFalse);
      await db.settingsDao.put('smsImport', 'true');
      await repo.applySettings();
      expect((native.last.arguments as Map)['liveSms'], isTrue);
      await db.settingsDao.put('liveSms', 'false');
      await repo.applySettings();
      final sent = native.last.arguments as Map;
      expect((sent['liveSms'], sent['alerts']), (true, false), reason: 'recorded without a word');
    });

    test('a damaged blocked list is empty', () => expect(AppSettings({'blockedApps': '[1'}).blockedApps, isEmpty));
  });

  group('balance told by the bank', () {
    setUp(open);
    tearDown(() => db.close());

    test('is compared only when nothing newer was added', () async {
      await message('EGP 100 debited from card 1122 at KFC. Available balance 5,230');
      final c = (await read()).single;
      await add(c);
      final (account, told) = toldBalance(c.sms, c.parsed, c.matched)!;
      final repo = CaptureRepository(db);
      expect((await repo.balanceGap(account.id, told, egp))?.current, -10000);
      await LedgerRepository(db).correctBalance(account, current: -10000, target: told.amount);
      expect(await repo.balanceGap(account.id, told, egp), isNull);
      await spend(500, at: _day.add(const Duration(hours: 1)));
      expect(await repo.balanceGap(account.id, told, egp), isNull);
      expect(toldBalance(c.sms, c.parsed, visa), isNull, reason: 'the message gives no limit for it');
      expect([for (final t in await db.ledgerDao.watchTransactions(ws).first) if (isAdjustment(t)) (t.type, t.amount)], [(TxType.income, 533000)]);
    });

    test('what is left to spend on a credit card', () {
      for (final (body, left) in [
        ('Your credit card #5678 was charged for EGP 1234.50 at Some Shop b on 29/12/26  at 08:00. Available limit is  7000.50 and the available international limit to use is EGP 150000', (700050, null)),
        ('EGP 100 debited from card 1234 at NOON. Available limit EGP 5,230', (523000, 'EGP')),
        ('تم خصم 100 جنيه من بطاقة 1234 عند نون الحد المتاح 5000 جنيه', (500000, 'EGP')),
        ('تم خصم 310 EGP من بطاقة الائتمان رقم 3344 عند BIM المتاح 5000.25EGP للمزيد اتصل', (500025, 'EGP')),
        ('USD 10 purchase at STEAM with card 5678. Avl. limit: EGP 900', (90000, 'EGP')),
        ('EGP 100 purchase at NOON. Your credit limit is EGP 50,000', null),
        ('EGP 100 purchase at NOON. Available international limit EGP 50,000', null),
        ('EGP 100 purchase at NOON. Available limit on 12/11 is EGP 50,000', null),
        ('EGP 100 purchase at NOON. International available limit EGP 50,000', null),
        ('EGP 100 purchase at NOON with card 5678', null),
      ]) {
        final a = parseBankSms(body)!.available;
        expect(a == null ? null : (a.amount, a.currency), left, reason: body);
      }
    });

    test('a credit card follows the limit its bank tells, with a transaction that says so', () async {
      await db.settingsDao.put('smsImport', 'true');
      await db.settingsDao.put('autoSmsSince', '0');
      await (db.update(db.accounts)..where((a) => a.id.equals(visa.id))).write(const AccountsCompanion(creditLimit: Value(1000000)));
      Future<int> run() async => SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
      Future<List<(TxType, int)>> adjusted() async =>
          [for (final t in await db.ledgerDao.watchTransactions(ws).first) if (isAdjustment(t)) (t.type, t.amount)];
      String buy(int amount, int left) => 'Your credit card #5678 was charged for EGP $amount at Shop$amount on 29/12/26. Available limit is $left';

      await message(buy(100, 9500), at: _day);
      expect(await run(), 1);
      expect((await db.balance(visa), (await adjusted()).single), (-50000, (TxType.expense, 40000)), reason: 'EGP 400 was spent before');
      // The same amount as the adjustment is still a payment of its own.
      await message(buy(400, 9100), at: _day.add(const Duration(hours: 1)));
      expect(await run(), 1);
      expect((await db.balance(visa), (await adjusted()).length), (-90000, 1), reason: 'they agree');
      await message(buy(50, 20000), at: _day.add(const Duration(hours: 2)));
      expect(await run(), 1);
      expect((await db.balance(visa), (await adjusted()).length), (-95000, 1), reason: 'more than the limit in Mint');
      // Installments still to come are out of the limit, not owed yet.
      await db.into(db.debts).insert(DebtsCompanion.insert(
          workspaceId: ws, title: 'TV', direction: DebtDirection.owedByMe, principal: 100000, currency: 'EGP',
          isInstallment: const Value(true), installments: const Value(10), cardId: Value(visa.id)));
      await message(buy(10, 8040), at: _day.add(const Duration(hours: 3)));
      expect(await run(), 1);
      expect((await db.balance(visa), (await adjusted()).length), (-96000, 1));
      expect(countedTxns(await db.ledgerDao.watchTransactions(ws).first, const []), hasLength(4), reason: 'adjustments are not spending');
    });
  });

  group('screens', () {
    // Database work takes several turns, which a still screen does not wait for.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
    }

    Future<void> start(WidgetTester tester, Widget home, {TextDirection direction = TextDirection.ltr}) async {
      tester.view
        ..physicalSize = const Size(360, 2400)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(_Unlocked.new)],
        child: MaterialApp(theme: mintTheme(Brightness.light), home: Directionality(textDirection: direction, child: home)),
      ));
      await settle(tester);
      addTearDown(() => db.close());
    }

    Future<List<Txn>> txns(WidgetTester tester) async =>
        (await tester.runAsync(() => db.ledgerDao.watchTransactions(ws).first))!;

    testWidgets('add all takes the clear ones, leaves duplicates and offers the balance', (tester) async {
      await tester.runAsync(() async {
        await open();
        await message('EGP 100 debited from card 1122 at KFC. Available balance 5,230', at: _day);
        await message('EGP 30 debited from card 3344 at ZARA', sender: 'Some App', app: 'x', at: _day.subtract(const Duration(days: 1)));
        await message('EGP 75 paid at COSTA', at: _day.subtract(const Duration(hours: 1)));
        await spend(20000, title: 'Netflix', from: nbe);
        await message('Card 3344 charged EGP 200 at NETFLIX.COM', at: _day.subtract(const Duration(hours: 2)));
      });
      await start(tester, const SmsReviewScreen());
      expect(find.textContaining('Looks like “Netflix”'), findsOneWidget);
      expect(find.textContaining('Some App'), findsOneWidget);
      await tester.tap(find.text('Add 1 that are clear'));
      await settle(tester);
      expect(find.text('Added 1. 1 was left because it looks already added.'), findsOneWidget);
      expect(find.text('Correct the balance of CIB?'), findsOneWidget);
      await tester.tap(find.text('Correct it'));
      await settle(tester);
      expect(await tester.runAsync(() => db.balance(bank)), 523000);
      await tester.tap(find.text('Same one'));
      await settle(tester);
      expect(find.text('Same one'), findsNothing);
      expect((await txns(tester)).where((t) => !isAdjustment(t)), hasLength(2));
      await tester.pumpWidget(const SizedBox());
    });

    for (final arabic in [false, true]) {
      testWidgets('Home asks once which account a number is${arabic ? ' in Arabic' : ''}', (tester) async {
        late Account savings;
        await tester.runAsync(() async {
          await open();
          savings = await account('CIB Savings', AccountType.bank, '');
          await db.settingsDao.put('language', arabic ? 'ar' : 'en');
          await db.settingsDao.put('smsImport', 'true');
          await db.settingsDao.put('autoSmsSince', '0');
          for (final amount in [40, 50]) {
            await message('InstaPay: You have sent EGP $amount to AHMED ALI from your account 7382', sender: 'CIB', at: DateTime.now());
          }
          expect(await SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp), 2);
        });
        addTearDown(() => useArabic = false);
        await start(tester, const Scaffold(body: SingleChildScrollView(child: Column(children: [AccountQuestionCard(), TransferQuestion()]))),
            direction: arabic ? TextDirection.rtl : TextDirection.ltr);
        expect(find.textContaining('••7382'), findsOneWidget);
        expect(find.text('It is {account}'.tr({'account': 'CIB Savings'})), findsOneWidget);
        expect(find.text('Was this between your accounts?'.tr()), findsNothing, reason: 'its account first');
        await tester.tap(find.text('Another one'.tr()));
        await settle(tester);
        await tester.tap(find.text('CIB'));
        await settle(tester);
        expect(find.textContaining('••7382'), findsNothing);
        expect(find.text('Was this between your accounts?'.tr()), findsOneWidget);
        expect({for (final t in await txns(tester)) t.accountId}, {bank.id});
        expect(savings.id, isNot(bank.id));
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('Home asks whether money sent stayed with the user${arabic ? ' in Arabic' : ''}', (tester) async {
        await tester.runAsync(() async {
          await open();
          await db.settingsDao.put('language', arabic ? 'ar' : 'en');
          await db.settingsDao.put('smsImport', 'true');
          await db.settingsDao.put('autoSmsSince', '0');
          final now = DateTime.now();
          await message('EGP 30 was credited to your account 1122', at: now.subtract(const Duration(minutes: 20)));
          await message('InstaPay: You have sent EGP 40 to AHMED ALI from your account 1122', at: now.subtract(const Duration(minutes: 9)));
          await message('InstaPay: You have sent EGP 500 to AHMED ALI from your account 1122', at: now.subtract(const Duration(minutes: 5)));
          await message('EGP 500 was credited to your account 3344', at: now);
          await SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
        });
        addTearDown(() => useArabic = false);
        await start(tester, const Scaffold(body: SingleChildScrollView(child: TransferQuestion())), direction: arabic ? TextDirection.rtl : TextDirection.ltr);
        Future<void> tap(String key) async {
          await tester.tap(find.text(key.tr()));
          await settle(tester);
        }

        // The two about 500 are asked about once.
        expect(find.text('The same amount left {account}.'.tr({'account': 'CIB'})), findsOneWidget);
        expect(find.text(trCount(2, 'Skip, 1 more', 'Skip, {n} more')), findsOneWidget);
        await tap('Yes, choose where from');
        expect(find.text('NBE'), findsNothing, reason: 'it is there now');
        expect(find.text('The same amount left here'.tr()), findsOneWidget);
        await tester.tap(find.text('CIB'));
        await settle(tester);
        expect(find.text('Yes, choose where to'.tr()), findsOneWidget, reason: 'the next question');
        await tester.tap(find.text(trCount(1, 'Skip, 1 more', 'Skip, {n} more')));
        await settle(tester);
        expect(find.text('Yes, choose where from'.tr()), findsOneWidget);
        await tap('No');
        expect(find.text('Money paid back to me'.tr()), findsOneWidget);
        await tap('Leave it as income');
        await tap('No');
        expect(find.byType(FilledButton), findsNothing);
        expect({for (final x in await txns(tester)) x.sent: x.type}, {50000: TxType.transfer, 4000: TxType.expense, 3000: TxType.income});
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final (what, sameBank, arrived) in [('someone else there', false, false), ('their own account there', true, false), ('another bank, when it arrived there', false, true)]) {
      testWidgets('a transfer without the words of InstaPay stayed in its bank: $what', (tester) async {
        late Account? savings;
        await tester.runAsync(() async {
          await open();
          await db.settingsDao.put('smsImport', 'true');
          await db.settingsDao.put('autoSmsSince', '0');
          savings = sameBank ? await account('CIB Savings', AccountType.bank, '6677') : null;
          final now = DateTime.now();
          await message('Your account ending with ********1122 is debited with amount EGP 90.00DR with transfer to another account.', at: now.subtract(const Duration(minutes: 9)));
          if (arrived) await message('EGP 90 was credited to your account 3344', at: now);
          await SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
        });
        await start(tester, const Scaffold(body: SingleChildScrollView(child: TransferQuestion())));
        expect(find.byType(FilledButton), sameBank || arrived ? findsOneWidget : findsNothing);
        if (sameBank) {
          await tester.tap(find.byType(FilledButton));
          await settle(tester);
          expect(find.text('NBE'), findsNothing);
          await tester.tap(find.text('CIB Savings'));
          await settle(tester);
          expect((await txns(tester)).single.toAccountId, savings!.id);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final (choice, opens) in [('Money paid back to me', 'What did it pay back?'), ('Choose a category', 'Edit transaction')]) {
      testWidgets('money that came in can be explained: $choice', (tester) async {
        await tester.runAsync(() async {
          await open();
          await db.settingsDao.put('language', 'en');
          await db.settingsDao.put('smsImport', 'true');
          await db.settingsDao.put('autoSmsSince', '0');
          await message('EGP 30 was credited to your account 1122', at: DateTime.now());
          await SettingsRepository(db).addClear(AppSettings(await db.settingsDao.readSettings()), ws, egp);
        });
        await start(tester, const Scaffold(body: SingleChildScrollView(child: TransferQuestion())));
        for (final text in ['No', choice]) {
          await tester.tap(find.text(text));
          await settle(tester);
        }
        expect(find.text(opens), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a waiting message says why, and choosing its account once is enough', (tester) async {
      await tester.runAsync(() async {
        await open();
        await db.settingsDao.put('smsImport', 'true');
        await db.settingsDao.put('autoSmsSince', '0');
        for (final (i, shop) in ['KFC', 'BIM', 'ZARA'].indexed) {
          await message('EGP ${80 + i} purchase at $shop with card 9999');
        }
      });
      await start(tester, const SmsReviewScreen());
      expect(find.textContaining('does not know its account'), findsNWidgets(3));
      await tester.tap(find.text('Review').first);
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
      expect(await txns(tester), isEmpty, reason: 'it must be chosen');
      await tester.tap(find.byType(AccountField).first);
      await settle(tester);
      await tester.tap(find.text('CIB (EGP)'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
      expect((await txns(tester)).map((t) => t.accountId), [bank.id, bank.id, bank.id]);
      expect(find.textContaining('All caught up'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an older waiting message holds the balance offer back', (tester) async {
      await tester.runAsync(() async {
        await open();
        await message('EGP 100 debited from card 1122 at KFC. Available balance 5,230');
        await message('EGP 60 withdrawn from card 1122. Available balance 5,330', at: _day.subtract(const Duration(hours: 1)));
      });
      await start(tester, const SmsReviewScreen(), direction: TextDirection.rtl);
      await tester.tap(find.text('Add 1 that are clear'));
      await settle(tester);
      expect(find.text('Correct it'), findsNothing);
      await tester.tap(find.text('Ignore'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Ignore'));
      await settle(tester);
      expect(find.text('Correct it'), findsOneWidget);
      await tester.tap(find.text('Correct it'));
      await settle(tester);
      expect(await tester.runAsync(() => db.balance(bank)), 523000);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('changing the kind in review can be remembered', (tester) async {
      await tester.runAsync(() async {
        await open();
        await message('EGP 300 credited to account 1122 from THNDR');
      });
      await start(tester, const SmsReviewScreen());
      await tester.tap(find.text('Review'));
      await settle(tester);
      expect(find.textContaining('Remember for'), findsNothing);
      await tester.tap(find.text('Transfer'));
      await settle(tester);
      await tester.tap(find.byType(AccountField).first);
      await settle(tester);
      await tester.tap(find.text('NBE (EGP)').last);
      await settle(tester);
      await tester.ensureVisible(find.text('Remember for messages with “THNDR”'));
      await tester.tap(find.text('Remember for messages with “THNDR”'));
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);
      final t = (await txns(tester)).single;
      expect((t.type, t.accountId, t.toAccountId), (TxType.transfer, nbe.id, bank.id));
      final rule = (await tester.runAsync(() => db.select(db.captureRules).get()))!.single;
      expect((rule.phrase, rule.kind, rule.accountId, rule.toAccountId), ('THNDR', CaptureKind.transfer, nbe.id, null));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('rules are listed, added and deleted', (tester) async {
      await tester.runAsync(() async {
        await open();
        await db.settingsDao.put('blockedApps', '{"a":"Wallet a"}');
      });
      await start(tester, const CaptureRulesScreen());
      expect(find.text('Wallet a'), findsOneWidget);
      expect(find.text('CIB'), findsOneWidget);
      expect(find.text('Cash'), findsNothing);
      await tester.tap(find.text('Add').first);
      await settle(tester);
      expect(find.text('CIB (EGP)'), findsOneWidget, reason: 'its account is chosen already');
      expect(find.text('Every account'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'Netflix');
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(find.text('Choose what the word means.'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<CaptureKind?>));
      await settle(tester);
      await tester.tap(find.text('Always ignore').last);
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Netflix'));
      await settle(tester);
      await tester.tap(find.byTooltip('Delete'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await settle(tester);
      expect(find.textContaining('No words yet'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('settings explain notification access before Android opens', (tester) async {
      await tester.runAsync(open);
      await start(tester, const SettingsScreen(part: SettingsPart.messages));
      expect(find.text('Tell me when a bank SMS arrives'), findsNothing);
      await tester.scrollUntilVisible(find.text('Read payment notifications'), 200, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Read payment notifications'));
      await settle(tester);
      await tester.tap(find.text('Read payment notifications'));
      await settle(tester);
      expect(find.textContaining('Allow restricted settings'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(native.any((c) => c.method == 'openNotificationAccess'), isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
