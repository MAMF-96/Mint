import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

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
        toY: v.toDouble(), color: c, width: 10, borderRadius: const BorderRadius.vertical(top: Radius.circular(4)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        _Legend('Income', colors.income),
        const SizedBox(width: 16),
        _Legend('Spending', colors.expense),
      ]),
      const SizedBox(height: 12),
      SizedBox(
        height: 180,
        child: Semantics(
          label: [
            for (final (p, s) in months)
              '${DateFormat.MMMM().format(p.start)}: income ${formatMoney(s.income, currency)}, spending ${formatMoney(s.expense, currency)}',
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
                        reservedSize: 28,
                        getTitlesWidget: (v, _) {
                          final p = months[v.toInt()].$1;
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(DateFormat.MMM().format(p.start),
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
                      '${i == 0 ? 'Income' : 'Spending'}\n${formatMoney(r.toY.round(), currency)}',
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
  const ShareRow({super.key, required this.icon, required this.label, required this.value, required this.fraction, this.detail, this.state, this.onTap});
  final IconData icon;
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
      BudgetState.near => Theme.of(context).brightness == Brightness.dark ? const Color(0xFFFBB315) : const Color(0xFF9A6700),
      _ => chartColors(context).income,
    };
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 20, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyLarge)),
            const SizedBox(width: 8),
            ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.52),
                child: Text(value,
                    textAlign: TextAlign.end, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 8),
          LinearProgressIndicator(
              value: fraction.clamp(0, 1),
              minHeight: 6,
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

/// Spending by category, largest first, with the tail folded into one row.
class CategoryBreakdown extends StatelessWidget {
  const CategoryBreakdown({super.key, required this.summary, required this.categories, required this.currency, this.limit = 8, this.onTap});
  final Summary summary;
  final Map<int, ({String name, String icon})> categories;
  final String currency;
  final int limit;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final rows = summary.byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    if (rows.isEmpty) return const EmptyHint('No spending in this month yet.');
    final top = rows.first.value;
    String share(int v) => '${(v * 100 / summary.expense).round()}%';
    final rest = rows.skip(limit).fold(0, (s, e) => s + e.value);
    return Column(children: [
      for (final e in rows.take(limit))
        ShareRow(
          icon: categoryIcon(categories[e.key]?.icon),
          label: categories[e.key]?.name ?? 'No category',
          value: '${formatMoney(e.value, currency)} · ${share(e.value)}',
          fraction: e.value / top,
          onTap: e.key == null || onTap == null ? null : () => onTap!(e.key!),
        ),
      if (rest > 0)
        ShareRow(
            icon: Icons.more_horiz,
            label: '${rows.length - limit} more',
            value: '${formatMoney(rest, currency)} · ${share(rest)}',
            fraction: rest / top),
    ]);
  }
}
