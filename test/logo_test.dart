import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/brands.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/services/logo_service.dart';
import 'package:mint/widgets/logo_field.dart';
import 'package:mint/widgets/theme.dart';

final _dot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('mint/logos');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MintDatabase db;
  setUp(() => db = MintDatabase(NativeDatabase.memory()));
  tearDown(() async {
    ownLogos.value = const {};
    messenger.setMockMethodCallHandler(channel, null);
    await db.close();
  });

  Future<Map<String, Uint8List>> kept() async => readLogos((await db.settingsDao.readSettings())['logos']);

  test('a logo is for every name with its words, and the longest one wins', () {
    const logos = {'gig': 1, 'toyota': 1, 'toyota egypt': 1, 'مصر للتامين': 1};
    expect(ownLogoKey('Toyota Corolla 2020', logos), 'toyota');
    expect(ownLogoKey('TOYOTA Egypt service', logos), 'toyota egypt');
    expect(ownLogoKey('قسط مصر للتأمين', logos), 'مصر للتامين');
    expect(ownLogoKey('Gigabyte', logos), isNull, reason: 'part of another word');
    expect(ownLogoKey('', logos), isNull);
    const own = {'=salary': 1, 'toyota': 1, '=toyota corolla': 1};
    expect(ownLogoKey('Salary', own), '=salary');
    expect(ownLogoKey('Salary of May', own), isNull, reason: 'a guess is for one name only');
    expect(ownLogoKey('Toyota Corolla', own), '=toyota corolla');
  });

  test('a likely logo carries the whole name, and no long number is searched for', () {
    FoundLogo f(String name) => (name: name, image: _dot);
    final found = [f('Climbing Sand'), f('My Toyota'), f('Toyota Racing'), f('Toyota logo')];
    expect(likelyLogo('toyota', found)?.name, 'Toyota logo');
    expect(likelyLogo('toyota', found.take(3).toList())?.name, 'Toyota Racing');
    expect(likelyLogo('toyota', found.take(2).toList())?.name, 'My Toyota');
    expect(likelyLogo('Toy', found), isNull);
    expect(logoWords('Toyota Corolla 2020'), 'Toyota Corolla');
    expect(logoWords('Club 01000000000 ٤٥٦٧'), 'Club');
    expect(logoWords('7 Eleven'), '7 Eleven');
  });

  Future<TextEditingController> open(WidgetTester tester, {bool offer = true}) async {
    final name = TextEditingController();
    addTearDown(name.dispose);
    await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
            theme: mintTheme(Brightness.light),
            home: Scaffold(
                body: Consumer(builder: (_, ref, _) {
              ref.listen(logosProvider, (_, now) => ownLogos.value = readLogos(now));
              return LogoField(name, 'Name', warrantyLook, offer: offer);
            })))));
    await tester.pumpAndSettle();
    return name;
  }

  testWidgets('a logo comes by itself when typing stops, and the bubble shows the others', (tester) async {
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add((call.arguments as Map)['words']);
      return [{'name': 'Sand', 'image': _dot}, {'name': 'Acme Motors', 'image': _dot}];
    });
    await open(tester);
    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> wait() async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    await type('Ac');
    await type('Acme 4455');
    expect(sent, isEmpty);
    await wait();
    expect(sent, ['Acme']);
    expect((await tester.runAsync(kept))!.keys, {'=acme 4455'});
    expect(find.byType(LogoImage), findsOneWidget);

    // All of them, without another search.
    await tester.tap(find.text('Wrong logo?'));
    await tester.pumpAndSettle();
    expect((find.text('Sand').evaluate().length, find.text('Acme Motors').evaluate().length, sent.length), (1, 1, 1));
    await tester.tap(find.text('Sand'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(kept))!.keys, {'acme'});

    // Typing on takes back what only Mint chose. Nothing likely: the bubble asks.
    await tester.runAsync(() => LogoService(db).keep('Acme', null));
    await tester.pumpAndSettle();
    await type('Acme Motors');
    await wait();
    expect((await tester.runAsync(kept))!.keys, {'=acme motors'});
    await type('Zeta');
    await wait();
    expect(await tester.runAsync(kept), isEmpty);
    expect(find.text('Choose a logo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Choose a logo'), findsNothing, reason: 'gone by itself');

    // Known already, or turned off.
    final before = sent.length;
    await type('Netflix');
    await wait();
    await tester.runAsync(() => db.settingsDao.put('findLogos', 'false'));
    await tester.pumpAndSettle();
    await type('Omega');
    await wait();
    expect(sent.length, before);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('no connection is not a message while typing', (tester) async {
    messenger.setMockMethodCallHandler(channel, (_) async => throw PlatformException(code: 'logos_failed'));
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'Acme');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not search'), findsNothing);
    expect(find.text('Find its logo on the internet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  test('it is kept, replaced and removed, and a damaged one is nothing', () async {
    final logos = LogoService(db);
    await logos.keep('Toyota', _dot);
    await logos.keep('GIG', _dot);
    expect((await kept()).keys, {'toyota', 'gig'});
    await logos.keep('Toyota Corolla', null);
    expect((await kept()).keys, {'gig'});
    expect(readLogos('{"a": 3}'), isEmpty);
    expect(readLogos('broken'), isEmpty);
  });

  testWidgets('for a person or a payment nothing is sent before Search is tapped', (tester) async {
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call.arguments);
      return [{'name': 'Toyota Motor', 'image': _dot}];
    });
    final name = TextEditingController(text: 'Toyota Corolla');
    addTearDown(name.dispose);
    await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
            theme: mintTheme(Brightness.light),
            home: Scaffold(
                body: Consumer(builder: (_, ref, _) {
              ref.listen(logosProvider, (_, now) => ownLogos.value = readLogos(now));
              return LogoField(name, 'Name', warrantyLook, offer: false);
            })))));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Find a logo'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.enterText(find.widgetWithText(TextField, 'Name of the company'), 'Toyota');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(sent, [{'words': 'Toyota'}]);
    await tester.tap(find.text('Toyota Motor'));
    await tester.pumpAndSettle();
    expect(find.byType(LogoSheet), findsNothing);
    expect((await tester.runAsync(kept))!.keys, {'toyota'});
    expect(find.byType(LogoImage), findsOneWidget);

    // No connection, and the way back.
    messenger.setMockMethodCallHandler(channel, (_) async => throw PlatformException(code: 'logos_failed'));
    await tester.tap(find.byType(LogoImage));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.text('Could not search. Check your connection and try again.'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove the logo you chose'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(kept)), isEmpty);
    expect(find.byType(LogoImage), findsNothing);

    // A word that others have too is not enough: the whole name gets it.
    messenger.setMockMethodCallHandler(channel, (_) async => [{'name': 'Corolla', 'image': _dot}]);
    await tester.tap(find.bySemanticsLabel('Find a logo'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name of the company'), 'Corolla');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Corolla').last);
    await tester.pumpAndSettle();
    expect((await tester.runAsync(kept))!.keys, {'toyota corolla'});
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
