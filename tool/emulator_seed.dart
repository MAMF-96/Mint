import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';

/// Writes the database that emulator_test.sh gives the app before it sends bank messages.
void main() => test('seed', () async {
      final file = File('build/emulator/mint.sqlite');
      if (file.existsSync()) file.deleteSync();
      final db = MintDatabase(NativeDatabase(file));
      final ws = await db.ledgerDao.watchWorkspace().first;
      await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws.id, name: 'CIB', type: AccountType.bank, currency: 'EGP', cardDigits: const Value('1122')));
      await db.into(db.accounts).insert(AccountsCompanion.insert(
          workspaceId: ws.id, name: 'NBE', type: AccountType.bank, currency: 'EGP', cardDigits: const Value('3344')));
      await db.into(db.captureRules).insert(
          CaptureRulesCompanion.insert(workspaceId: ws.id, phrase: 'zapped', kind: const Value(CaptureKind.expense)));
      for (final key in ['smsImport', 'liveSms']) {
        await db.settingsDao.put(key, 'true');
      }
      await db.settingsDao.put('onlinePrices', 'false');
      await db.settingsDao.put('autoSmsSince', '0');
      await db.close();
    });
