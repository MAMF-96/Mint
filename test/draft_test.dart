import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/draft.dart';
import 'package:mint/models/money.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/quick_add.dart';
import 'package:mint/repositories/draft_repository.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/planning_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/draft_sheets.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/services/auth_service.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

class _Broken extends AuthService {
  @override
  Future<bool> hasPin() async => throw PlatformException(code: 'unreadable');
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late MintDatabase db;
  late DraftRepository repo;
  late int ws;
  late Account cash;
  final closed = <Map<Object?, Object?>>[];

  Future<List<Draft>> waiting() async => AppSettings(await db.settingsDao.readSettings()).drafts;
  Draft lunch({int? account, Frequency? repeat, String title = 'Lunch'}) => Draft(
      type: TxType.expense, amount: 8500, currency: 'EGP', date: DateTime.now(), account: account ?? cash.id, title: title, repeat: repeat);

  setUp(() async {
    db = await openTestDb();
    final ledger = LedgerRepository(db);
    repo = DraftRepository(db, ledger, PlanningRepository(db, ledger));
    ws = await db.ws();
    cash = await db.cash(ws);
    closed.clear();
    FlutterSecureStorage.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('mint/native'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('mint/logos'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('mint/panel'), (c) async {
      closed.add(c.arguments as Map);
      return null;
    });
  });
  tearDown(() async {
    hideAmounts = useArabic = false;
    await db.close();
  });

  test('a draft counts nowhere until it is confirmed, and then once', () async {
    await repo.add(lunch());
    expect(await db.balance(cash), 0);
    final drafts = await waiting();
    await repo.confirm(drafts, ws, egp);
    await repo.confirm(drafts, ws, egp); // A second tap.
    expect(await db.balance(cash), -8500);
    expect(await waiting(), isEmpty);
  });

  test('one that repeats becomes a rule, with its first payment', () async {
    await repo.add(lunch(repeat: Frequency.monthly));
    await repo.confirm(await waiting(), ws, egp);
    expect((await db.select(db.recurringRules).getSingle()).title, 'Lunch');
    expect(await db.balance(cash), -8500);
  });

  test('without its account none is recorded and all keep waiting', () async {
    await repo.add(lunch());
    await repo.add(lunch(account: 999, title: 'Taxi'));
    await expectLater(repo.confirm(await waiting(), ws, egp),
        throwsA(isA<RuleException>().having((e) => e.message, 'message', contains('Taxi'))));
    expect(await waiting(), hasLength(2));
    expect(await db.balance(cash), 0);
  });

  test('what a damaged backup holds is left out', () {
    for (final json in ['', '[]', '{"type":"transfer"}', '{"type":"expense","amount":"5"}']) {
      expect(Draft.read('draft:1', json), isNull);
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> panel(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [dbProvider.overrideWithValue(db)], child: const QuickAddApp()));
    await settle(tester);
  }

  Future<void> bank() async {
    final id = await db.into(db.accounts).insert(AccountsCompanion.insert(workspaceId: ws, name: 'Secret bank', type: AccountType.bank, currency: 'EGP'));
    final bank = await (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();
    await LedgerRepository(db).saveTxn(
        workspaceId: ws, type: TxType.income, amount: 123400, currency: 'EGP', account: bank, date: DateTime.now(), title: 'Secret pay', rates: egp);
    await LedgerRepository(db).saveTemplate(TemplatesCompanion.insert(
        workspaceId: ws, title: 'Secret shortcut', type: TxType.expense, amount: 1200, currency: 'EGP', accountId: Value(id)));
  }

  testWidgets('with a PIN the panel knows only cash, tells nothing and waits for the app', (tester) async {
    await tester.runAsync(() async {
      await bank();
      await AuthService().setPin('1234');
    });
    await panel(tester);
    expect(find.byType(DraftSheet), findsOneWidget);
    expect(find.byType(QuickEntrySheet), findsNothing);
    expect(find.textContaining('Cash'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '85');
    await settle(tester);
    expect(find.textContaining('Secret', findRichText: true), findsNothing);
    expect(find.textContaining('EGP 1', findRichText: true), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    // Closing the database is what ends the panel, so this looks before it.
    final drafts = await tester.runAsync(waiting);
    expect((drafts!.single.amount, drafts.single.account), (8500, cash.id));
    expect(await tester.runAsync(() => db.balance(cash)), 0);
    await settle(tester);
    expect(closed.single, {'text': 'Saved. Confirm it when you open Mint.', 'changed': true, 'open': false});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without a PIN it is the whole form, and closing it says nothing', (tester) async {
    await tester.runAsync(bank);
    await panel(tester);
    expect(find.byType(QuickEntrySheet), findsOneWidget);
    expect(find.textContaining('Secret shortcut'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await settle(tester);
    expect(closed.single, {'text': null, 'changed': false, 'open': false});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unreadable PIN counts as one', (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [dbProvider.overrideWithValue(db), authProvider.overrideWithValue(_Broken())], child: const QuickAddApp()));
    await settle(tester);
    expect(find.byType(DraftSheet), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home keeps a notice until each is confirmed, changed or removed', (tester) async {
    await tester.runAsync(() async {
      await repo.add(lunch());
      await repo.add(lunch(title: 'Taxi'));
      await repo.add(lunch(title: 'Mistake'));
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(theme: mintTheme(Brightness.light), home: const Scaffold(body: DraftsNotice())),
    ));
    await settle(tester);
    await tester.tap(find.text('3 additions from your home screen to confirm'));
    await settle(tester);

    await tester.tap(find.byTooltip('Remove').last);
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settle(tester);
    expect(find.text('Mistake'), findsNothing);

    await tester.tap(find.text('Taxi'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, '20');
    await tester.tap(find.text('Confirm').last);
    await settle(tester);
    expect(await tester.runAsync(() => db.balance(cash)), -2000);

    await tester.tap(find.text('Confirm'));
    await settle(tester);
    expect(await tester.runAsync(() => db.balance(cash)), -10500);
    expect(find.byType(FormSheet), findsNothing);
    expect(find.byType(ListTile), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
