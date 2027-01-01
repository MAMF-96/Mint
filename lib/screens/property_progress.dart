import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'asset_sheets.dart';

/// What [a] was worth on [day] at the price of then and the quantity of now, so that only a
/// new price changes it. Before its first point in [points], oldest first, it had that price.
int worthOn(Asset a, List<AssetPoint> points, DateTime day) {
  final p = points.where((p) => daysBetween(p.date, day) >= 0).lastOrNull ?? points.firstOrNull;
  return p == null ? assetValue(a) : (a.quantity * p.unitPrice).round();
}

/// How the value of homes, cars and other belongings moved over a month, a year or all time.
class PropertyProgress extends ConsumerStatefulWidget {
  const PropertyProgress({super.key});
  @override
  ConsumerState<PropertyProgress> createState() => _PropertyProgressState();
}

class _PropertyProgressState extends ConsumerState<PropertyProgress> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
    final base = ref.watch(settingsProvider).baseCurrency, rates = ref.watch(ratesProvider), today = ref.watch(todayProvider);
    final points = <int, List<AssetPoint>>{};
    for (final p in ref.watch(assetPointsProvider).value ?? const <AssetPoint>[]) {
      (points[p.assetId] ??= []).add(p);
    }
    final owned = [
      for (final a in ref.watch(assetsProvider).value ?? const <Asset>[])
        if (a.quantity > 0 && a.kind.part == WorthPart.property && rates.toBase(1, a.currency) != null) a,
    ];
    if (owned.isEmpty) return const SizedBox.shrink();
    List<AssetPoint> of(Asset a) => points[a.id] ?? const [];
    final known = owned.map((a) => of(a).firstOrNull?.date).nonNulls.fold(0, (n, d) => max(n, daysBetween(d, today)));
    final days = _days == 0 ? known : min(_days, known), steps = min(days, 60);
    DateTime back(int n) => DateTime(today.year, today.month, today.day - n);
    final line = [
      for (var i = 0; i <= steps; i++)
        if (back(days - (steps == 0 ? 0 : days * i ~/ steps)) case final day)
          (day, owned.fold(0, (s, a) => s + rates.toBase(worthOn(a, of(a), day), a.currency)!)),
    ];
    String change(int from, int to, String currency) => to == from
        ? 'No change'.tr()
        : '${formatMoney(to - from, currency, sign: true)}'
            '${from <= 0 ? '' : ' ${ltr('(${to > from ? '+' : '−'}${((to - from).abs() * 100 / from).toStringAsFixed(1)}%)')}'}';
    return Section('Home, car and belongings'.tr(), children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
          PillTabs<int>(
              items: {30: 'Month'.tr(), 365: 'Year'.tr(), 0: 'All time'.tr()}, value: _days, onChanged: (v) => setState(() => _days = v)),
          BigMoney(formatMoney(line.last.$2, base)),
          Text(change(line.first.$2, line.last.$2, base), style: Theme.of(context).textTheme.bodySmall),
          if (days == 0)
            Text('The line starts when you update the price on another day.'.tr())
          else
            BalanceLine(line, base, label: 'Its value, from {first} on {from} to {last} on {to}'.tr()),
          if (owned.any((a) => a.rate != null))
            Text('Values that move by a yearly percent are estimates.'.tr(), style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
      for (final a in owned)
        ListTile(
            leading: Mark(assetEmoji[a.kind]!, name: a.name, size: 36),
            title: Text(a.name),
            subtitle: Text(change(worthOn(a, of(a), back(days)), assetValue(a), a.currency)),
            trailing: RowMoney(formatMoney(assetValue(a), a.currency)),
            onTap: () => openAsset(context, ref, a)),
    ]);
  }
}
