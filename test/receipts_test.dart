import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/services/receipt_reader.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

// One pixel.
const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class _Unlocked extends LockNotifier {
  @override
  AppLock build() => const AppLock(LockStatus.unlocked);
}

final _now = DateTime(2026, 12, 28, 12);
Receipt _read(String text, {String english = '', String currency = 'EGP'}) =>
    parseReceipt(text, currency, english: english, now: _now);
int? _total(String text, {String currency = 'EGP'}) => _read(text, currency: currency).amount;

void main() {
  group('parseReceipt', () {
    test('an English till receipt: total, not subtotal, tax, cash or change', () {
      final r = _read('CARREFOUR\nMaadi City Centre\nTax No. 204-883-126\nDate: 14/12/2026 18:42\nReceipt: 000451\n\n'
          'Milk 1L x2 84.00\nBread 25.50)\nSubtotal 544.45\nVAT 14% (6222\nTOTAL 620.67\nCash 700.00\nChange 79.33\nThank you');
      expect(r, (amount: 62067, date: DateTime(2026, 12, 14), shop: 'CARREFOUR'));
    });

    test('an Arabic one as Tesseract writes it, with direction marks and worn dates', () {
      final r = _read('أسواق المدينة\nفرع مدينة نصر\nرقم التسجيل الضريبي 126[]883[]204\nالتاريخ: 14[]12[]2026 18:42\n84.00 os\n'
          '\u200E544.45 \u200Fالمجموع الفرعي\u200E\n76.22 \u200Fضريبة القيمة المضافة\u200E\n620.67 \u200Fالإجمالي\u200E\n'
          '\u200E700,00 \u200Fالمدفوع\u200E\n\u200E71 \u200Fالباقي\u200E\nشكرا لزيارتكم');
      expect(r, (amount: 62067, date: DateTime(2026, 12, 14), shop: 'أسواق المدينة'));
    });

    test('numbers come from the English reading when the lines match', () {
      const arabic = 'كازيون\nKazyon Market\n13:20 2026/12/22\nزيت 89.00\nالإجمالي Total 0 ج.م\nكاش Cash 200.00\nالباقي Change 10.00';
      const english = '\nKazyon Market\n2026/12/22 13:20\n89.00\nae 190.00 Total\n200.00 Cash\n10.00 Change ,';
      expect(_read(arabic, english: english), (amount: 19000, date: DateTime(2026, 12, 22), shop: 'كازيون'));
      // Another number of lines says nothing about which belongs to which.
      expect(_read(arabic, english: '190.00').amount, isNull);
    });

    test('Arabic digits and separators', () {
      expect(_read('معرض النور\n١/١٢/٢٠٢٦\nثلاجة ١٨٬٤٩٩٫٠٠\nالاجمالى ١٨٬٧٤٩٫٠٠\nالمدفوع ٢٠٬٠٠٠٫٠٠'),
          (amount: 1874900, date: DateTime(2026, 12), shop: 'معرض النور'));
    });

    test('noisy digits', () {
      expect(_total('TOTAL 62O.67'), 62067);
      expect(_total('T0TAL l84.8O'), 18480);
      expect(_total('Total 620 .67'), 62067);
      expect(_total('Net Amount 18, 249.00'), 1824900);
      expect(_total('NetAmount 18.249.00'), 1824900);
      expect(_total('الإجماللي 620.67'), 62067);
      // Beside prices with decimals, one that lost its dot is not believed.
      expect(_total('Vitamin C 115.50\nPanadol 42.00\nAmount Due 157350'), isNull);
    });

    test('which total counts', () {
      expect(_total('Net 544.45\nVAT 76.22\nTotal 620.67\nTotal savings 900.00'), 62067);
      expect(_total('الإجمالي 310.00\nخدمة 37.20\nالصافي 347.20'), 34720);
      expect(_total('Total 18,749.00\nDiscount -500.00\nNet 18,249.00'), 1824900);
      expect(_total('Grand Total 184.80\nTotal 165.00'), 18480);
      expect(_total('الإجمالي شامل الضريبة 185.00\nضريبة 22.72'), 18500);
      expect(_total('Total VAT 22.72\nالمبلغ المطلوب 185.00'), 18500);
      // The word for "sub" was lost, but the sum gives it away.
      expect(_total('المجموع 544.45\nx 76.22\nx 620.67\nx 700.00'), 62067);
      expect(_total('الإجمالي 185\nالمدفوع 200'), 18500);
      expect(_total('Total 1.250', currency: 'KWD'), 1250);
    });

    test('cash and paid lines are no tax and total', () {
      expect(_total('Total 50.00\nCash 50.00\nPaid 100.00'), 5000);
    });

    test('without a readable total, only what adds up or stands alone', () {
      expect(_total('a 42.00\nb 157.50\nc 200.00\nd 42.50'), 15750);
      expect(_total('Coffee\nEGP 85.00'), 8500);
      expect(_total('a 42.00\nb 115.50\nc 200.00'), isNull);
      expect(_total('Tel 19600\nItems: 2'), isNull);
      expect(_total('الاجمالي 7'), isNull); // What is left of Arabic digits.
      expect(_total(''), isNull);
    });

    test('dates: day first or year first, not in the future, not over a year old', () {
      DateTime? date(String s) => _read(s).date;
      expect(date('27-12-2026 21:03'), DateTime(2026, 12, 27));
      expect(date('5.12.26'), DateTime(2026, 12, 5));
      expect(date('2026-12-20 09:15'), DateTime(2026, 12, 20));
      expect(date('٢٠/١٢/٢٠٢٦'), DateTime(2026, 12, 20));
      expect(date('28/12/2025'), DateTime(2025, 12, 28));
      expect(date('29/12/2026'), isNull);
      expect(date('27/12/2025'), isNull);
      expect(date('31/02/2026'), isNull);
      expect(date('Valid until 01/06/2027\nDate 26/12/2026'), DateTime(2026, 12, 26));
      expect(date('Tax No. 204-883-126'), isNull);
    });

    test('the shop: a known name first, else the first line that reads like one', () {
      expect(_read('Tax Invoice\nEl Ezaby Pharmacy\nTel 19600').shop, 'El Ezaby Pharmacy');
      expect(_read('0 . £ +\n= Brown Nose Coffee\n12 Road 9').shop, 'Brown Nose Coffee');
      expect(_read('فاتورة ضريبية\nمطعم الشرقاوي').shop, 'مطعم الشرقاوي');
      expect(_read('12:40\n#99').shop, '');
    });
  });

  group('the form', () {
    late MintDatabase db;
    late int ws;
    late File file;
    Object? answer;
    Object? sent;

    const camera = MethodChannel('mint/camera'), native = MethodChannel('mint/native'), reader = MethodChannel('mint/receipt');
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

    setUp(() async {
      db = await openTestDb();
      ws = await db.ws();
      file = File('${Directory.systemTemp.createTempSync('mint_receipt').path}/photo.jpg')..writeAsBytesSync([1, 2, 3]);
      final today = DateTime.now();
      answer = ['El Ezaby Pharmacy\n${today.day}/${today.month}/${today.year}\nTotal 157.50\nCash 200.00', ''];
      sent = null;
      messenger.setMockMethodCallHandler(camera, (_) async => file.path);
      messenger.setMockMethodCallHandler(native, (_) async => base64Decode(_png));
      messenger.setMockMethodCallHandler(reader, (call) async {
        sent = call.arguments;
        final a = answer;
        if (a is Completer) return a.future;
        return a ?? (throw PlatformException(code: 'not_read'));
      });
    });
    tearDown(() async {
      for (final c in [camera, native, reader]) {
        messenger.setMockMethodCallHandler(c, null);
      }
      await db.close();
      file.parent.deleteSync(recursive: true);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> start(WidgetTester tester, {bool arabic = false, Brightness brightness = Brightness.light, double scale = 1}) async {
      tester.view
        ..physicalSize = const Size(360, 740)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      useArabic = arabic;
      addTearDown(() => useArabic = false);
      await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(_Unlocked.new)],
        child: MaterialApp(
          theme: mintTheme(brightness),
          builder: (_, child) => Directionality(textDirection: arabic ? TextDirection.rtl : TextDirection.ltr, child: child!),
          home: Consumer(builder: (_, ref, _) {
            ref.watch(accountsProvider);
            ref.watch(categoriesProvider);
            return ref.watch(settingsReadyProvider).hasValue && ref.watch(accountsProvider).hasValue
                ? const Scaffold(body: QuickEntrySheet())
                : const SizedBox();
          }),
        ),
      ));
      await settle(tester);
    }

    Future<void> shoot(WidgetTester tester) async {
      final button = find.byTooltip('Fill in from a receipt photo'.tr());
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester);
      await tester.tap(find.text('Take a photo'.tr()).last);
      await settle(tester);
    }

    String field(WidgetTester tester, String label) =>
        tester.widget<TextField>(find.widgetWithText(TextField, label.tr())).controller!.text;

    testWidgets('a photo fills in the form, and is saved by hand with the transaction', (tester) async {
      await start(tester);
      await shoot(tester);
      expect(sent, [1, 2, 3]); // The photo as taken, not the shrunk one.
      expect(file.existsSync(), isFalse);
      expect(find.textContaining('Check the amount before you save.'), findsOneWidget);
      expect(field(tester, 'Amount'), '157.50');
      expect(field(tester, 'Title or merchant'), 'El Ezaby Pharmacy');
      expect(await tester.runAsync(() => db.select(db.transactions).get()), isEmpty);

      await tester.tap(find.text('Save'));
      await settle(tester);
      await tester.runAsync(() async {
        final t = await db.select(db.transactions).getSingle();
        expect((t.amount, t.title), (15750, 'El Ezaby Pharmacy'));
        final category = await (db.select(db.categories)..where((c) => c.id.equals(t.categoryId!))).getSingle();
        expect(category.icon, 'pharmacy');
        expect(await db.ledgerDao.photo(t.id), _png);
        expect(t.workspaceId, ws);
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('what was typed stays, also while the photo is being read', (tester) async {
      final wait = Completer<Object?>();
      final said = answer;
      answer = wait;
      await start(tester);
      await shoot(tester);
      expect(find.text('Reading the receipt on your phone…'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '99');
      wait.complete(said);
      await settle(tester);
      expect(field(tester, 'Amount'), '99');
      expect(field(tester, 'Title or merchant'), 'El Ezaby Pharmacy');
      expect(find.textContaining('157.5'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a second photo replaces only what the first one filled in', (tester) async {
      await start(tester);
      await shoot(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Title or merchant'), 'Vitamins');
      await tester.runAsync(() => file.writeAsBytes([4]));
      answer = ['Kazyon\nTotal 60.00', ''];
      await shoot(tester);
      expect(field(tester, 'Amount'), '60');
      expect(field(tester, 'Title or merchant'), 'Vitamins');
      // One without a readable total does not keep the amount of the one before.
      await tester.runAsync(() => file.writeAsBytes([5]));
      answer = ['Kazyon', ''];
      await shoot(tester);
      expect(field(tester, 'Amount'), '');
      expect(field(tester, 'Title or merchant'), 'Vitamins');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nothing found, or a photo that cannot be read, keeps the photo', (tester) async {
      answer = ['', ''];
      await start(tester);
      await shoot(tester);
      expect(find.textContaining('Nothing could be read'), findsOneWidget);
      expect(field(tester, 'Amount'), '');

      await tester.ensureVisible(find.text('More options'));
      await tester.tap(find.text('More options'));
      await settle(tester);
      answer = null;
      await tester.ensureVisible(find.text('Read the receipt'));
      await tester.tap(find.text('Read the receipt'));
      await settle(tester);
      expect(find.text('This photo could not be read. Type the amount yourself.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.text('Change photo'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Arabic, dark, small and with large text', (tester) async {
      await start(tester, arabic: true, brightness: Brightness.dark, scale: 2);
      await shoot(tester);
      expect(find.textContaining('راجع المبلغ قبل الحفظ.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
