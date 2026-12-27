import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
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
/// one slice, then every category in full when [rows] is on.
class CategoryBreakdown extends StatelessWidget {
  const CategoryBreakdown({super.key, required this.summary, required this.categories, required this.currency, this.rows = false, this.onTap});
  final Summary summary;
  final Map<int, ({String name, String icon})> categories;
  final String currency;
  final bool rows;
  final ValueChanged<int>? onTap;

  static const _slices = 5;

  @override
  Widget build(BuildContext context) {
    final all = summary.byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    if (all.isEmpty) return EmptyHint('No spending in this month yet.'.tr());
    final text = Theme.of(context).textTheme;
    final colors = context.series;
    String name(int? id) => (categories[id]?.name ?? 'No category').tr();
    String share(int v) => '${(v * 100 / summary.expense).toStringAsFixed(1)}%';
    final rest = all.skip(_slices).fold(0, (s, e) => s + e.value);
    final slices = [
      for (final (i, e) in all.take(_slices).indexed) (name(e.key), e.value, colors[i]),
      if (rest > 0) (trCount(all.length - _slices, '{n} more', '{n} more'), rest, context.otherSeries),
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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
      if (rows)
        for (final e in all) ...[
          const Divider(indent: 16, endIndent: 16),
          ListTile(
            leading: Mark.category(categories[e.key]?.icon, size: 36),
            title: Text(name(e.key), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(share(e.value)),
            trailing: RowMoney(formatMoney(e.value, currency)),
            onTap: e.key == null || onTap == null ? null : () => onTap!(e.key!),
          ),
        ],
    ]);
  }
}

/// A balance over time. The scale fits the line, so it shows movement, not size.
class BalanceLine extends StatelessWidget {
  const BalanceLine(this.points, this.currency, {super.key});
  final List<(DateTime, int)> points;
  final String currency;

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
          label: 'Money in accounts, from {first} on {from} to {last} on {to}'.tr({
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
        Text(pastDay(points.first.$1, today), style: text.bodySmall),
        Text(pastDay(points.last.$1, today), style: text.bodySmall),
      ]),
    ]);
  }
}

/// Parts of a whole on one line, with a legend that carries the numbers.
class ShareBar extends StatelessWidget {
  const ShareBar(this.parts, {super.key});
  final List<(String, int, Color)> parts;

  @override
  Widget build(BuildContext context) {
    final total = parts.fold(0, (s, p) => s + p.$2);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Row(spacing: 2, children: [
          for (final (_, v, c) in parts)
            // Flex is a 32-bit int, amounts are not.
            Expanded(flex: (v * 1000 / total).ceil(), child: Container(height: 8, color: c)),
        ]),
      ),
      Wrap(spacing: 14, runSpacing: 6, children: [
        for (final (label, v, c) in parts)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text('$label ', style: Theme.of(context).textTheme.bodySmall),
            Text(v * 100 < total ? ltr('<1%') : '${(v * 100 / total).round()}%', style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 12)),
          ]),
      ]),
    ]);
  }
}

/// An emoji inside a progress ring.
class RingMark extends StatelessWidget {
  const RingMark(this.emoji, this.fraction, {super.key});
  final String emoji;
  final double fraction;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: 48,
          child: Stack(alignment: Alignment.center, fit: StackFit.expand, children: [
            CircularProgressIndicator(
                value: fraction.clamp(0, 1),
                strokeWidth: 4,
                strokeCap: StrokeCap.round,
                color: fraction >= 1 ? context.series[4] : context.series[0],
                backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest),
            Center(child: Text(emoji, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 20))),
          ]),
        ),
      );
}

/// The budget month as an open dial on a coloured header. Spending fills it,
/// bills still to come sit after that, and the dark mark is today: a fill
/// short of the mark is a month on track.
class MonthArc extends StatelessWidget {
  const MonthArc({super.key, required this.spent, required this.bills, required this.elapsed, required this.child});
  final double spent, bills, elapsed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '{spent}% of the budget spent, {gone}% of the month gone'
            .tr({'spent': (spent * 100).round(), 'gone': (elapsed * 100).round()}),
        child: Center(
          child: SizedBox(
            width: 264,
            height: 206,
            child: CustomPaint(
              painter: _MonthArcPainter(spent.clamp(0, 1), (spent + bills).clamp(0, 1), elapsed.clamp(0, 1), context.hero,
                  rtl: Directionality.of(context) == TextDirection.rtl),
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(36, 40, 36, 10), child: FittedBox(fit: BoxFit.scaleDown, child: child)),
            ),
          ),
        ),
      );
}

class _MonthArcPainter extends CustomPainter {
  _MonthArcPainter(this.spent, this.committed, this.elapsed, this.colors, {required this.rtl});
  final bool rtl;
  final double spent, committed, elapsed;
  final ({Color fill, Color ink, Color soft, Color button, Color accent, Color warm, Color warning, Color track}) colors;

  static const _start = math.pi * 0.86, _sweep = math.pi * 1.28, _stroke = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    // Fills from the right, as progress bars do.
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final radius = size.width / 2 - _stroke;
    final center = Offset(size.width / 2, radius + _stroke);
    void arc(double to, Color color, [double width = _stroke]) {
      if (to <= 0) return;
      canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          _start,
          _sweep * to,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round
            ..color = color);
    }

    arc(1, colors.track);
    // Thinner, so bills differ from spending by shape too.
    if (committed > spent) arc(committed, colors.warm, _stroke / 2);
    arc(spent, colors.accent);
    final direction = Offset.fromDirection(_start + _sweep * elapsed);
    canvas.drawLine(
        center + direction * (radius - _stroke * 0.8),
        center + direction * (radius + _stroke * 0.8),
        Paint()
          ..color = colors.ink
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_MonthArcPainter old) =>
      old.rtl != rtl || old.spent != spent || old.committed != committed || old.elapsed != elapsed || old.colors != colors;
}
