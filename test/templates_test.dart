import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/l10n/tr.dart';
import 'package:mint/models/home_card.dart';
import 'package:mint/models/money.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/repositories/ledger_repository.dart';
import 'package:mint/repositories/settings_repository.dart';
import 'package:mint/screens/home_shell.dart';
import 'package:mint/screens/quick_entry_sheet.dart';
import 'package:mint/screens/shortcuts.dart';
import 'package:mint/widgets/common.dart';
import 'package:mint/widgets/theme.dart';

import 'helpers.dart';

class _Unlocked extends LockNotifier {
  @override
  AppLock build() => const AppLock(LockStatus.unlocked);
}

void main() {
  late MintDatabase db;
  late LedgerRepository ledger;
  late int ws, food;
  late Account cash, bank;

  setUp(() async {
    db = await openTestDb();
    ledger = LedgerRepository(db);
    ws = await db.ws();
    cash = await db.cash(ws);
    food = (await db.ledgerDao.watchCategories(ws).first).firstWhere((c) => c.icon == 'food').id;
    bank = await db.ledgerDao.account(await db.into(db.accounts).insert(
        AccountsCompanion.insert(workspaceId: ws, name: 'CIB', type: AccountType.bank, currency: 'USD')));
  });
  tearDown(() async {
    useArabic = hideAmounts = false;
    await db.close();
  });

  Future<List<Txn>> txns() => db.ledgerDao.watchTransactions(ws).first;
  Future<List<Template>> templates() => db.ledgerDao.watchTemplates(ws).first;
  Future<Template> save({String title = 'Coffee', TxType type = TxType.expense, int amount = 8500, String currency = 'EGP', Account? account, Account? to}) async {
    await ledger.saveTemplate(TemplatesCompanion.insert(
        workspaceId: ws, title: title, type: type, amount: amount, currency: currency, accountId: Value(account?.id),
        toAccountId: Value(to?.id), categoryId: Value(type.isExpense ? food : null)));
    return (await templates()).last;
  }

  Future<List<HomeCard>> cards() async => AppSettings(await db.settingsDao.readSettings()).homeCards;
  Future<void> archive(Account a) =>
      (db.update(db.accounts)..where((x) => x.id.equals(a.id))).write(const AccountsCompanion(archived: Value(true)));

  test('a shortcut adds its transaction now, at the rate of today', () async {
    final id = await ledger.useTemplate(await save(account: bank), egp);
    final t = (await txns()).single;
    expect((t.id, t.title, t.amount, t.accountId, t.accountAmount, t.categoryId), (id, 'Coffee', 8500, bank.id, 170, food));
    expect(DateTime.now().difference(t.date).inMinutes, 0);
    await expectLater(ledger.useTemplate(await save(account: bank), const Rates('EGP', {})), throwsA(isA<RuleException>()));
    expect((await txns()).length, 1);
  });

  test('a closed account gives way to an open one in the same currency, but no side of a transfer is guessed', () async {
    final usd = await save(currency: 'USD', account: cash), move = await save(type: TxType.transfer, account: cash, to: bank);
    await ledger.useTemplate(move, egp);
    expect((await txns()).single.toAmount, 170);
    await archive(cash);
    await ledger.useTemplate(usd, egp);
    expect((await txns()).first.accountId, bank.id);
    expect(await ledger.useTemplate(move, egp), isNull);
    await archive(bank);
    expect(await ledger.useTemplate(usd, egp), isNull);
    expect((await txns()).length, 2);
  });

  test('the first one puts the card on Home, and a hidden card stays hidden', () async {
    await db.settingsDao.put('homeCards', 'recent');
    await save();
    expect(await cards(), [HomeCard.shortcuts, HomeCard.recent]);
    await db.settingsDao.put('homeCards', 'recent');
    final t = await save(title: 'Tea');
    expect(await cards(), [HomeCard.recent]);
    await ledger.saveTemplate(t.toCompanion(false).copyWith(title: const Value('Mint tea'), amount: const Value(100)));
    expect([for (final t in await templates()) (t.title, t.amount)], [('Coffee', 8500), ('Mint tea', 100)]);
    await ledger.deleteTemplate(t.id);
    expect((await templates()).single.title, 'Coffee');
  });

  test('adding again keeps parts and tags, and leaves refunds and the repeat', () async {
    final tag = await ledger.tag(ws, 'Trip');
    final id = await ledger.saveTxn(
        workspaceId: ws, type: TxType.expense, amount: 1000, currency: 'EGP', account: cash, categoryId: food, date: DateTime(2026),
        title: 'Shop', note: 'n', uncounted: true, parts: [(categoryId: null, amount: 300)], tags: {tag}, rates: egp);
    final old = (await txns()).single;
    await ledger.recordRefund(old, 200, account: cash, date: DateTime(2026, 2), rates: egp);
    final again = await ledger.addAgain(old, egp);
    final t = (await txns()).firstWhere((t) => t.id == again);
    expect((t.title, t.note, t.amount, t.uncounted, t.recurringId), ('Shop', 'n', 1000, true, null));
    expect(t.date.isAfter(DateTime(2026, 3)), isTrue);
    expect([for (final p in await db.ledgerDao.watchParts().first) (p.txnId, p.amount)], [(id, 300), (again, 300)]);
    expect(await db.ledgerDao.watchTxnTags().first, {id: {tag}, again: {tag}});
    expect(await ledger.hasRefund(again), isFalse);
  });

  Future<void> start(WidgetTester tester, {Widget? sheet, Size size = const Size(400, 2000), double scale = 1, Brightness brightness = Brightness.light}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), lockProvider.overrideWith(_Unlocked.new)],
      child: MaterialApp(
        theme: mintTheme(brightness),
        locale: Locale(useArabic ? 'ar' : 'en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const HomeShell(),
      ),
    ));
    await tester.pumpAndSettle();
    if (sheet == null) return;
    showSheet<void>(tester.element(find.byType(HomeShell)), sheet);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<int> count(WidgetTester tester) async => (await tester.runAsync(txns))!.length;
  Future<void> end(WidgetTester tester) => tester.pumpWidget(const SizedBox());
  final chip = find.descendant(of: find.byType(ShortcutStrip), matching: find.byType(InkWell));

  testWidgets('a new transaction is kept as a shortcut, which then stands on Home', (tester) async {
    await start(tester, sheet: const QuickEntrySheet());
    expect(find.byType(ShortcutStrip), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '85');
    await tester.enterText(find.widgetWithText(TextField, 'Title or merchant'), 'Coffee');
    await tap(tester, find.text('More options'));
    await tap(tester, find.text('Save as a shortcut'));
    await tap(tester, find.widgetWithText(FilledButton, 'Save'));
    final t = (await tester.runAsync(templates))!.single;
    expect((t.title, t.amount, t.accountId), ('Coffee', 8500, cash.id));
    expect(find.byType(ShortcutsCard), findsOneWidget);
    expect(chip, findsOneWidget);
    await end(tester);
  });

  testWidgets('what is left out of totals or repeats cannot be a shortcut', (tester) async {
    await start(tester, sheet: const QuickEntrySheet());
    await tap(tester, find.text('More options'));
    expect(find.text('Save as a shortcut'), findsOneWidget);
    await tap(tester, find.text('Leave out of totals'));
    expect(find.text('Save as a shortcut'), findsNothing);
    await end(tester);
  });

  testWidgets('a double tap on Home adds one, and Undo takes away only that', (tester) async {
    await tester.runAsync(() async => ledger.useTemplate(await save(), egp));
    await start(tester);
    expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
    await tester.tap(chip);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(await count(tester), 2);
    expect(find.text('Added Coffee, EGP 85'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(await count(tester), 1);
    await end(tester);
  });

  testWidgets('in the form it closes the form, and holding it changes or deletes it', (tester) async {
    await tester.runAsync(() async {
      await save();
      await db.settingsDao.put('homeCards', 'recent');
    });
    await start(tester, sheet: const QuickEntrySheet());
    await tester.longPress(chip);
    await tester.pumpAndSettle();
    final sheet = find.byType(ShortcutSheet);
    await tester.enterText(find.descendant(of: sheet, matching: find.byType(TextField)).last, '90');
    await tap(tester, find.descendant(of: sheet, matching: find.text('Save')));
    expect(sheet, findsNothing);
    await tap(tester, chip);
    expect(find.byType(QuickEntrySheet), findsNothing);
    expect(find.text('Added Coffee, EGP 90'), findsOneWidget);
    expect((await tester.runAsync(txns))!.single.amount, 9000);
    await end(tester);
  });

  testWidgets('a transfer that lost a side opens the form', (tester) async {
    await tester.runAsync(() async {
      await save(title: 'To the bank', type: TxType.transfer, account: cash, to: bank);
      await archive(bank);
    });
    await start(tester);
    await tap(tester, chip);
    final form = find.byType(QuickEntrySheet);
    expect(form, findsOneWidget);
    expect(find.descendant(of: form, matching: find.text('To the bank')), findsOneWidget);
    await tap(tester, find.descendant(of: form, matching: find.text('Save')));
    expect(find.text('Choose the account to transfer to.'), findsOneWidget);
    expect(await count(tester), 0);
    await end(tester);
  });

  testWidgets('an old transaction is added again', (tester) async {
    final t = (await tester.runAsync(() async {
      await ledger.useTemplate(await save(), egp);
      return (await txns()).single;
    }))!;
    await start(tester, sheet: QuickEntrySheet(edit: t));
    await tap(tester, find.text('Add again'));
    expect(find.byType(QuickEntrySheet), findsNothing);
    expect(await count(tester), 2);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(txns))!.single.id, t.id);
    await end(tester);
  });

  testWidgets('shortcuts fit a small phone in Arabic with large text, and hide their amounts', (tester) async {
    useArabic = true;
    await tester.runAsync(() async {
      await db.settingsDao.put('language', 'ar');
      await db.settingsDao.put('hideAmounts', 'true');
      await save(title: '', amount: 98765432100);
      await save(title: 'قهوة الصباح مع كل الأصدقاء في العمل');
    });
    await start(tester, size: const Size(320, 640), scale: 2, brightness: Brightness.dark);
    showSheet<void>(tester.element(find.byType(HomeShell)), const QuickEntrySheet());
    await tester.pumpAndSettle();
    expect(find.descendant(of: chip, matching: find.textContaining(RegExp('[0-9]'))), findsNothing);
    final inForm = find.descendant(of: find.byType(QuickEntrySheet), matching: find.byType(ShortcutStrip));
    await tester.ensureVisible(inForm); // The amount has the focus, and here that scrolls past it.
    await tester.pumpAndSettle();
    await tester.longPress(find.descendant(of: inForm, matching: find.byType(InkWell)).first);
    await tester.pumpAndSettle();
    expect(find.text('تعديل الاختصار'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await end(tester);
  });
}
