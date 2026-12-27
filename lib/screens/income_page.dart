import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/plans.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/insight_widgets.dart';
import '../widgets/theme.dart';
import 'asset_sheets.dart';
import 'plan_sheets.dart';
import 'quick_entry_sheet.dart';
import 'settings_screen.dart';

final incomeSourcesProvider = Provider((ref) => incomeSources(
    ref.watch(rulesProvider).value ?? const [], ref.watch(assetsProvider).value ?? const [], ref.watch(currentPeriodProvider).end));

/// What [incomeSourcesProvider] still brings this budget month, in the base currency.
final incomeToComeProvider = Provider((ref) =>
    sumInBase([for (final s in ref.watch(incomeSourcesProvider)) if (s.times > 0) (s.amount * s.times, s.currency)], ref.watch(ratesProvider)));

/// The money that comes in this budget month, and what is left of it.
class IncomePage extends ConsumerWidget {
  const IncomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final period = ref.watch(currentPeriodProvider);
    final month = ref.watch(summaryProvider(period));
    final sources = ref.watch(incomeSourcesProvider);
    final toCome = ref.watch(incomeToComeProvider);
    final today = ref.watch(todayProvider);
    final pots = sumInBase([
      for (final u in ref.watch(upcomingProvider))
        if (u.kind == UpcomingKind.circle && u.incoming && u.date.isBefore(period.end)) (u.amount, u.currency),
    ], ref.watch(ratesProvider));
    final left = month.income - month.expense;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text('Your income'.tr())),
      body: ListView(padding: pagePadding, children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Expected this month'.tr(), style: text.bodyMedium),
                BigMoney(formatMoney(month.income + toCome.total, base), style: text.headlineMedium),
              ]),
              MoneyStats([('Received so far'.tr(), month.income), ('Still to come'.tr(), toCome.total)], base),
              if (sources.firstOrNull case final next?)
                Text('Next: {name}, {amount}, {date}'.tr({
                  'name': next.name, 'amount': formatMoney(next.amount, next.currency), 'date': relativeDay(next.next, today), //
                })),
            ]),
          ),
        ),
        MissingRates({...month.missingRates, ...toCome.missing, ...pots.missing}, onTap: () => openRates(context)),
        gap,
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((left < 0 ? 'You spent more than came in, by' : 'Left to spend this month').tr(), style: text.bodyMedium),
              BigMoney(formatMoney(left.abs(), base), style: text.titleLarge),
              Text('{income} received, {spent} spent'.tr({'income': formatMoney(month.income, base), 'spent': formatMoney(month.expense, base)}),
                  style: text.bodySmall),
            ]),
          ),
        ),
        if (pots.total > 0)
          Notice(
              icon: Icons.info_outline,
              text: "You also take {amount} from your gam'eya this month. It is your own money back, so it is not counted here."
                  .tr({'amount': formatMoney(pots.total, base)})),
        Section('Where it comes from'.tr(), children: [
          if (sources.isEmpty) EmptyHint('Add your salary, rent you receive or any income that repeats, and see here what is still to come.'.tr()),
          for (final s in sources)
            ListTile(
              leading: Mark(s.asset == null ? categoryEmoji['salary']! : assetEmoji[AssetKind.certificate]!, name: s.name),
              title: Text(s.name),
              subtitle: Text('{frequency}, next {date}'.tr({'frequency': s.every.label, 'date': shortDate(s.next)})),
              trailing: RowMoney(formatMoney(s.amount, s.currency), color: context.gain),
              onTap: () => s.rule == null ? openAsset(context, ref, s.asset!) : showSheet(context, RuleSheet(s.rule!)),
            ),
        ]),
        gap,
        OutlinedButton.icon(
            onPressed: () => showSheet(context, const QuickEntrySheet(type: TxType.income, repeat: Frequency.monthly)),
            icon: const Icon(Icons.add),
            label: Text('Add income that repeats'.tr())),
      ]),
    );
  }
}
