import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/payoff.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'plan_sheets.dart';
import 'settings_screen.dart' show openRates;

const payoffLook = ('🕊️', Color(0xFF10B981));

final payoffDebtsProvider = Provider((ref) => payoffDebts(
    debts: ref.watch(debtsProvider),
    accounts: ref.watch(accountsProvider).value ?? const [],
    balances: ref.watch(balancesProvider).value ?? const {},
    rates: ref.watch(ratesProvider),
    today: ref.watch(todayProvider)));

/// When all debts end, and how much sooner with extra money each month. It
/// only calculates: nothing is recorded.
class PayoffScreen extends ConsumerStatefulWidget {
  const PayoffScreen({super.key});
  @override
  ConsumerState<PayoffScreen> createState() => _PayoffScreenState();
}

class _PayoffScreenState extends ConsumerState<PayoffScreen> {
  final _extra = TextEditingController();

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    if (s.payoffExtra > 0) _extra.text = moneyToInput(s.payoffExtra, s.baseCurrency);
  }

  @override
  void dispose() {
    _extra.dispose();
    super.dispose();
  }

  void _put(String key, String value) => guarded(context, () => ref.read(dbProvider).settingsDao.put(key, value));

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider), base = settings.baseCurrency, extra = settings.payoffExtra;
    final today = ref.watch(todayProvider);
    final (:debts, :missing) = ref.watch(payoffDebtsProvider);
    final plan = Payoff(debts, extra: extra, order: settings.payoffOrder), usual = Payoff(debts);
    final accounts = {for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) a.id: a};
    final text = Theme.of(context).textTheme;
    String month(int n) => dateFormat('yMMMM').format(DateTime(today.year, today.month + n));
    String names(Iterable<PayoffDebt> all) => all.map((d) => d.name).join(useArabic ? '، ' : ', ');
    final endless = [for (final d in plan.debts) if (!plan.ends.containsKey(d)) d];
    final undated = [for (final d in endless) if (d.isUndated) d], growing = [for (final d in endless) if (!d.isUndated) d];
    final noMinimum = [for (final d in debts) if (d.card != null && d.card!.minPercent == null) d];

    return Scaffold(
      appBar: AppBar(title: Text('Pay debts sooner'.tr())),
      body: ListView(padding: pagePadding, children: [
        MissingRates(missing, onTap: () => openRates(context)),
        if (debts.isEmpty && missing.isEmpty) EmptyHint('You owe nothing.'.tr()),
        if (debts.isNotEmpty) ...[
          gap,
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                if (plan.end case final end?) ...[
                  Text('Free of debt in'.tr(), style: text.bodyMedium),
                  BigMoney(month(end), style: text.headlineMedium),
                ] else
                  Text('No end in sight yet'.tr(), style: text.headlineSmall),
                if (extra > 0)
                  if (usual.end case final before?) ...[
                    Text('Without the extra: {month}'.tr({'month': month(before)})),
                    if (plan.end case final end? when before > end)
                      Text(trCount(before - end, '{n} month sooner', '{n} months sooner'),
                          style: text.titleMedium?.copyWith(color: context.gain)),
                    if (plan.end != null && usual.interest > plan.interest)
                      Text('{amount} less interest to pay'.tr({'amount': formatMoney(usual.interest - plan.interest, base)}),
                          style: text.titleMedium?.copyWith(color: context.gain)),
                  ] else if (plan.end != null)
                    Text('Without the extra there is no end in sight.'.tr()),
                if (plan.end != null && plan.interest > 0)
                  Text('Interest until then: {amount}'.tr({'amount': formatMoney(plan.interest, base)}), style: text.bodySmall),
              ]),
            ),
          ),
          if (growing.isNotEmpty)
            Notice(
                icon: Icons.warning_amber,
                warning: true,
                text: 'At this pace {names} never ends: the interest is more than what you pay. Add more each month.'
                    .tr({'names': names(growing)})),
          if (undated.isNotEmpty)
            Notice(
                icon: Icons.info_outline,
                text: 'No dates are set for {names}, so only extra money pays it.'.tr({'names': names(undated)})),
          for (final d in debts)
            if (d.card case final card? when card.rate == null)
              Notice(
                  icon: Icons.percent,
                  text: 'The interest of {card} is not set, so it counts as zero. Add it.'.tr({'card': d.name}),
                  onTap: () => showSheet(context, AccountSheet(edit: card))),
          const SizedBox(height: 24),
          MoneyField(_extra, base, label: 'Extra you can pay each month'.tr(), onChanged: (t) {
            final v = t.trim().isEmpty ? 0 : parseMoney(t, base);
            if (v != null && v >= 0) _put('payoffExtra', '$v');
          }),
          gap,
          Wrap(spacing: 8, children: [
            for (final o in PayoffOrder.values)
              ChoiceChip(
                  showCheckmark: false,
                  label: Text(o.label),
                  selected: o == settings.payoffOrder,
                  onSelected: (_) => _put('payoffOrder', o.name)),
          ]),
          const SizedBox(height: 8),
          Text('The extra goes to the first debt. When a debt ends, what you paid on it goes to the next one.'.tr(),
              style: text.bodySmall),
          Section('Pay this month'.tr(), total: formatMoney(plan.now.values.fold(0, (s, v) => s + v), base), children: [
            for (final d in plan.debts)
              ListTile(
                leading: Mark(d.card == null ? ('📅', const Color(0xFF6366F1)) : ('💳', const Color(0xFF6366F1)), name: d.name),
                title: Text(d.name),
                subtitle: Text([
                  '{amount} left'.tr({'amount': formatMoney(d.owed, base)}),
                  if (accounts[d.status?.debt.cardId] case final card?) 'On {card}'.tr({'card': card.name.tr()}),
                  plan.ends[d] == null ? 'No end yet'.tr() : 'Ends {month}'.tr({'month': month(plan.ends[d]!)}),
                ].join(' · ')),
                trailing: RowMoney(formatMoney(plan.now[d] ?? 0, base)),
                onTap: () => d.card == null
                    ? showSheet(context, DebtDetailSheet(d.status!.debt.id))
                    : Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(d.card!.id))),
              ),
          ]),
          const SizedBox(height: 16),
          for (final note in [
            'This is only a calculation. It records nothing, and expects no new debt or spending on the cards.'.tr(),
            if (debts.any((d) => d.status?.debt.isInstallment ?? false))
              'Installments already include their interest, so paying them early ends them sooner but saves no interest.'.tr(),
            if (debts.any((d) => d.card != null)) 'A card is paid its minimum each month, and at least 1% of its limit.'.tr(),
            if (noMinimum.isNotEmpty)
              'The minimum of {names} is not set, so {n}% is used.'.tr({'names': names(noMinimum), 'n': usualMinPercent}),
          ])
            Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(note, style: text.bodySmall)),
        ],
      ]),
    );
  }
}
