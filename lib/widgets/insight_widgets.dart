import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/money.dart';
import 'common.dart';

/// "EGP 120 more than before".
String changeText(int now, int before, String currency) => now == before
    ? 'Same as before'.tr()
    : (now > before ? '{amount} more than before' : '{amount} less than before')
        .tr({'amount': formatMoney((now - before).abs(), currency)});

/// Amounts side by side, each under its name.
class MoneyStats extends StatelessWidget {
  const MoneyStats(this.stats, this.currency, {super.key});
  final List<(String, int)> stats;
  final String currency;

  @override
  Widget build(BuildContext context) => Row(spacing: 12, children: [
        for (final (l, v) in stats)
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l, style: Theme.of(context).textTheme.bodySmall),
              BigMoney(formatMoney(v, currency), style: Theme.of(context).textTheme.titleMedium),
            ]),
          ),
      ]);
}

/// Moves between months or years. A null callback greys its arrow out.
class Pager extends StatelessWidget {
  const Pager(this.label, {super.key, required this.previous, required this.next, this.onPrevious, this.onNext});
  final String label, previous, next;
  final VoidCallback? onPrevious, onNext;

  @override
  Widget build(BuildContext context) => Container(
        decoration: ShapeDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, shape: const StadiumBorder()),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          IconButton(tooltip: previous, onPressed: onPrevious, icon: const Icon(Icons.chevron_left)),
          Flexible(child: Text(label, style: Theme.of(context).textTheme.bodyLarge)),
          IconButton(tooltip: next, onPressed: onNext, icon: const Icon(Icons.chevron_right)),
        ]),
      );
}
