import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/money.dart';

const egp = Rates('EGP', {'USD': 50});

Future<MintDatabase> openTestDb() async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true; // Each one is its own in-memory file.
  // Closing streams at once leaves no pending timers in widget tests.
  final db = MintDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
  await db.customSelect('SELECT 1').get();
  return db;
}

extension TestDb on MintDatabase {
  Future<int> ws(WorkspaceKind kind) async =>
      (await (select(workspaces)..where((w) => w.kind.equalsValue(kind))).getSingle()).id;
  Future<Account> cash(int ws) async => (await ledgerDao.watchAccounts(ws).first).first;
  Future<int> balance(Account a) async => (await ledgerDao.watchBalances(a.workspaceId).first)[a.id]!;
}
