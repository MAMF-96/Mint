import 'package:flutter/foundation.dart' show listEquals;
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import 'brand.dart';
import 'common.dart';
import 'theme.dart';

/// Income and spending per month. Tap a pair to select that month.
class MonthlyBars extends StatelessWidget {
  const MonthlyBars({super.key, required this.months, required this.currency, required this.selected, required this.onSelect});
  final List<(Period, Summary)> months;
  final String currency;
  final Period selected;
  final ValueChanged<Period> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = chartColors(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final peak = months.fold(0, (m, x) => [m, x.$2.income, x.$2.expense].reduce((a, b) => a > b ? a : b));
    BarChartRodData rod(int v, Color c) => BarChartRodData(
        toY: v.toDouble(), color: c, width: months.length > 6 ? 6 : 10, borderRadius: const BorderRadius.vertical(top: Radius.circular(4)));
    // One letter each when names would run into each other.
    final wide = MediaQuery.textScalerOf(context).scale(1) > 1.3 || months.length > 6;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        _Legend('Income'.tr(), colors.income),
        const SizedBox(width: 16),
        _Legend('Spending'.tr(), colors.expense),
      ]),
      const SizedBox(height: 12),
      SizedBox(
        height: 180,
        child: Semantics(
          label: [
            for (final (p, s) in months)
              '{month}: income {income}, spending {spending}'.tr({
                'month': dateFormat('MMMM').format(p.start), 'income': formatMoney(s.income, currency), //
                'spending': formatMoney(s.expense, currency),
              }),
          ].join('. '),
          child: BarChart(
            duration: Duration.zero,
            BarChartData(
              maxY: peak == 0 ? 1 : peak * 1.1,
              alignment: BarChartAlignment.spaceAround,
              borderData: FlBorderData(show: false),
              gridData: FlGridData(
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) => FlLine(color: scheme.outlineVariant.withValues(alpha: 0.5), strokeWidth: 1)),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                        showTitles: peak > 0,
                        reservedSize: 44,
                        getTitlesWidget: (v, meta) => v == meta.max
                            ? const SizedBox.shrink()
                            : Text(formatCompact(v.round(), currency), style: muted))),
                bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 12 + MediaQuery.textScalerOf(context).scale(16),
                        getTitlesWidget: (v, _) {
                          final p = months[v.toInt()].$1;
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(dateFormat(wide ? 'MMMMM' : 'MMM').format(p.start),
                                style: p == selected
                                    ? muted.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w700)
                                    : muted),
                          );
                        })),
              ),
              barTouchData: BarTouchData(
                touchExtraThreshold: const EdgeInsets.all(16),
                touchCallback: (e, r) {
                  final i = r?.spot?.touchedBarGroupIndex;
                  if (e is FlTapUpEvent && i != null) onSelect(months[i].$1);
                },
                touchTooltipData: BarTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipColor: (_) => scheme.inverseSurface,
                  getTooltipItem: (g, _, r, i) => BarTooltipItem(
                      '${(i == 0 ? 'Income' : 'Spending').tr()}\n${formatMoney(r.toY.round(), currency)}',
                      TextStyle(color: scheme.onInverseSurface, fontSize: 12)),
                ),
              ),
              barGroups: [
                for (final (i, (_, s)) in months.indexed)
                  BarChartGroupData(x: i, barsSpace: 2, barRods: [rod(s.income, colors.income), rod(s.expense, colors.expense)]),
              ],
            ),
          ),
        ),
      ),
    ]);
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ]);
}

/// A labelled amount with a bar for its share. One hue: length carries the value.
class ShareRow extends StatelessWidget {
  const ShareRow({super.key, required this.leading, required this.label, required this.value, required this.fraction, this.detail, this.state, this.onTap});
  final Widget leading;
  final String label, value;
  final double fraction;
  final String? detail;
  final BudgetState? state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final color = switch (state) {
      BudgetState.over => scheme.error,
      BudgetState.near => context.near,
      _ => chartColors(context).income,
    };
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            leading,
            const SizedBox(width: 12),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyLarge)),
            const SizedBox(width: 8),
            ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.52),
                child: Text(value,
                    textAlign: TextAlign.end, style: text.titleSmall)),
          ]),
          const SizedBox(height: 8),
          LinearProgressIndicator(
              value: fraction.clamp(0, 1),
              minHeight: 8,
              color: color,
              backgroundColor: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4)),
          if (detail != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                if (state == BudgetState.near || state == BudgetState.over) ...[
                  Icon(Icons.warning_amber_rounded, size: 16, color: color),
                  const SizedBox(width: 4),
                ],
                Expanded(child: Text(detail!, style: text.bodySmall)),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Spending by category: a ring of the five largest with the rest folded into
/// one slice, then every category in full when [rows] is on. Or the same by
/// group, where a tap on a group shows its categories.
class CategoryBreakdown extends StatefulWidget {
  const CategoryBreakdown({super.key, required this.summary, required this.categories, required this.groups, required this.currency, this.rows = false, this.onTap});
  final Summary summary;
  final Map<int, ({String name, String icon})> categories;

  /// The group of each category. One without a group is under Other.
  final Map<int, String> groups;
  final String currency;
  final bool rows;
  final ValueChanged<int>? onTap;

  @override
  State<CategoryBreakdown> createState() => _CategoryBreakdownState();
}

class _CategoryBreakdownState extends State<CategoryBreakdown> {
  bool _grouped = false;
  final _open = <String>{};

  static const _slices = 5;

  @override
  Widget build(BuildContext context) {
    final CategoryBreakdown(:summary, :categories, :groups, :currency, :rows, :onTap) = widget;
    final all = summary.byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    if (all.isEmpty) return EmptyHint('No spending in this month yet.'.tr());
    final text = Theme.of(context).textTheme;
    final colors = context.series;
    String name(int? id) => (categories[id]?.name ?? 'No category').tr();
    String share(int v) => '${(v * 100 / summary.expense).toStringAsFixed(1)}%';
    final members = <String, List<MapEntry<int?, int>>>{};
    for (final e in all) {
      (members[groups[e.key] ?? 'Other'] ??= []).add(e);
    }
    final byGroup = [for (final g in members.entries) (g.key, g.value.fold(0, (s, e) => s + e.value))]
      ..sort((a, b) => b.$2.compareTo(a.$2));
    final parts = _grouped ? [for (final (g, v) in byGroup) (g.tr(), v)] : [for (final e in all) (name(e.key), e.value)];
    final rest = parts.skip(_slices).fold(0, (s, e) => s + e.$2);
    final slices = [
      for (final (i, (label, v)) in parts.take(_slices).indexed) (label, v, colors[i]),
      if (rest > 0) (trCount(parts.length - _slices, '{n} more', '{n} more'), rest, context.otherSeries),
    ];
    final ring = SizedBox.square(
      dimension: 128,
      child: Stack(alignment: Alignment.center, children: [
        ExcludeSemantics(
          child: PieChart(
            duration: Duration.zero,
            PieChartData(startDegreeOffset: -90, sectionsSpace: 2, centerSpaceRadius: 42, sections: [
              for (final (_, v, c) in slices) PieChartSectionData(value: v.toDouble(), color: c, radius: 20, showTitle: false),
            ]),
          ),
        ),
        SizedBox(
          width: 72,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(children: [
              Text('SPENT'.tr(), style: text.labelMedium?.copyWith(fontSize: 10)),
              Text(formatCompact(summary.expense, currency), style: text.titleMedium),
            ]),
          ),
        ),
      ]),
    );
    final legend = Column(children: [
      for (final (label, v, c) in slices)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium)),
            const SizedBox(width: 8),
            Text(share(v), style: text.labelLarge),
          ]),
        ),
    ]);
    // Large text needs the full width for the names.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    Widget row(MapEntry<int?, int> e) => ListTile(
          leading: Mark.category(categories[e.key]?.icon, size: 36),
          title: Text(name(e.key), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(share(e.value)),
          trailing: RowMoney(formatMoney(e.value, currency)),
          onTap: e.key == null || onTap == null ? null : () => onTap(e.key!),
        );
    const line = Divider(indent: 16, endIndent: 16);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: PillTabs<bool>(
            items: {false: 'Categories'.tr(), true: 'Groups'.tr()},
            value: _grouped,
            onChanged: (v) => setState(() => _grouped = v)),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: stacked
            ? Column(spacing: 16, children: [ring, legend])
            : Row(spacing: 20, children: [ring, Expanded(child: legend)]),
      ),
      const Divider(indent: 16, endIndent: 16),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Expanded(child: Text('Total'.tr(), style: text.bodyMedium)),
          RowMoney(formatMoney(summary.expense, currency)),
        ]),
      ),
      if (_grouped)
        for (final (g, v) in byGroup) ...[
          line,
          Semantics(
            expanded: _open.contains(g),
            child: ListTile(
              leading: const Mark(('🗂️', Color(0xFF6366F1)), size: 36),
              title: Text(g.tr()),
              subtitle: Text(share(v)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                RowMoney(formatMoney(v, currency)),
                Icon(_open.contains(g) ? Icons.expand_less : Icons.expand_more),
              ]),
              onTap: () => setState(() => _open.remove(g) || _open.add(g)),
            ),
          ),
          if (_open.contains(g))
            for (final e in members[g]!) Padding(padding: const EdgeInsetsDirectional.only(start: 16), child: row(e)),
        ]
      else if (rows)
        for (final e in all) ...[line, row(e)],
    ]);
  }
}

/// A balance over time. The scale fits the line, so it shows movement, not size.
class BalanceLine extends StatelessWidget {
  const BalanceLine(this.points, this.currency, {super.key, this.label});
  final List<(DateTime, int)> points;
  final String currency;

  /// What a screen reader says, with {first}, {from}, {last} and {to}.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final color = context.series[0];
    final values = [for (final p in points) p.$2];
    final low = values.reduce((a, b) => a < b ? a : b), high = values.reduce((a, b) => a > b ? a : b);
    final today = DateTime.now();
    final room = high == low ? 1.0 : (high - low) * 0.12;
    return Column(children: [
      SizedBox(
        height: 170,
        child: Semantics(
          label: (label ?? 'Money in accounts, from {first} on {from} to {last} on {to}'.tr()).tr({
            'first': formatMoney(values.first, currency), 'from': shortDate(points.first.$1), //
            'last': formatMoney(values.last, currency), 'to': shortDate(points.last.$1),
          }),
          child: LineChart(
            duration: Duration.zero,
            LineChartData(
              minY: low - room,
              maxY: high + room,
              gridData: const FlGridData(show: false),
              titlesData: const FlTitlesData(show: false),
              borderData: FlBorderData(show: false),
              extraLinesData: ExtraLinesData(horizontalLines: [
                if (low < 0 && high > 0) HorizontalLine(y: 0, color: scheme.error, strokeWidth: 1, dashArray: [4, 4]),
              ]),
              lineTouchData: LineTouchData(
                getTouchedSpotIndicator: (_, spots) => [
                  for (final _ in spots)
                    TouchedSpotIndicatorData(
                      FlLine(color: color, strokeWidth: 1, dashArray: [4, 4]),
                      FlDotData(
                          getDotPainter: (_, _, _, _) =>
                              FlDotCirclePainter(radius: 5, color: color, strokeWidth: 2, strokeColor: scheme.surface)),
                    ),
                ],
                touchTooltipData: LineTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipColor: (_) => scheme.inverseSurface,
                  getTooltipItems: (spots) => [
                    for (final s in spots)
                      LineTooltipItem('${formatMoney(points[s.x.toInt()].$2, currency)}\n${shortDate(points[s.x.toInt()].$1)}',
                          TextStyle(color: scheme.onInverseSurface, fontSize: 12)),
                  ],
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: [for (final (i, p) in points.indexed) FlSpot(i.toDouble(), p.$2.toDouble())],
                  color: color,
                  barWidth: 2.5,
                  dotData: const FlDotData(show: false),
                  belowBarData: BarAreaData(
                    show: true,
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 4),
      // As the chart, which runs left to right in Arabic too.
      Row(textDirection: TextDirection.ltr, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Flexible(child: Text(pastDay(points.first.$1, today), style: text.bodySmall)),
        Flexible(child: Text(pastDay(points.last.$1, today), style: text.bodySmall)),
      ]),
    ]);
  }
}

/// A part of the [MintDial]. A thin one is money that is not spent yet.
typedef DialPart = ({double share, Color color, bool thin});

/// The dial on Home: [parts] of a whole, drawn as ticks around [child].
class MintDial extends StatelessWidget {
  const MintDial({super.key, required this.parts, required this.label, required this.child, this.mark, this.onPart});
  final List<DialPart> parts;

  /// What a screen reader says for the drawing.
  final String label;
  final Widget child;

  /// Where the leaf sits, from 0 to 1.
  final double? mark;
  final ValueChanged<int>? onPart;

  @override
  Widget build(BuildContext context) {
    final painter = _DialPainter(parts, mark?.clamp(0, 1), context.hero, rtl: Directionality.of(context) == TextDirection.rtl);
    return Semantics(
      label: label,
      child: Center(
        child: GestureDetector(
          // A screen reader has no place to tap. It uses the names under the dial.
          excludeFromSemantics: true,
          onTapUp: onPart == null
              ? null
              : (d) {
                  if (painter.partAt(d.localPosition, _size) case final i?) onPart!(i);
                },
          child: SizedBox.fromSize(
            size: _size,
            child: CustomPaint(
              painter: painter,
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(46, 40, 46, 10), child: FittedBox(fit: BoxFit.scaleDown, child: child)),
            ),
          ),
        ),
      ),
    );
  }

  static const _size = Size(264, 206);
}

class _DialPainter extends CustomPainter {
  _DialPainter(this.parts, this.mark, this.colors, {required this.rtl});
  final List<DialPart> parts;
  final double? mark;
  final bool rtl;
  final ({Color fill, Color ink, Color soft, Color button, Color accent, Color warm, Color warning, Color track}) colors;

  static const _start = math.pi * 0.86, _sweep = math.pi * 1.28, _tick = 16.0, _ticks = 54;

  /// Whole ticks for a share. A little always shows, and only a full one looks full.
  static int _count(double share) => share <= 0 ? 0 : share >= 0.9999 ? _ticks : (share * _ticks).round().clamp(1, _ticks - 1);

  /// The part each tick belongs to. Past the last one it is empty.
  late final List<int> _ends = () {
    var sum = 0.0;
    return [for (final p in parts) _count(sum += p.share)];
  }();

  int? _partOf(int tick) {
    final i = _ends.indexWhere((end) => tick < end);
    return i < 0 ? null : i;
  }

  static double _radius(Size size) => size.width / 2 - _tick;

  int? partAt(Offset at, Size size) {
    final from = (rtl ? Offset(size.width - at.dx, at.dy) : at) - Offset(size.width / 2, size.width / 2);
    if (from.distance < _radius(size) - 24) return null;
    final turn = (from.direction - _start) % (2 * math.pi) / _sweep;
    return turn > 1 ? null : _partOf((turn * (_ticks - 1)).round());
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Fills from the right, as progress bars do.
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final radius = _radius(size);
    final center = Offset(size.width / 2, radius + _tick);
    for (var i = 0; i < _ticks; i++) {
      final direction = Offset.fromDirection(_start + _sweep * i / (_ticks - 1));
      final part = switch (_partOf(i)) { final p? => parts[p], _ => null };
      // Shorter, so bills differ from spending by shape too.
      final half = part?.thin ?? false ? _tick * 0.3 : _tick / 2;
      canvas.drawLine(
          center + direction * (radius - half),
          center + direction * (radius + half),
          Paint()
            ..color = part?.color ?? colors.track
            ..strokeWidth = 5
            ..strokeCap = StrokeCap.round);
    }
    if (mark case final mark?) {
      final at = center + Offset.fromDirection(_start + _sweep * mark) * radius;
      canvas
        ..drawCircle(at, 15.5, Paint()..color = colors.fill)
        ..save()
        ..translate(at.dx, at.dy)
        // The logo never mirrors.
        ..scale(rtl ? -1 : 1, 1);
      paintMintMark(canvas, Offset.zero, 12.5);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.rtl != rtl || old.mark != mark || old.colors != colors || !listEquals(old.parts, parts);
}
