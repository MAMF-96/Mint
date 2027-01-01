import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide Column, isNull;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/asset_page.dart';
import 'package:mint/screens/asset_sheets.dart';
import 'package:mint/screens/property_progress.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/widgets/charts.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

void main() {
  late MintDatabase db;
  late int ws;
  late PlanningRepository planning;
  late Account cash;
  setUp(() async {
    ws = await (db = await openTestDb()).ws();
    planning = PlanningRepository(db, LedgerRepository(db));
    cash = await db.cash(ws);
  });
  tearDown(() => db.close());

  Future<Asset> now(int id) => (db.select(db.assets)..where((a) => a.id.equals(id))).getSingle();
  Future<List<AssetPoint>> all() => db.planningDao.watchAssetPoints().first;

  /// Day, held, price, units and total of each point.
  Future<List<(DateTime, double, int, double, int)>> points() async =>
      [for (final p in await all()) (dayOf(p.date), p.quantity, p.unitPrice, p.units, p.total)];
  AssetsCompanion row(AssetKind kind, double quantity, int price, {int cost = 0, String name = 'Thing'}) => AssetsCompanion.insert(
      workspaceId: ws, name: name, kind: kind, quantity: quantity, unitPrice: price, cost: Value(cost), currency: 'EGP');
  Future<void> trade(int id, bool buying, double units, int total, DateTime date) async =>
      planning.tradeAsset(await now(id), buying: buying, units: units, total: total, date: date, rates: egp);
  AssetsCompanion certificate(DateTime start, DateTime end, {int? into}) => row(AssetKind.certificate, 1, 10000000, cost: 10000000)
      .copyWith(rate: const Value(24), payout: const Value(Frequency.monthly), start: Value(start), maturity: Value(end), accountId: Value(into));

  final jan = DateTime(2026, 1, 10), feb = DateTime(2026, 2, 10), mar = DateTime(2026, 3, 10), apr = DateTime(2026, 4, 10);

  group('points', () {
    test('adding, editing by hand, prices and nothing changed', () async {
      final id = await planning.saveAsset(row(AssetKind.gold, 10, 5000, cost: 40000), now: jan);
      Future<void> edit(DateTime at, AssetsCompanion Function(AssetsCompanion) change) async =>
          planning.saveAsset(change((await now(id)).toCompanion(false)), paidOn: jan, now: at);
      await edit(feb, (r) => r.copyWith(name: const Value('Ring')));
      expect(await points(), [(jan, 10, 5000, 10, 40000)], reason: 'nothing changed');
      await edit(feb, (r) => r.copyWith(cost: const Value(45000)));
      expect(await points(), [(jan, 10, 5000, 10, 45000)], reason: 'the cost was corrected');
      await edit(feb, (r) => r.copyWith(quantity: const Value(12)));
      await planning.updatePrices({id: 6000}, now: mar);
      await planning.updatePrices({id: 6000}, now: apr);
      expect(await points(), [(jan, 12, 5000, 12, 45000), (mar, 12, 6000, 0, 0)], reason: 'the quantity was corrected');
      expect(AppSettings(await db.settingsDao.readSettings()).pricedAt(id), apr, reason: 'the same price was confirmed');
    });

    test('an earlier purchase takes its place and changes what comes after', () async {
      final id = await planning.saveAsset(row(AssetKind.gold, 10, 5000, cost: 40000), now: jan);
      await planning.updatePrices({id: 6000}, now: mar);
      await trade(id, true, 5, 26000, feb);
      await trade(id, false, 3, 18000, DateTime(2026, 3, 10, 9));
      expect(await points(),
          [(jan, 10, 5000, 10, 40000), (feb, 15, 5000, 5, 26000), (mar, 15, 6000, 0, 0), (mar, 12, 6000, -3, 18000)]);
      await trade(id, false, 12, 70000, apr);
      expect((await points()).last, (apr, 0, 6000, -12, 70000));
      final line = valueLine(await now(id), await all(), DateTime(2026, 6, 1));
      expect((line.first, line.last), ((jan, 50000), (apr, 0)));
    });

    test('a purchase before Mint knew the thing, and one paid on an earlier day', () async {
      final id = await planning.saveAsset(row(AssetKind.gold, 10, 5000), now: mar);
      await trade(id, true, 2, 8000, jan);
      expect(await points(), [(jan, 2, 4000, 2, 8000), (mar, 12, 5000, 10, 0)]);
      await planning.saveAsset(row(AssetKind.investment, 10, 700, cost: 5000), paidFrom: cash, paidOn: feb, rates: egp, now: apr);
      expect((await points()).where((p) => p.$3 < 1000), [(feb, 10, 500, 10, 5000), (apr, 10, 700, 0, 0)]);
    });

    test('a certificate from start to its money back, and an account that becomes a flat', () async {
      final id = await planning.saveAsset(certificate(jan, apr, into: cash.id), paidOn: jan, rates: egp, now: feb);
      await planning.postDue(DateTime(2026, 5, 1), egp);
      expect(await points(), [(jan, 1, 10000000, 1, 10000000), (apr, 0, 10000000, -1, 10000000)]);
      final flat = await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws, name: 'Flat', type: AccountType.bank, currency: 'EGP', openingBalance: const Value(500)));
      await planning.accountToAsset(await db.ledgerDao.account(flat), AssetKind.property, now: DateTime(2026, 5, 2));
      expect((await points()).last, (DateTime(2026, 5, 2), 1, 500, 1, 0));
      expect((await now(id)).quantity, 0);
    });

    test('a backup from before points comes back without any and starts from the next change', () async {
      final id = await planning.saveAsset(row(AssetKind.gold, 10, 5000), now: jan);
      final backup = BackupService(db), json = jsonDecode(await backup.exportJson()) as Map<String, dynamic>;
      json['schemaVersion'] = 4;
      (json['tables'] as Map).remove('asset_points');
      await backup.restoreJson(jsonEncode(json));
      expect(await points(), isEmpty);
      expect(valueLine(await now(id), await all(), apr), isEmpty);
      await trade(id, true, 5, 25000, feb);
      expect(await points(), [(feb, 15, 5000, 5, 25000)]);
    });
  });

  test('certificate interest', () async {
    final id = await planning.saveAsset(certificate(jan, DateTime(2027, 1, 10), into: cash.id), paidOn: jan, rates: egp, now: jan);
    await planning.postDue(DateTime(2026, 3, 20), egp);
    final paid = (each: 200000, past: 2, all: 12, next: apr);
    expect(certificateInterest(await now(id), DateTime(2026, 3, 20)), paid);
    final own = await planning.saveAsset(certificate(jan, DateTime(2027, 1, 10)), paidOn: jan, rates: egp, now: jan);
    expect(certificateInterest(await now(own), DateTime(2026, 3, 20)), paid);
    await trade(own, false, 1, 9000000, DateTime(2026, 4, 20));
    expect(certificateInterest(await now(own), DateTime(2026, 9, 1), ended: DateTime(2026, 4, 20)), (each: 200000, past: 3, all: 12, next: null));
  });

  test('when a value is out of date', () async {
    final today = DateTime(2026, 12, 1);
    for (final kind in AssetKind.values) {
      final id = await planning.saveAsset(row(kind, 1, 100), now: today);
      final a = await now(id);
      final limit = switch (kind) {
        AssetKind.gold || AssetKind.silver || AssetKind.investment => 30,
        AssetKind.certificate => null,
        _ => 180,
      };
      bool stale(int days, {bool known = true}) {
        final at = today.subtract(Duration(days: days));
        return isStale(a, AppSettings({if (known) 'priced.$id': at.toIso8601String()}),
            [if (!known) AssetPoint(id: 1, assetId: id, date: at, quantity: 1, unitPrice: 100, units: 0, total: 0)], today);
      }

      expect((stale(limit ?? 900), stale((limit ?? 900) + 1), stale((limit ?? 900) + 1, known: false)),
          (false, limit != null, limit != null), reason: kind.name);
      expect(isStale(a, AppSettings({}), const [], today), isFalse, reason: 'unknown');
      expect(isStale(a.copyWith(quantity: 0), AppSettings({'priced.$id': '2020-01-01'}), const [], today), isFalse, reason: 'sold');
    }
  });

  group('screens', () {
    setUpAll(() async {
      final font = FontLoader('Readex Pro');
      for (final w in ['400Regular', '600SemiBold', '700Bold']) {
        font.addFont(File('assets/fonts/ReadexPro_$w.ttf').readAsBytes().then(ByteData.sublistView));
      }
      await font.load();
    });
    tearDown(() => useArabic = false);

    final today = dayOf(DateTime.now());
    DateTime ago(int days) => DateTime(today.year, today.month, today.day - days);

    /// Opens [a] as the tile does, or shows the reminder.
    Future<void> open(WidgetTester tester, Asset? a, {double scale = 1}) async {
      tester.view
        ..physicalSize = const Size(360, 700)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: mintTheme(Brightness.light),
          builder: (_, child) => Directionality(textDirection: useArabic ? TextDirection.rtl : TextDirection.ltr, child: child!),
          home: Consumer(builder: (context, ref, _) {
            ref.watch(accountsProvider);
            ref.watch(assetsProvider);
            ref.watch(settingsProvider);
            return Scaffold(
                body: Column(children: [
              const StaleValues(),
              if (a != null) TextButton(onPressed: () => openAsset(context, ref, a), child: const Text('open')),
            ]));
          }),
        ),
      ));
      await tester.pumpAndSettle();
      if (a == null) return;
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }

    testWidgets('a car takes the average yearly change and moves every day', (tester) async {
      late Asset car, gold;
      await tester.runAsync(() async {
        car = await now(await db.into(db.assets).insert(row(AssetKind.vehicle, 1, 10000000)));
        gold = await now(await db.into(db.assets).insert(row(AssetKind.gold, 1, 7000).copyWith(rate: const Value(5), start: Value(ago(9)))));
      });
      await open(tester, car);
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Use the average'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Use the average'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await close(tester);
      await tester.runAsync(() async {
        car = await now(car.id);
        expect((car.rate, car.start, car.unitPrice), (-10, today, 10000000));
        final planning = PlanningRepository(db, LedgerRepository(db));
        Future<int> points() async => (await (db.select(db.assetPoints)..where((p) => p.assetId.equals(car.id))).get()).length;
        final had = await points();
        await planning.growAssets(today.add(const Duration(hours: 9)));
        expect(((await now(car.id)).unitPrice, await points()), (10000000, had), reason: 'the same day');
        final year = DateTime(today.year, today.month, today.day + 365, 9);
        await planning.growAssets(year);
        await planning.growAssets(year);
        expect(((await now(car.id)).unitPrice, await points()), (9000000, had + 365));
        // A value typed in is where it goes on from.
        await planning.updatePrices({car.id: 12000000}, now: DateTime(year.year, year.month, year.day + 10));
        await planning.growAssets(DateTime(year.year, year.month, year.day + 375));
        expect((await now(car.id)).unitPrice, 10800000);
        expect((await now(gold.id)).unitPrice, 7000);
      });
    });

    testWidgets('Insights shows how homes and cars moved', (tester) async {
      await tester.runAsync(() async {
        final id = await db.into(db.assets).insert(row(AssetKind.vehicle, 1, 60000));
        for (final (days, price) in [(100, 50000), (10, 60000)]) {
          await db.into(db.assetPoints).insert(AssetPointsCompanion.insert(assetId: id, date: ago(days), quantity: 1, unitPrice: price));
        }
        await db.into(db.assets).insert(row(AssetKind.gold, 1, 7000));
      });
      await tester.pumpWidget(ProviderScope(
          overrides: [dbProvider.overrideWithValue(db)],
          child: MaterialApp(theme: mintTheme(Brightness.light), home: const Scaffold(body: SingleChildScrollView(child: PropertyProgress())))));
      await tester.pumpAndSettle();
      expect(find.text('EGP 600'), findsNWidgets(2), reason: 'the total and the car, without the gold');
      expect(find.text('+EGP 100 (+20.0%)'), findsNWidgets(2));
      await tester.tap(find.text('All time'));
      await tester.pumpAndSettle();
      expect(find.text('+EGP 100 (+20.0%)'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });

    /// Every text on the way to the end of the page.
    Future<Set<String>> read(WidgetTester tester) async {
      final seen = <String>{};
      for (var i = 0; i < 16; i++) {
        final folded = find.byType(ExpansionTile);
        if (folded.evaluate().isNotEmpty && find.byIcon(Icons.expand_more).hitTestable().evaluate().isNotEmpty && !seen.contains('opened')) {
          await tester.tap(folded);
          await tester.pumpAndSettle();
          seen.add('opened');
        }
        for (final e in find.byType(RichText).evaluate()) {
          seen.add((e.widget as RichText).text.toPlainText());
        }
        await tester.drag(find.byType(ListView), const Offset(0, -250));
        await tester.pumpAndSettle();
      }
      return seen;
    }

    Future<Asset> gold() async {
      final id = await planning.saveAsset(row(AssetKind.gold, 10, 500000, cost: 4000000, name: 'Ring'), now: ago(40));
      await trade(id, true, 10, 5000000, ago(30));
      await planning.updatePrices({id: 600000}, now: ago(20));
      await trade(id, false, 5, 3000000, ago(10));
      return now(id);
    }

    testWidgets('gold with two purchases and a sale', (tester) async {
      late Asset ring;
      await tester.runAsync(() async => ring = await gold());
      await open(tester, ring);
      final seen = await read(tester);
      expect(seen, containsAll([
        'EGP 90,000', '15 grams · +EGP 22,500 (+33%) since bought', 'EGP 6,000', 'EGP 4,500', '+EGP 22,500', //
        'EGP 67,500 paid, EGP 90,000 now', 'Sold', 'EGP 30,000', 'Bought', 'EGP 50,000', 'Started with', 'EGP 40,000', '1 update', 'New price',
      ]));
      expect(seen, contains(matches(r"^.+ · 10 grams · \+EGP 20,000 at today's price$")));
      final line = valueLine(ring, await tester.runAsync(all) ?? const [], today);
      expect((line.length, line.first.$2, line.last), (41, 5000000, (today, 9000000)));
      expect([for (final d in [9, 10, 20, 30]) line[d].$2], [5000000, 10000000, 12000000, 9000000]);
      await close(tester);
    });

    testWidgets('one thing: what was paid, a new value, selling and deleting', (tester) async {
      late Asset car;
      await tester.runAsync(() async =>
          car = await now(await planning.saveAsset(row(AssetKind.vehicle, 1, 80000000, cost: 100000000, name: 'Car'), now: ago(200))));
      await open(tester, car);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Update prices'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Worth today'), '700000');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('EGP 700,000'), findsOneWidget);
      expect(find.text('EGP 1,000,000'), findsOneWidget);
      expect(find.text('What it lost since'), findsOneWidget);
      expect(find.text('Record that you sold it'), findsOneWidget);
      await tester.scrollUntilVisible(find.byType(BalanceLine), 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.byType(AssetPage), findsNothing);
      expect(find.text('open'), findsOneWidget, reason: 'the page below is still there');
      await close(tester);
    });

    testWidgets('a certificate, and one that ended opens its sheet', (tester) async {
      late Asset open1, ended;
      await tester.runAsync(() async {
        open1 = await now(await planning.saveAsset(certificate(ago(70), DateTime(today.year + 1, today.month), into: cash.id), paidOn: ago(70), rates: egp, now: ago(70)));
        ended = await now(await planning.saveAsset(certificate(ago(70), ago(1)), paidOn: ago(70), rates: egp, now: ago(70)));
        await planning.postDue(DateTime.now(), egp);
      });
      await open(tester, open1);
      expect(await read(tester), containsAll([
        'Interest each time', 'EGP 2,000', 'Interest paid so far', 'EGP 4,000', 'All interest until it ends', 'Next interest', 'Maturity date', //
        'Cash', 'Started with', 'End it and get the money back',
      ]));
      expect(find.text('Value over time'), findsNothing);
      await close(tester);
      await open(tester, ended);
      expect(find.byType(TradeSheet), findsOneWidget);
      await close(tester);
    });

    testWidgets('something from an older version says nothing it does not know', (tester) async {
      late Asset old;
      await tester.runAsync(() async => old = await now(await db.into(db.assets).insert(row(AssetKind.property, 1, 5000))));
      await open(tester, old);
      final seen = await read(tester);
      expect(seen, containsAll([
        'Add what you paid for it in Edit to see what it gained or lost.', 'The line starts when you update the price on another day.',
      ]));
      expect(seen, isNot(contains('Purchases and sales')));
      expect(seen.where((t) => t.contains('since')), isEmpty);
      await close(tester);
    });

    testWidgets('the reminder opens every value and goes away', (tester) async {
      await tester.runAsync(() async {
        await planning.saveAsset(row(AssetKind.property, 1, 5000, name: 'Home'), now: ago(181));
        await planning.saveAsset(row(AssetKind.gold, 5, 5000, name: 'Ring'), now: ago(31));
        await planning.saveAsset(row(AssetKind.vehicle, 1, 5000, name: 'Car'), now: ago(170));
      });
      await open(tester, null);
      await tester.tap(find.text('The value of 2 things you own is out of date'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Ring')).dy, lessThan(tester.getTopLeft(find.text('Home')).dy));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(Notice), findsNothing);
      await close(tester);
    });

    for (final arabic in [false, true]) {
      testWidgets('large text in ${arabic ? 'Arabic' : 'English'}', (tester) async {
        final things = <Asset>[];
        await tester.runAsync(() async {
          things.add(await gold());
          things.add(await now(await planning.saveAsset(row(AssetKind.property, 1, 987654321000, cost: 123456789000), paidOn: ago(300), now: ago(200))));
          things.add(await now(await planning.saveAsset(
              certificate(ago(70), DateTime(today.year + 1, today.month), into: cash.id), paidOn: ago(70), rates: egp, now: ago(70))));
        });
        useArabic = arabic;
        for (final a in things) {
          await open(tester, a, scale: 2);
          expect(tester.takeException(), isNull);
          final seen = await read(tester)..remove('opened');
          if (arabic) {
            final english = RegExp(r"[A-Za-z']{2,}[ ,.:&-]+[A-Za-z']{2,}");
            expect([for (final t in seen) if (english.hasMatch(t) || t.contains(RegExp(r'\{\w+\}|\|'))) t], isEmpty);
          }
          await close(tester);
        }
        await open(tester, null, scale: 2);
        expect(find.byType(Notice), findsOneWidget);
        await close(tester);
      });
    }
  });
}
