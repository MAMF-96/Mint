/// The whole app on a real Android system: its own database, key store, network and OCR.
/// Run by tool/emulator_test.sh. Needs a phone or emulator with nothing of value in Mint.
library;

import 'dart:io';
import 'dart:ui' show ImageByteFormat, PictureRecorder;

import 'package:drift/drift.dart' show TableOrViewStatements;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/models/brands.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/main.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/services/backup/backup_service.dart';
import 'package:mint/services/backup/sealed.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/screens/home_shell.dart';
import 'package:mint/services/receipt_reader.dart';

import '../test/screens_test.dart' show seedSample;

/// What opens a window of Android, which no test here can close, or deletes the sample.
const _outside = [
  'Read bank SMS', 'Read payment notifications', 'Notification access in Android', 'Tell me when a bank SMS arrives', //
  'Fingerprint or face', 'Check for updates', 'Export full backup', 'Automatic backup', 'Restore backup', 'Export transactions',
  'Import transactions', 'Camera', 'Gallery', 'Due date reminders', 'Weekly summary', 'Budget alerts',
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  Future<void> settle(WidgetTester tester) async {
    // The database and Android answer in real time.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 50), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 20));
  }

  Future<void> launch(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ProviderScope(key: UniqueKey(), child: const MintApp()));
    container = ProviderScope.containerOf(tester.element(find.byType(MintApp)));
    for (var i = 0; i < 100 && container.read(workspaceProvider) == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f.last);
    await settle(tester);
    await tester.tap(f.last);
    await settle(tester);
  }

  testWidgets('first run: the cash question, an expense, and both are there after a restart', (tester) async {
    await launch(tester);
    useArabic = false;
    await container.read(dbProvider).settingsDao.put('language', 'en');
    await settle(tester);
    await tap(tester, find.text('How much cash do you have now?'));
    await tester.enterText(find.byType(TextField).last, '1000');
    await tap(tester, find.text('Save'));
    expect(find.textContaining('EGP 1,000'), findsWidgets);
    await tap(tester, find.byTooltip('Add transaction'));
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '85');
    await tap(tester, find.text('Save'));
    expect(find.textContaining('EGP 915'), findsWidgets);
    await launch(tester);
    expect(find.textContaining('EGP 915'), findsWidgets);
  });

  testWidgets('prices come from the internet', (tester) async {
    await launch(tester);
    await container.read(onlinePricesProvider).refresh(DateTime.now(), force: true);
    final s = AppSettings(await container.read(dbProvider).settingsDao.readSettings());
    expect(s.prices!.rate('USD', 'EGP'), inInclusiveRange(10, 1000));
    expect(s.goldPrice, inInclusiveRange(100000, 100000000));
  });

  testWidgets('a logo is found on the internet', (tester) async {
    await launch(tester);
    final logos = container.read(logoServiceProvider);
    for (final words in ['Toyota', 'Allianz', 'بنك مصر', 'Misr Insurance']) {
      final found = await logos.find(words);
      debugPrint('Logos for $words: ${[for (final f in found) '${f.name} (${f.image.length})']}');
      if (words == 'Toyota') {
        expect(found, isNotEmpty);
        await logos.keep(words, found.first.image);
      }
    }
    await tester.pumpAndSettle();
    expect(ownLogos.value.keys, contains('toyota'));
  });

  testWidgets('a receipt photo is read on the phone', (tester) async {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    final painter = TextPainter(
        textDirection: TextDirection.ltr,
        text: const TextSpan(
            text: 'CARREFOUR\nMilk        84.00\nBread       36.50\nTOTAL      120.50\nCash       200.00\nChange      79.50',
            style: TextStyle(color: Color(0xFF000000), fontSize: 44, height: 1.6, fontFamily: 'monospace')))
      ..layout()
      ..paint(canvas, const Offset(60, 60));
    final image = await recorder.endRecording().toImage(painter.width.ceil() + 120, painter.height.ceil() + 120);
    final png = await image.toByteData(format: ImageByteFormat.png);
    final watch = Stopwatch()..start();
    final receipt = await readReceipt(png!.buffer.asUint8List(), 'EGP');
    debugPrint('The receipt took ${watch.elapsedMilliseconds} ms: $receipt');
    expect(receipt.amount, 12050);
  });

  testWidgets('a backup file with a password comes back as it was', (tester) async {
    await launch(tester);
    final db = container.read(dbProvider);
    await seedSample(db);
    await settle(tester);
    final backup = BackupService(db), before = await db.select(db.transactions).get();
    final dir = await Directory.systemTemp.createTemp('mint');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/backup');
    await backup.exportTo(file);
    await Sealed.sealFile(file, 'a long password');
    expect(await file.readAsString(), isNot(contains('Carrefour')));
    await (db.delete(db.transactions)).go();
    await backup.restoreJson(await Sealed.parse(await file.readAsString()).open('a long password'));
    expect((await db.select(db.transactions).get()).map((t) => t.toJson()).toList(), before.map((t) => t.toJson()).toList());
  });

  for (final (arabic, theme) in [(false, 'light'), (true, 'dark')]) {
    testWidgets('everything on every page opens and closes (${arabic ? 'Arabic' : 'English'}, $theme)', (tester) async {
      await launch(tester);
      final dao = container.read(dbProvider).settingsDao;
      await dao.put('language', arabic ? 'ar' : 'en');
      await dao.put('themeMode', theme);
      await settle(tester);
      final outside = {for (final t in _outside) t.tr()};

      Future<void> closeAll() async {
        for (var i = 0; i < 10; i++) {
          final navigator = navigatorKey.currentState!;
          if (!navigator.canPop()) break;
          navigator.pop();
          await settle(tester);
        }
      }

      // Taps the rows and cards of the page on screen, one after the other.
      var opened = 0;
      Future<void> tapAll(Future<void> Function() open) async {
        await open();
        final rows = find.byWidgetPredicate((w) => w is ListTile && w.onTap != null && w is! SwitchListTile);
        final names = <String>{};
        final position = tester.state<ScrollableState>(find.byType(Scrollable).hitTestable().first).position;
        while (true) {
          for (final e in rows.evaluate()) {
            final title = (e.widget as ListTile).title;
            if (title is Text && title.data != null) names.add(title.data!);
          }
          if (position.pixels >= position.maxScrollExtent) break;
          position.jumpTo((position.pixels + 300).clamp(0, position.maxScrollExtent));
          await settle(tester);
        }
        for (final name in names.difference(outside)) {
          await closeAll();
          await open();
          final row = find.text(name);
          for (var i = 0; i < 30 && row.evaluate().isEmpty; i++) {
            await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -250));
            await settle(tester);
          }
          if (row.evaluate().isEmpty) continue;
          await tap(tester, row.first);
          expect(tester.takeException(), isNull, reason: name);
          opened++;
        }
        await closeAll();
      }

      for (final tab in ['Home', 'Plan', 'Insights', 'Wealth']) {
        Future<void> openTab() async => tap(tester, find.descendant(of: find.byType(MintNavBar), matching: find.text(tab.tr())));
        await openTab();
        final views = find.byWidgetPredicate((w) => w is PillTabs<int>).evaluate().isEmpty || tab == 'Home'
            ? <int?>[null]
            : tester.widget<PillTabs<int>>(find.byWidgetPredicate((w) => w is PillTabs<int>).first).items.keys.toList();
        for (final view in views) {
          await tapAll(() async {
            await openTab();
            if (view != null) container.read(tabViewProvider(tab).notifier).show(view);
            await settle(tester);
          });
        }
      }
      Future<void> openSettings() async {
        await closeAll();
        await tap(tester, find.descendant(of: find.byType(MintNavBar), matching: find.text('Home'.tr())));
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
        await settle(tester);
        await tap(tester, find.byIcon(Icons.settings_outlined));
      }

      await tapAll(openSettings);
      for (final page in ['Look & language', 'Money & categories', 'Security', 'Bank messages', 'Alerts', 'Backup & restore', 'About & updates']) {
        await tapAll(() async {
          await openSettings();
          await tap(tester, find.text(page.tr()));
        });
      }
      expect(opened, greaterThan(60));
    }, timeout: const Timeout(Duration(minutes: 20)));
  }

  testWidgets('the PIN locks the app after a restart', (tester) async {
    await launch(tester);
    await container.read(dbProvider).settingsDao.put('language', 'en');
    await settle(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
    await settle(tester);
    await tap(tester, find.byIcon(Icons.settings_outlined));
    await tap(tester, find.text('Security'));
    await tap(tester, find.text('PIN lock'));
    await tap(tester, find.text('Continue'));
    await tester.enterText(find.widgetWithText(TextField, 'New PIN (4 to 12 digits)'), '2468');
    await tester.enterText(find.widgetWithText(TextField, 'New PIN again'), '2468');
    await tap(tester, find.text('Save PIN'));
    // Scrambling the PIN is slow on purpose; the sheet closes once it is stored.
    for (var i = 0; i < 300 && !container.read(lockProvider).hasPin; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester);
    expect(find.text('Save PIN'), findsNothing);
    await launch(tester);
    expect(find.text('Unlock'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'PIN'), '1111');
    await tap(tester, find.text('Unlock'));
    for (var i = 0; i < 300 && find.text('Wrong PIN. Try again.').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Wrong PIN. Try again.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'PIN'), '2468');
    await tap(tester, find.text('Unlock'));
    for (var i = 0; i < 300 && find.text('Unlock').evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Unlock'), findsNothing);
    // The random taps that follow need an open app.
    await container.read(authProvider).removePin();
  });

  testWidgets('everything can be deleted to start again', (tester) async {
    await launch(tester);
    expect(await container.read(dbProvider).transactions.count().getSingle(), greaterThan(0));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
    await settle(tester);
    await tap(tester, find.byIcon(Icons.settings_outlined));
    await tap(tester, find.text('Backup & restore'));
    await tap(tester, find.text('Delete everything and start again'));
    await tap(tester, find.text('I understand'));
    await tap(tester, find.text('Delete everything'));
    for (var i = 0; i < 100 && find.text('Start again?').evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester);
    expect(find.text('How much cash do you have now?'), findsOneWidget);
    expect(await container.read(dbProvider).transactions.count().getSingle(), 0);
    await launch(tester);
    expect(find.text('How much cash do you have now?'), findsOneWidget);
  });
}
