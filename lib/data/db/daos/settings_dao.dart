import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'settings_dao.g.dart';

@DriftAccessor(tables: [Settings, ExchangeRates, SmsItems])
class SettingsDao extends DatabaseAccessor<MintDatabase> with _$SettingsDaoMixin {
  SettingsDao(super.db);

  Stream<Map<String, String>> watchSettings() =>
      select(settings).watch().map((rows) => {for (final r in rows) r.key: r.value});

  Future<Map<String, String>> readSettings() => watchSettings().first;

  Future<void> put(String key, String value) =>
      into(settings).insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  Stream<Map<String, double>> watchRates() =>
      select(exchangeRates).watch().map((rows) => {for (final r in rows) r.currency: r.rate});

  Future<void> setRate(String currency, double rate) =>
      into(exchangeRates).insertOnConflictUpdate(ExchangeRatesCompanion.insert(currency: currency, rate: rate));

  Stream<List<SmsItem>> watchPendingSms() => (select(smsItems)
        ..where((s) => s.status.equalsValue(SmsStatus.pending))
        ..orderBy([(s) => OrderingTerm.desc(s.date)]))
      .watch();

  Future<void> addSms(List<SmsItemsCompanion> rows) =>
      batch((b) => b.insertAll(smsItems, rows, mode: InsertMode.insertOrIgnore));

  Future<void> setSmsStatus(String key, SmsStatus status) =>
      (update(smsItems)..where((s) => s.key.equals(key))).write(SmsItemsCompanion(status: Value(status)));
}
