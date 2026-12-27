import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../screens/plan_sheets.dart';
import 'common.dart';

class UpcomingTile extends ConsumerWidget {
  const UpcomingTile(this.item, {super.key});
  final Upcoming item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final late = daysBetween(today, item.date) < 0;
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(switch (item.kind) {
        UpcomingKind.recurring => Icons.autorenew,
        UpcomingKind.debt => Icons.handshake_outlined,
        UpcomingKind.card => Icons.credit_card,
        UpcomingKind.maturity => Icons.event_available_outlined,
      }),
      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(relativeDay(item.date, today),
          style: late ? TextStyle(color: scheme.error, fontWeight: FontWeight.w600) : null),
      trailing: RowMoney(formatMoney(item.incoming ? item.amount : -item.amount, item.currency, sign: true),
          color: item.incoming ? scheme.primary : null),
      onTap: switch (item.kind) {
        UpcomingKind.debt => () {
            final d = ref.read(debtsProvider).firstWhere((d) => d.debt.id == item.id);
            showSheet(context, DebtDetailSheet(d.debt.id));
          },
        UpcomingKind.recurring => () => showSheet(
            context, RuleSheet((ref.read(rulesProvider).value ?? const []).firstWhere((r) => r.id == item.id))),
        _ => null,
      },
    );
  }
}
