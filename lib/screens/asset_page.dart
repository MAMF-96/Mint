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

String yearlyText(double change) => ltr('${change < 0 ? '−' : '+'}${unitCount(change.abs())}%');

int _worth(AssetPoint p) => (p.quantity * p.unitPrice).round();

/// The value of [a] over time from its [points], oldest first, up to [today] or the day it was sold.
/// Empty until there are points on two days. A long time takes bigger steps.
List<(DateTime, int)> valueLine(Asset a, List<AssetPoint> points, DateTime today) {
  if (points.isEmpty || daysBetween(points.first.date, points.last.date) == 0) return const [];
  final from = points.first.date, last = points.last.date;
  final days = daysBetween(from, a.quantity > 0 && today.isAfter(last) ? today : last), steps = min(days, 120);
  var at = 0;
  return [
    for (var i = 0; i <= steps; i++)
      () {
        final day = DateTime(from.year, from.month, from.day + days * i ~/ steps);
        while (at + 1 < points.length && daysBetween(points[at + 1].date, day) >= 0) {
          at++;
        }
        return (day, i == steps ? assetValue(a) : _worth(points[at]));
      }(),
  ];
}

/// The interest of certificate [a]: each payment, how many fell due by [today]
/// or by the day it [ended], how many there are in all, and the next one.
({int each, int past, int? all, DateTime? next}) certificateInterest(Asset a, DateTime today, {DateTime? ended}) {
  final open = a.quantity > 0;
  final whole = a.copyWith(quantity: open ? a.quantity : 1);
  int count(Asset x, DateTime day) => payoutDates(x, until: DateTime(day.year, day.month, day.day + 1)).length;
  // With an account, Mint counts each one it records.
  final past = a.payouts + (a.accountId == null ? count(whole, open ? today : ended ?? today) : 0);
  return (
    each: certificatePayout(whole),
    past: past,
    all: a.maturity == null ? null : count(whole.copyWith(payouts: 0), a.maturity!),
    next: open ? payoutDates(a.copyWith(payouts: past), until: DateTime(today.year + 2, today.month, today.day)).firstOrNull : null,
  );
}

/// One thing owned: its value, where it came from, and what happened to it.
class AssetPage extends ConsumerWidget {
  const AssetPage(this.id, {super.key});
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = (ref.watch(assetsProvider).value ?? const []).where((a) => a.id == id).firstOrNull;
    if (a == null) return const Scaffold();
    final today = ref.watch(todayProvider);
    final points = [for (final p in ref.watch(assetPointsProvider).value ?? const <AssetPoint>[]) if (p.assetId == id) p];
    final text = Theme.of(context).textTheme;
    final certificate = a.kind == AssetKind.certificate, held = a.quantity > 0;
    // One flat or one laptop has no price for each.
    final single = a.kind.isSingle || a.quantity == 1 && a.kind == AssetKind.item;
    final gain = held && !certificate ? assetGain(a) : null;
    final line = certificate ? const <(DateTime, int)>[] : valueLine(a, points, today);
    final trades = [for (final p in points.reversed) if (p.units != 0) p];
    final updates = [for (final (i, p) in points.indexed) if (p.units == 0) (p, i == 0 ? null : points[i - 1])];

    String money(int v, {bool sign = false}) => formatMoney(v, a.currency, sign: sign);
    String units(double n) => '{n} {unit}'.tr({'n': unitCount(n), 'unit': a.kind.unit});
    Widget row(String title, String? value, [String? detail, Color? color]) => ListTile(
        title: Text(title),
        subtitle: detail == null ? null : Text(detail),
        trailing: value == null ? null : RowMoney(value, color: color));
    Color? tint(int gain) => gain > 0 ? context.gain : null;
    Future<void> open(Widget sheet) async {
      final db = ref.read(dbProvider);
      await showSheet<void>(context, sheet);
      final still = await (db.select(db.assets)..where((x) => x.id.equals(id))).getSingleOrNull();
      if (still == null && context.mounted) Navigator.pop(context);
    }

    return Scaffold(
      appBar: AppBar(title: Text(a.name), actions: [
        IconButton(tooltip: 'Edit'.tr(), icon: const Icon(Icons.edit_outlined), onPressed: () => open(AssetSheet(edit: a))),
      ]),
      body: ListView(padding: pagePadding, children: [
        BigMoney(money(assetValue(a)), style: text.headlineMedium),
        Text([
          if (!held) (certificate ? 'Ended' : 'Sold').tr() else if (!single) units(a.quantity) else a.kind.label,
          if (gain != null) gainText(a)!,
        ].join(' · ')),
        if (isMatured(a, today))
          Notice(
              icon: Icons.event_available,
              text: 'This certificate ended. Where did its money go?'.tr(),
              onTap: () => open(TradeSheet(a))),
        gap,
        if (tradeLabel(a) case final label?) OutlinedButton(onPressed: () => open(TradeSheet(a)), child: Text(label)),
        if (hasTypedValue(a)) ...[
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => open(const PricesSheet()), child: Text('Update prices'.tr())),
        ],
        if (certificate && !held)
          OutlinedButton(onPressed: () => open(AssetSheet(again: a)), child: Text('Start a new one like it'.tr())),
        if (certificate)
          ..._interest(a, today, trades, ref, row, money)
        else if (held)
          Section(single ? 'Where the value came from'.tr() : 'Price of one'.tr(), children: [
            if (!single) row('Price today, each'.tr(), money(a.unitPrice)),
            if (a.rate case final change?)
              row('Yearly change'.tr(), yearlyText(change), 'Your estimate, not a market price'.tr()),
            if (gain == null)
              EmptyHint('Add what you paid for it in Edit to see what it gained or lost.'.tr())
            else if (single) ...[
              row('What you paid'.tr(), money(a.cost)),
              row((gain < 0 ? 'What it lost since' : 'What it gained since').tr(), money(gain, sign: true), null, tint(gain)),
            ] else ...[
              row('Average you paid for one'.tr(), money((a.cost / a.quantity).round())),
              row('Gain or loss, all of it'.tr(), money(gain, sign: true),
                  '{paid} paid, {value} now'.tr({'paid': money(a.cost), 'value': money(assetValue(a))}), tint(gain)),
            ],
          ]),
        if (!certificate && (held || line.isNotEmpty))
          Section('Value over time'.tr(), children: [
            if (line.isEmpty)
              EmptyHint('The line starts when you update the price on another day.'.tr())
            else
              Padding(
                  padding: const EdgeInsets.all(16),
                  child: BalanceLine(line, a.currency,
                      label: 'Its value, from {first} on {from} to {last} on {to}'.tr())),
            // It was owned before Mint wrote prices down.
            if (points.firstOrNull case final p? when p.units <= 0)
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text('Mint keeps its prices since {date}.'.tr({'date': shortDate(p.date)}), style: text.bodySmall)),
          ]),
        if (trades.isNotEmpty)
          Section((certificate ? 'Money in and out' : 'Purchases and sales').tr(), children: [
            for (final p in trades)
              row(
                  (p.units < 0
                          ? certificate ? 'Money back' : 'Sold'
                          : p.id == points.first.id && p.units == p.quantity ? 'Started with' : 'Bought')
                      .tr(),
                  p.total == 0 ? null : money(p.total),
                  [
                    pastDay(p.date, today),
                    if (!a.kind.isSingle) units(p.units.abs()),
                    if (held && !single && p.units > 0 && p.total > 0)
                      "{amount} at today's price".tr({'amount': money((p.units * a.unitPrice).round() - p.total, sign: true)}),
                  ].join(' · ')),
          ]),
        if (updates.isNotEmpty)
          Section('Price updates'.tr(), children: [
            ExpansionTile(
              shape: const Border(),
              title: Text(trCount(updates.length, '{n} update', '{n} updates')),
              children: [
                for (final (p, before) in updates.reversed)
                  row(
                      before == null
                          ? 'First written down'.tr()
                          : before.quantity != p.quantity && !a.kind.isSingle
                              ? 'Now {n} {unit}'.tr({'n': unitCount(p.quantity), 'unit': a.kind.unit})
                              : (single ? 'New value' : 'New price').tr(),
                      money(p.unitPrice),
                      pastDay(p.date, today)),
              ],
            ),
          ]),
      ]),
    );
  }

  List<Widget> _interest(Asset a, DateTime today, List<AssetPoint> trades, WidgetRef ref,
      Widget Function(String, String?, [String?, Color?]) row, String Function(int) money) {
    final i = certificateInterest(a, today, ended: trades.where((p) => p.units < 0).firstOrNull?.date);
    final to = (ref.watch(accountsProvider).value ?? const <Account>[]).where((x) => x.id == a.accountId).firstOrNull;
    return [
      Section('Interest and end date'.tr(), children: [
        if (i.each > 0) ...[
          row('Interest each time'.tr(), money(i.each), a.payout!.label),
          row((a.accountId == null ? 'Interest due so far' : 'Interest paid so far').tr(), money(i.past * i.each),
              trCount(i.past, '{n} payment since it started, at the interest set now',
                  '{n} payments since it started, at the interest set now')),
          if (i.all case final n?) row('All interest until it ends'.tr(), money(n * i.each)),
          if (i.next case final next?) row('Next interest'.tr(), shortDate(next)),
          row('Interest goes to'.tr(), null, to?.name.tr() ?? 'I record it myself'.tr()),
        ],
        row('Maturity date'.tr(), a.maturity == null ? null : shortDate(a.maturity!), a.maturity == null ? 'Not set'.tr() : null),
      ]),
    ];
  }
}
