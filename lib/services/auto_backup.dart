import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/db/daos/settings_dao.dart';
import '../models/dates.dart';
import '../repositories/ledger_repository.dart';
import '../repositories/settings_repository.dart';
import 'backup/backup_service.dart';
import 'backup/sealed.dart';
import 'glance_native.dart';

/// Writes a backup to the user's folder once a week, when Mint is opened.
class AutoBackup {
  AutoBackup(this._dao, this._backup);
  final SettingsDao _dao;
  final BackupService _backup;

  static const _store = FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: false));
  static const _key = 'autoBackupPassphrase';
  static const _keepDays = 4;

  /// [days] with one entry per file, oldest first, and [today]'s added, cut to
  /// what is worth keeping: every file of the last [_keepDays] days that have one.
  static List<String> _kept(List<String> days, String today) {
    final all = [...days, today];
    final last = {for (final d in all.reversed) d}.take(_keepDays).toSet();
    return all.sublist(all.indexWhere(last.contains));
  }

  /// A date ahead of [now] means the clock was wrong then.
  static bool isDue(AppSettings s, DateTime now) {
    bool passed(DateTime? at, int days) => at == null || at.isAfter(now) || daysBetween(at, now) >= days;
    return s.autoBackup && passed(s.autoBackupAt, 7) && passed(s.autoBackupTriedAt, 1);
  }

  /// Null writes plain files from now on.
  Future<void> setPassphrase(String? passphrase) async {
    passphrase == null ? await _store.delete(key: _key) : await _store.write(key: _key, value: passphrase);
    await _dao.put('autoBackupSealed', '${passphrase != null}');
    await _dao.put('autoBackupTriedAt', ''); // A missing passphrase may be why the last one failed.
  }

  /// Backs up if it is due. A failure is kept for Home to show, and tried again the next day.
  /// One at a time: opening Mint and changing the folder can both start it.
  Future<void> run(DateTime now) => _running ??= _run(now).whenComplete(() => _running = null);
  Future<void>? _running;

  Future<void> _run(DateTime now) async {
    final s = AppSettings(await _dao.readSettings());
    // A try that ended neither way: the app was closed during it, maybe for lack of memory.
    if (s.autoBackup && s.autoBackupTriedAt != null && s.autoBackupError == null) {
      await _dao.put('autoBackupError', 'Could not write to the folder.');
    }
    if (!isDue(s, now)) return;
    // Before the work, so a crash in it cannot come back at every start.
    await _dao.put('autoBackupTriedAt', now.toIso8601String());
    try {
      if (await GlanceNative.folder() == null) {
        throw RuleException('Choose the folder again.');
      }
      // Never falls back to a plain file.
      final passphrase = s.autoBackupSealed ? await _store.read(key: _key).catchError((_) => null) : null;
      if (s.autoBackupSealed && passphrase == null) throw RuleException('Set the passphrase again.');
      final stamp = now.toIso8601String().substring(0, 16).replaceAll(RegExp('[T:]'), '-');
      // Android only knows how many files to keep, so several made on one day must not push out older days.
      final days = _kept([...?s.autoBackupDays?.split(',')], stamp.substring(0, 10));
      await GlanceNative.withFile((file) async {
        await _backup.exportTo(file);
        if (passphrase != null) await Sealed.sealFile(file, passphrase);
        await GlanceNative.writeBackup('mint-auto-$stamp.${s.autoBackupSealed ? 'mint' : 'json'}', file,
            keep: days.length + _keepDays - days.toSet().length);
      });
      await _dao.put('autoBackupDays', days.join(','));
      await _dao.put('autoBackupAt', now.toIso8601String());
      await _dao.put('lastBackupAt', now.toIso8601String());
      await _dao.put('autoBackupError', '');
      await _dao.put('autoBackupTriedAt', '');
    } on RuleException catch (e) {
      await _dao.put('autoBackupError', e.message);
    } catch (_) {
      await _dao.put('autoBackupError', 'Could not write to the folder.');
    }
  }
}
