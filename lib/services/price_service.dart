import 'package:drift/drift.dart' show TableInfo;
import 'package:flutter/services.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/prices.dart';
import '../repositories/ledger_repository.dart';
import '../repositories/planning_repository.dart';
import '../repositories/settings_repository.dart';

int? karatOf(Asset a, AppSettings s) => a.kind == AssetKind.gold ? s.karat(a.id) ?? karatIn(a.name) : null;

/// What one of [a] is worth on the internet, or null when Mint cannot look it up.
int? onlinePrice(Asset a, AppSettings s) => s.prices?.gram(a.kind, a.currency, karat: karatOf(a, s), name: a.name);

/// Exchange rates and metal prices from the internet. The download is in
/// Prices.kt and is the same for everyone. All that depends on the user happens here.
class PriceService {
  PriceService(this.db, this.planning);
  final MintDatabase db;
  final PlanningRepository planning;
  static const _channel = MethodChannel('mint/prices');
  static const _every = Duration(hours: 12);

  Future<AppSettings> _settings() async => AppSettings(await db.settingsDao.readSettings());

  /// Gets the newest prices and uses them. Without [force], only when the last ones are 12 hours old.
  Future<void> refresh(DateTime now, {bool force = false}) async {
    final before = await _settings();
    if (!before.onlinePrices) return;
    // A time in the future means the clock was wrong then.
    if (before.pricesAt case final at? when !force && !at.isAfter(now) && now.difference(at) < _every) return;
    String? text;
    try {
      text = await _channel.invokeMethod<String>('latest');
    } on Exception {
      text = null;
    }
    await db.transaction(() async {
      final s = await _settings();
      if (!s.onlinePrices) return; // Turned off while waiting.
      final prices = Prices.parse(text, last: s.prices) ??
          (throw RuleException('Could not get the prices. Check your connection and try again. Mint keeps the last ones.'.tr()));
      await db.settingsDao.put('prices', prices.encode());
      await db.settingsDao.put('pricesAt', now.toIso8601String());
      await apply();
    });
  }

  /// Puts the last prices in place of all that the user did not type.
  Future<void> apply() => db.transaction(() async {
        final s = await _settings(), prices = s.prices, base = s.baseCurrency;
        if (prices == null) return;
        // All that can be picked, so a new account or payment in one never waits for a rate.
        final codes = {...currencies};
        for (final TableInfo t in db.allTables) {
          if (!t.columnsByName.containsKey('currency')) continue;
          final rows = await db.customSelect('SELECT DISTINCT currency FROM "${t.actualTableName}"').get();
          codes.addAll([for (final r in rows) r.read<String>('currency')]);
        }
        await db.batch((b) => b.insertAllOnConflictUpdate(db.exchangeRates, [
              for (final c in codes)
                if (c != base && !s.typed(c))
                  if (prices.rate(c, base) case final rate?) ExchangeRatesCompanion.insert(currency: c, rate: rate),
            ]));
        await planning.updatePrices({
          for (final a in await db.select(db.assets).get())
            if (a.quantity > 0 && !s.typed('${a.id}')) a.id: ?onlinePrice(a, s),
        }, gold24: s.typed('gold') ? null : prices.gold24(base), automatic: true, now: s.pricesAt ?? DateTime.now());
      });

  /// Forgets the rate the user typed for [currency].
  Future<void> followRate(String currency) => db.transaction(() async {
        await db.settingsDao.put('typed.$currency', '');
        await apply();
      });
}
