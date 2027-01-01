import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../services/text_parser.dart';
import '../database.dart';
import '../tables.dart';

part 'settings_dao.g.dart';

@DriftAccessor(tables: [Settings, ExchangeRates, SmsItems])
class SettingsDao extends DatabaseAccessor<MintDatabase> with _$SettingsDaoMixin {
  SettingsDao(super.db);

  Stream<Map<String, String>> watchSettings() =>
      select(settings).watch().map((rows) => {for (final r in rows) r.key: r.value});

  Future<Map<String, String>> readSettings() async => {for (final r in await select(settings).get()) r.key: r.value};

  Future<void> put(String key, String value) =>
      into(settings).insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  /// Reads and writes at once: a bank message can add one in the background.
  Future<void> changeAskTransfers(Set<int> Function(Set<int>) change, {String key = 'askTransfers'}) => transaction(() async {
        final row = await (select(settings)..where((s) => s.key.equals(key))).getSingleOrNull();
        final ids = {for (final id in (row?.value ?? '').split(',')) ?int.tryParse(id)};
        await put(key, change(ids).join(','));
      });

  /// The same for `askAccounts`: see AppSettings.askAccounts.
  Future<void> changeAskAccounts(void Function(Map<String, dynamic>) change) => transaction(() async {
        final row = await (select(settings)..where((s) => s.key.equals('askAccounts'))).getSingleOrNull();
        final asked = jsonDecode(row?.value ?? '{}') as Map<String, dynamic>;
        change(asked);
        await put('askAccounts', jsonEncode(asked));
      });

  /// Categories the user chose in place of another: folded title to the category and when it was chosen.
  Future<Map<String, (int, DateTime)>> learntCategories() async {
    final row = await (select(settings)..where((s) => s.key.equals('learntCategories'))).getSingleOrNull();
    return {
      for (final MapEntry(:key, :value) in (jsonDecode(row?.value ?? '{}') as Map<String, dynamic>).entries)
        key: ((value as List)[0] as int, DateTime.fromMillisecondsSinceEpoch(value[1] as int)),
    };
  }

  Future<void> learnCategory(String title, int category) => transaction(() async {
        final learnt = await learntCategories()
          ..[title] = (category, DateTime.now());
        await put('learntCategories', jsonEncode({for (final e in learnt.entries) e.key: [e.value.$1, e.value.$2.millisecondsSinceEpoch]}));
      });

  Stream<Map<String, double>> watchRates() =>
      select(exchangeRates).watch().map((rows) => {for (final r in rows) r.currency: r.rate});

  Future<void> setRate(String currency, double rate) =>
      into(exchangeRates).insertOnConflictUpdate(ExchangeRatesCompanion.insert(currency: currency, rate: rate));

  SimpleSelectStatement<$SmsItemsTable, SmsItem> get _pending => select(smsItems)
    ..where((s) => s.status.equalsValue(SmsStatus.pending))
    ..orderBy([(s) => OrderingTerm.desc(s.date)]);

  // Leaves out messages queued before the parser learned to ignore them. Which keywords there are does
  // not matter here: CaptureRepository drops what they no longer help to read.
  static List<SmsItem> _readable(List<SmsItem> rows) =>
      [for (final s in rows) if (parseBankSms(s.body, keyword: CaptureKind.expense) != null) s];

  Stream<List<SmsItem>> watchPendingSms() => _pending.watch().map(_readable);

  /// [watchPendingSms] once, for use in a transaction.
  Future<List<SmsItem>> pendingSms() async => _readable(await _pending.get());

  /// When each SMS recorded since [from] came.
  Future<Set<DateTime>> recordedSms(DateTime from) async => {
        for (final s in await (select(smsItems)
              ..where((s) => s.status.equalsValue(SmsStatus.imported) & s.app.isNull() & s.date.isBiggerOrEqualValue(from)))
            .get())
          s.date,
      };

  Future<void> addSms(List<SmsItemsCompanion> rows) =>
      batch((b) => b.insertAll(smsItems, rows, mode: InsertMode.insertOrIgnore));

  /// Forgets messages nobody reviewed for 90 days.
  Future<void> dropOldPending(DateTime now) => (delete(smsItems)
        ..where((s) =>
            s.status.equalsValue(SmsStatus.pending) & s.date.isSmallerThanValue(DateTime(now.year, now.month, now.day - 90))))
      .go();

  /// [setSmsStatus] for messages that are done with, all at once.
  Future<void> ignoreSms(Iterable<String> keys) => (update(smsItems)
        ..where((s) => s.key.isIn(keys) & s.status.equalsValue(SmsStatus.pending)))
      .write(const SmsItemsCompanion(status: Value(SmsStatus.ignored), body: Value('')));

  /// Takes a message off the pending list and forgets its text; the key stays,
  /// so a rescan does not add it again. False if it was no longer pending.
  Future<bool> setSmsStatus(String key, SmsStatus status) async =>
      await (update(smsItems)..where((s) => s.key.equals(key) & s.status.equalsValue(SmsStatus.pending)))
          .write(SmsItemsCompanion(status: Value(status), body: const Value(''))) >
      0;
}
