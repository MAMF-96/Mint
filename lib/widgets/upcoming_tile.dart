import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../screens/accounts_screen.dart';
import '../screens/asset_sheets.dart';
import '../screens/budgets_screen.dart';
import '../screens/circle_sheets.dart';
import '../screens/plan_sheets.dart';
import '../screens/warranty_sheet.dart';
import '../screens/zakat_page.dart';
import 'common.dart';
import 'theme.dart';

/// The logo of a company Mint knows, or a picture of what kind of thing it is.
/// [icon] is its category's.
Mark upcomingMark(Upcoming u, {double size = 44, String? icon}) => Mark(
    switch (u.kind) {
      UpcomingKind.recurring =>
        categoryEmoji[icon] ?? (u.incoming ? categoryEmoji['salary']! : categoryEmoji['subscription']!),
      UpcomingKind.debt => ('📅', const Color(0xFF6366F1)),
      UpcomingKind.card => ('💳', const Color(0xFF0A7EA4)),
      UpcomingKind.maturity => ('📜', const Color(0xFF10B981)),
      UpcomingKind.circle => circleLook,
      UpcomingKind.zakat => zakatLook,
      UpcomingKind.warranty => warrantyLook,
    },
    name: u.title,
    size: size);

class UpcomingTile extends ConsumerWidget {
  const UpcomingTile(this.item, {super.key});
  final Upcoming item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final late = daysBetween(today, item.date) < 0;
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: upcomingMark(item, icon: categoryMap(ref)[item.categoryId]?.icon),
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Container(
          margin: const EdgeInsets.only(top: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
              color: late ? scheme.errorContainer : scheme.secondaryContainer, borderRadius: BorderRadius.circular(8)),
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(relativeDay(item.date, today),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontSize: 12, color: late ? scheme.onErrorContainer : scheme.onSecondaryContainer))),
        ),
        for (final note in [
          if (item.step case final s?) '{n} of {m}'.tr({'n': s.n, 'm': s.of}),
          if (item.card case final card?) 'On {card}'.tr({'card': card}),
        ])
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(note, style: Theme.of(context).textTheme.bodySmall)),
      ]),
      trailing: item.amount == 0
          ? null
          : RowMoney(formatMoney(item.incoming ? item.amount : -item.amount, item.currency, sign: true),
          color: item.incoming ? context.gain : null),
      onTap: switch (item.kind) {
        UpcomingKind.debt => () {
            final d = ref.read(debtsProvider).firstWhere((d) => d.debt.id == item.id);
            showSheet(context, DebtDetailSheet(d.debt.id));
          },
        UpcomingKind.recurring => () => showSheet(
            context, RuleSheet((ref.read(rulesProvider).value ?? const []).firstWhere((r) => r.id == item.id))),
        UpcomingKind.circle => () => showSheet(context, CircleDetailSheet(item.id)),
        UpcomingKind.zakat => () =>
            Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ZakatPage())),
        UpcomingKind.warranty => () => openWarranty(context, ref,
            (ref.read(warrantiesProvider).value ?? const []).firstWhere((w) => w.id == item.id)),
        UpcomingKind.card => () =>
            Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(item.id))),
        UpcomingKind.maturity => () => openAsset(
            context, ref, (ref.read(assetsProvider).value ?? const []).firstWhere((a) => a.id == item.id)),
      },
    );
  }
}

/// A payment that looks like it repeats, to follow with one tap.
class SuggestionTile extends ConsumerWidget {
  const SuggestionTile(this.suggestion, {super.key});
  final RecurringSuggestion suggestion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = suggestion, planning = ref.read(planningProvider);
    final name = shownTitle(s.last.title);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
          leading: Mark(const ('🔁', Color(0xFF06B6D4)), name: s.last.title),
          title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text('Seems to repeat: {amount} every {unit}'
              .tr({'amount': formatMoney(s.last.amount, s.last.currency), 'unit': s.frequency.unit})),
          trailing: IconButton(
              tooltip: 'Do not suggest {name}'.tr({'name': name}),
              onPressed: () => guarded(context, () => planning.declineSuggestion(s)),
              icon: const Icon(Icons.close)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.tonal(
              onPressed: () => guarded(context, () async {
                    await planning.trackSuggestion(s);
                    if (context.mounted) toast(context, 'Added. Change it any time in Plan, under Repeats.'.tr());
                  }),
              child: Text('Add to subscriptions'.tr())),
        ),
      ]),
    );
  }
}
