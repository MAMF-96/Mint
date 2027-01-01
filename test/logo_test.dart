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

  testWidgets('nothing is sent before Search is tapped, and then only the words', (tester) async {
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
              return LogoField(name, 'Name', warrantyLook);
            })))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find its logo on the internet'));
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
    expect(find.text('Find its logo on the internet'), findsNothing);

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
    await tester.tap(find.text('Find its logo on the internet'));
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
