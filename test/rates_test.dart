import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/prices.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/asset_sheets.dart';
import 'package:mint/screens/settings_screen.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/services/price_service.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

/// Gold is USD 100 a gram and silver USD 1, before [change].
String file({String date = '2026-12-28', Map<String, Object?> change = const {}}) => jsonEncode({
      'date': date,
      'usd': {
        'usd': 1, 'egp': 50, 'sar': 4, 'eur': 0.8, 'kwd': 0.25, 'jpy': 160, 'try': 40, 'xaf': 600, //
        'xau': 1 / 3110.34768, 'xag': 1 / 31.1034768, 'shib': 200000.5, ...change,
      },
    });

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('mint/prices');
  late MintDatabase db;
  late PlanningRepository planning;
  late PriceService service;
  late int ws;
  String? answer;
  late List<MethodCall> calls;
  final day = DateTime(2026, 12, 28, 9);

  setUp(() async {
    db = await openTestDb();
    planning = PlanningRepository(db, LedgerRepository(db));
    service = PriceService(db, planning);
    ws = await db.ws();
    answer = file();
    calls = [];
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return answer ?? (throw PlatformException(code: 'prices_failed'));
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    useArabic = false;
    await db.close();
  });

  Future<AppSettings> settings() async => AppSettings(await db.settingsDao.readSettings());
  Future<Map<String, double>> rates() => db.settingsDao.watchRates().first;
  Future<int> asset(AssetKind kind, {String name = 'Ring', int? karat, int price = 1, String currency = 'EGP', bool automatic = true}) =>
      planning.saveAsset(
          AssetsCompanion.insert(
              workspaceId: ws, name: name, kind: kind, quantity: 2, unitPrice: price, currency: currency),
          karat: karat, automatic: automatic, now: day.subtract(const Duration(days: 40)));
  Future<int> priceOf(int id) async => (await (db.select(db.assets)..where((a) => a.id.equals(id))).getSingle()).unitPrice;
  Future<List<AssetPoint>> points(int id) => (db.select(db.assetPoints)..where((p) => p.assetId.equals(id))).get();

  group('parser', () {
    test('any currency in any other, and a gram of metal', () {
      final p = Prices.parse(file())!;
      expect((p.date, p.rate('USD', 'EGP'), p.rate('EUR', 'EGP'), p.rate('EGP', 'KWD'), p.rate('SAR', 'JPY')),
          (DateTime(2026, 12, 28), 50, 62.5, 0.005, 40));
      expect((p.rate('XYZ', 'EGP'), p.rate('USD', 'XYZ'), p.gold24('XYZ')), (null, null, null));
      // Minor units: piastres, thousandths of a dinar, and whole yen.
      expect((p.gold24('EGP'), p.gold24('KWD'), p.gold24('JPY')), (500000, 25000, 16000));
      expect(p.gram(AssetKind.gold, 'EGP', karat: 21), 437500);
      expect(p.gram(AssetKind.gold, 'EGP'), isNull);
      expect(p.gram(AssetKind.silver, 'EGP'), 5000);
      expect([for (final n in ['خاتم ٩٢٥', '800 tray', '999 bar', 'Bar']) p.gram(AssetKind.silver, 'EGP', name: n)],
          [null, null, 5000, 5000]);
      expect(p.gram(AssetKind.investment, 'EGP'), isNull);
    });

    test('what is not prices is refused, and bad numbers are left out', () {
      for (final bad in [null, '', '<html>', '[]', '{}', '{"date":"x","usd":{"usd":1}}', '{"date":"2026-12-28","usd":[1]}',
        '{"date":"2026-12-28","usd":{"egp":50}}', '{"date":"2026-12-28","usd":{"usd":2}}']) {
        expect(Prices.parse(bad), isNull, reason: '$bad');
      }
      final p = Prices.parse('{"date":"2026-12-28","usd":{"usd":1,"egp":0,"sar":-4,"eur":"1","kwd":1e999,"jpy":null,"aed":3}}')!;
      expect([for (final c in ['EGP', 'SAR', 'EUR', 'KWD', 'JPY', 'AED']) p.rate('USD', c)], [null, null, null, null, null, 3]);
    });

    test('a price left out, or an older file, does not get around that', () {
      final first = Prices.parse(file())!;
      final without = Prices.parse('{"date":"2026-12-29","usd":{"usd":1}}', last: first)!;
      expect(without.rate('USD', 'EGP'), 50);
      expect(Prices.parse(file(date: '2026-12-30', change: {'egp': 5000}), last: without)!.rate('USD', 'EGP'), 50);
      final jump = Prices.parse(file(date: '2026-12-29', change: {'egp': 80}), last: first)!;
      expect(Prices.parse(file(date: '2026-12-01', change: {'egp': 80}), last: jump)!.rate('USD', 'EGP'), 50);
    });

    test('a big jump waits until the next day agrees', () {
      final first = Prices.parse(file())!;
      final jump = Prices.parse(file(date: '2026-12-29', change: {'egp': 80, 'sar': 5}), last: first)!;
      expect((jump.rate('USD', 'EGP'), jump.rate('USD', 'SAR')), (50, 5));
      final kept = Prices.parse(jump.encode())!;
      expect(Prices.parse(file(date: '2026-12-29', change: {'egp': 80}), last: kept)!.rate('USD', 'EGP'), 50);
      expect(Prices.parse(file(date: '2026-12-30', change: {'egp': 82}), last: kept)!.rate('USD', 'EGP'), 82);
      expect(Prices.parse(file(date: '2026-12-30'), last: kept)!.rate('USD', 'EGP'), 50);
    });
  });

  group('what is updated', () {
    test('rates, gold and assets, but not what the user typed', () async {
      await db.settingsDao.setRate('USD', 30); // From before Mint kept track.
      await db.settingsDao.setRate('EUR', 99);
      await db.settingsDao.put('typed.EUR', 'true');
      final chain = await asset(AssetKind.gold, name: '21k chain'), bar = await asset(AssetKind.gold, karat: 24, currency: 'USD');
      final silver = await asset(AssetKind.silver), dollars = await asset(AssetKind.investment, currency: 'XAF');
      final plain = await asset(AssetKind.gold), own = await asset(AssetKind.gold, karat: 18, price: 77, automatic: false);
      await service.refresh(day);
      final r = await rates();
      expect((r['USD'], r['EUR'], r['SAR'], r['XAF'], r['EGP']), (50, 99, 12.5, 0.083333333, null));
      expect([for (final id in [chain, bar, silver, dollars, plain, own]) await priceOf(id)], [437500, 10000, 5000, 1, 1, 77]);
      final s = await settings();
      expect((s.goldPrice, s.pricedAt(chain), s.pricesAt), (500000, day, day));
      expect(calls.single.arguments, isNull, reason: 'Nothing about the user goes out');
    });

    test('a typed gold price stays, and following again brings the rate back', () async {
      await planning.updatePrices(const {}, gold24: 700000, typed: {'gold': true}, now: day);
      await db.settingsDao.setRate('USD', 60);
      await db.settingsDao.put('typed.USD', 'true');
      await service.refresh(day);
      expect(((await settings()).goldPrice, (await rates())['USD']), (700000, 60));
      await service.followRate('USD');
      expect(((await settings()).typed('USD'), (await rates())['USD']), (false, 50));
      expect([isTyped(5, 5, 5), isTyped(5, 5, 6), isTyped(5, 4, 6), isTyped(5, 4, null)], [false, null, true, true]);
    });

    test('one point a day in the history, and none for the same price', () async {
      final id = await asset(AssetKind.silver);
      Future<void> at(int hours, double egp) async {
        answer = file(change: {'egp': egp});
        await service.refresh(day.add(Duration(hours: hours)), force: true);
      }

      await at(0, 50);
      expect([for (final p in await points(id)) p.unitPrice], [1, 5000]);
      await at(3, 50);
      await at(5, 51);
      expect([for (final p in await points(id)) p.unitPrice], [1, 5100]);
      await at(24, 51);
      await at(25, 52);
      expect([for (final p in await points(id)) p.unitPrice], [1, 5100, 5200]);
      expect((await settings()).pricedAt(id), day.add(const Duration(hours: 25)));
    });
  });

  test('asked at most every 12 hours, and never when it is off', () async {
    await service.refresh(day);
    await service.refresh(day.add(const Duration(hours: 11)));
    expect(calls, hasLength(1));
    await service.refresh(day.add(const Duration(hours: 12)));
    await service.refresh(day.subtract(const Duration(days: 1)));
    expect(calls, hasLength(3), reason: 'also after a wrong clock');
    await db.settingsDao.put('onlinePrices', 'false');
    await db.settingsDao.setRate('USD', 1);
    await service.refresh(day.add(const Duration(days: 9)), force: true);
    await service.apply();
    expect((calls.length, (await rates())['USD']), (3, 1));
  });

  test('a failure changes nothing and the next open tries again', () async {
    await service.refresh(day);
    final before = await db.settingsDao.readSettings();
    for (final bad in [null, '<html>']) {
      answer = bad;
      await expectLater(service.refresh(day.add(const Duration(days: 1))),
          throwsA(isA<RuleException>().having((e) => e.message, 'message', contains('connection'))));
    }
    expect(await db.settingsDao.readSettings(), before);
    expect((await rates())['USD'], 50);
  });

  test('changing the main currency', () async {
    await service.refresh(day);
    await db.settingsDao.setRate('USD', 60);
    await db.settingsDao.put('typed.USD', 'true');
    await SettingsRepository(db).changeBaseCurrency(Rates('EGP', await rates()), 'USD');
    await service.apply();
    final s = await settings(), r = await rates();
    // The typed pair stays typed from the other side. The rest and gold are the world's again.
    expect((r['EGP'], r['SAR'], r['USD'], s.goldPrice), (1 / 60, 0.25, null, 10000));
    expect((s.typed('EGP'), s.typed('USD')), (true, false));
    await SettingsRepository(db).changeBaseCurrency(Rates('USD', r), 'EGP');
    await service.apply();
    expect(((await rates())['USD'], (await rates())['SAR'], (await settings()).goldPrice), (60, 12.5, 500000));
  });

  test('a backup never turns it on', () async {
    final backup = await BackupService(db).exportJson();
    await db.settingsDao.put('onlinePrices', 'false');
    await BackupService(db).restoreJson(backup);
    expect((await settings()).onlinePrices, isFalse);
  });

  group('screens', () {
    Future<void> open(WidgetTester tester, Widget page) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
          overrides: [dbProvider.overrideWithValue(db)],
          child: MaterialApp(
              navigatorKey: navigatorKey,
              theme: mintTheme(Brightness.dark),
              builder: (c, child) => MediaQuery(
                  data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.5)),
                  child: Directionality(textDirection: useArabic ? TextDirection.rtl : TextDirection.ltr, child: child!)),
              home: Scaffold(body: Consumer(builder: (_, ref, _) {
                ref.watch(settingsReadyProvider);
                ref.watch(assetsProvider);
                return const SizedBox();
              })))));
      await tester.pumpAndSettle();
      navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: page)));
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }

    testWidgets('the rates: refresh, type one, go back, turn it off', (tester) async {
      await open(tester, const RatesScreen());
      expect(find.text('No prices yet'), findsOneWidget);
      answer = null;
      await tester.tap(find.byTooltip('Get the newest prices'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Check your connection'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      answer = file();
      await tester.tap(find.byTooltip('Get the newest prices'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Prices of 28 Dec'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5)); // The message goes away.
      await tester.pumpAndSettle();
      final list = find.byType(Scrollable).first;
      Future<void> usd() async {
        await tester.scrollUntilVisible(find.text('1 USD'), 100, scrollable: list);
        await tester.pumpAndSettle();
        await tester.tap(find.text('1 USD'));
        await tester.pumpAndSettle();
      }

      await usd();
      expect(find.text('Use the internet price'), findsNothing);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Typed by you'), findsNothing, reason: 'nothing was changed');
      await usd();
      await tester.enterText(find.byType(TextField), '61');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('EGP 61.0'), findsOneWidget);
      expect(find.text('Typed by you'), findsOneWidget);
      await usd();
      await tester.tap(find.text('Use the internet price'));
      await tester.pumpAndSettle();
      expect(find.text('EGP 50.0'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 5000));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Get the newest prices'), findsNothing);
      expect(find.text('From the internet'), findsNothing);
      await close(tester);
    });

    testWidgets('a new ring is filled by its karat, and a typed price is kept', (tester) async {
      await tester.runAsync(() => service.refresh(day));
      await open(tester, const AssetSheet());
      String price() => tester.widget<TextField>(find.widgetWithText(TextField, 'Price today, each')).controller!.text;
      expect(price(), '');
      await tester.tap(find.text('21k'));
      await tester.pumpAndSettle();
      expect(price(), '4375');
      await tester.tap(find.text('18k'));
      await tester.pumpAndSettle();
      expect(price(), '3750');
      await tester.enterText(find.widgetWithText(TextField, 'Quantity (grams)'), '2');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final a = (await tester.runAsync(() => db.select(db.assets).getSingle()))!;
      expect((await tester.runAsync(settings))!.typed('${a.id}'), isFalse);

      navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: PricesSheet())));
      await tester.pumpAndSettle();
      expect(find.textContaining('World price of 28 Dec'), findsOneWidget);
      expect(find.text('Use the internet price'), findsNothing);
      await tester.enterText(find.widgetWithText(TextField, 'Gold, one gram, 24k'), '6000');
      await tester.pumpAndSettle();
      expect(price(), '4500');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final s = (await tester.runAsync(settings))!;
      expect((s.typed('gold'), s.typed('${a.id}'), s.goldPrice), (true, true, 600000));

      navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: PricesSheet())));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Use the internet price'));
      await tester.tap(find.text('Use the internet price'));
      await tester.pumpAndSettle();
      expect(price(), '3750');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final back = (await tester.runAsync(settings))!;
      expect((back.typed('gold'), back.typed('${a.id}'), back.goldPrice), (false, false, 500000));
      await close(tester);
    });

    testWidgets('in Arabic', (tester) async {
      useArabic = true;
      await tester.runAsync(() async {
        await db.settingsDao.put('language', 'ar');
        await service.refresh(day);
      });
      await open(tester, const RatesScreen());
      expect(find.text('الأسعار من الإنترنت'), findsOneWidget);
      // How far down it is depends on today: an older price has its year too.
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.text('من الإنترنت'), findsWidgets);
      await close(tester);
    });
  });
}
