import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../models/money.dart';
import '../services/capture.dart';
import '../services/native.dart';
import '../services/text_parser.dart';
import 'ledger_repository.dart';

class AppSettings {
  AppSettings(this._v);
  final Map<String, String> _v;

  String get baseCurrency => _v['baseCurrency'] ?? 'EGP';

  /// First day of the budget month, e.g. payday. 1-28.
  int get monthStartDay => (int.tryParse(_v['monthStartDay'] ?? '') ?? 1).clamp(1, 28);
  String get themeMode => switch (_v['themeMode']) {
        final t? when const {'light', 'dark'}.contains(t) => t,
        _ => 'system', // Also for a name from a damaged backup, which would stop the app from opening.
      };
  bool get arabic => _v['language'] == 'ar';
  bool get reminders => _v['reminders'] == 'true';
  bool get smsImport => _v['smsImport'] == 'true';

  /// Tell the user when a bank SMS arrives. Needs [smsImport].
  bool get liveSms => _v['liveSms'] == 'true';
  bool get notificationImport => _v['notificationImport'] == 'true';

  /// Names by package of the apps whose notifications are never read.
  Map<String, String> get blockedApps {
    try {
      return (jsonDecode(_v['blockedApps'] ?? '{}') as Map).cast<String, String>().map(MapEntry.new);
    } catch (_) {
      return const {}; // From a damaged backup.
    }
  }

  /// When a full backup was last saved. After a restore, when that backup was made.
  DateTime? get lastBackupAt => DateTime.tryParse(_v['lastBackupAt'] ?? '');

  DateTime? get zakatDue => DateTime.tryParse(_v['zakatDue'] ?? '');

  /// One gram of 24 karat gold in the base currency.
  int? get goldPrice => int.tryParse(_v['goldPrice'] ?? '');

  /// Debts are left out unless asked for: whether they lower zakat is disputed.
  Set<ZakatPart> get zakatSkip => switch (_v['zakatSkip']) {
        null => {ZakatPart.owedByMe},
        final s => {for (final p in ZakatPart.values) if (s.split(',').contains(p.name)) p},
      };
  DateTime? get smsScannedTo => switch (int.tryParse(_v['smsScannedTo'] ?? '')) {
        final ms? when ms.abs() <= 8640000000000000 => DateTime.fromMillisecondsSinceEpoch(ms),
        _ => null, // Never scanned, or outside what DateTime can hold.
      };
}

class SettingsRepository {
  SettingsRepository(this.db);
  final MintDatabase db;

  /// Re-expresses exchange rates, budgets and the gold price in the new base currency.
  Future<void> changeBaseCurrency(Rates old, String base) async {
    if (base == old.base) return;
    final unit = old.rateOf(base) ?? (throw RuleException('Set the $base exchange rate first.'));
    await db.transaction(() async {
      for (final b in await db.select(db.budgets).get()) {
        await (db.update(db.budgets)..where((x) => x.id.equals(b.id)))
            .write(BudgetsCompanion(amount: Value(old.convert(b.amount, old.base, base)!)));
      }
      if (AppSettings(await db.settingsDao.readSettings()).goldPrice case final price?) {
        await db.settingsDao.put('goldPrice', '${old.convert(price, old.base, base)}');
      }
      await db.delete(db.exchangeRates).go();
      for (final e in {...old.perUnit, old.base: 1.0}.entries) {
        if (e.key != base) await db.settingsDao.setRate(e.key, e.value / unit);
      }
      await db.settingsDao.put('baseCurrency', base);
    });
  }

  /// Reads new inbox messages and queues bank SMS for review. The rest are
  /// dropped without being stored.
  Future<int> scanSms(AppSettings s, DateTime now) async {
    // Overlap by a day in case a message arrived late; keys prevent repeats.
    // A last scan in the future means the clock was wrong then.
    final last = s.smsScannedTo;
    final since = last == null
        ? now.subtract(const Duration(days: 60))
        : (last.isAfter(now) ? now : last).subtract(const Duration(days: 1));
    final messages = await Native.readSms(since);
    final rules = await db.select(db.captureRules).get();
    final rows = [
      for (final m in messages)
        if (parseBankSms(m.body) != null && ruleFor(rules, m.sender, m.body)?.kind != CaptureKind.ignore)
          SmsItemsCompanion.insert(
            key: sha256.convert(utf8.encode('${m.sender}|${m.date.millisecondsSinceEpoch}|${m.body}')).toString(),
            sender: m.sender,
            body: m.body,
            date: m.date,
            status: SmsStatus.pending,
          ),
    ];
    await db.settingsDao.addSms(rows);
    await db.settingsDao.put('smsScannedTo', '${now.millisecondsSinceEpoch}');
    return rows.length;
  }

  /// Adds the transaction in a bank message, unless the message was already
  /// imported or ignored. Without a [type] the message decides. [other] is the
  /// message about the receiving end of a transfer. False if nothing was added.
  Future<bool> importSms(SmsItem s, BankSms p, Account account, List<Category> categories, Rates rates,
      {TxType? type, Account? to, int? categoryId, SmsItem? other}) {
    final kind = type ?? (p.isIncome ? TxType.income : TxType.expense);
    final ledger = LedgerRepository(db);
    return db.transaction(() async {
      if (!await db.settingsDao.setSmsStatus(s.key, SmsStatus.imported)) return false;
      if (other != null && !await db.settingsDao.setSmsStatus(other.key, SmsStatus.imported)) {
        throw RuleException('This message was already added or ignored.');
      }
      final chosen = categories.where((c) => c.id == categoryId && c.isIncome == kind.isIncome).firstOrNull;
      await ledger.saveTxn(
        workspaceId: account.workspaceId,
        type: kind,
        amount: p.amount,
        currency: p.currency,
        account: account,
        toAccount: to,
        categoryId: chosen?.id ??
            await ledger.suggestCategory(account.workspaceId, p.merchant, categories, isIncome: kind.isIncome),
        date: s.date,
        title: p.merchant,
        rates: rates,
      );
      return true;
    });
  }
}
