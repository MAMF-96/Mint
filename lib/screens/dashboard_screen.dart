import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import '../widgets/txn_tile.dart';
import '../widgets/upcoming_tile.dart';
import 'accounts_screen.dart';
import 'backup_screens.dart';
import 'budgets_screen.dart';
import 'home_shell.dart';
import 'quick_entry_sheet.dart';
import 'settings_screen.dart';
import 'update_dialog.dart';
import 'sms_review_screen.dart';
import 'transactions_screen.dart';

void push(BuildContext context, Widget page) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final period = ref.watch(currentPeriodProvider);
    final today = ref.watch(todayProvider);
    final rates = ref.watch(ratesProvider);
    final month = ref.watch(summaryProvider(period));
    final worth = ref.watch(netWorthProvider);
    final budgets = ref.watch(budgetStatusProvider(period));
    final overall = budgets.where((b) => b.isOverall).firstOrNull;
    final alerts = budgets.where((b) => b.state != BudgetState.ok);
    final sms = ref.watch(pendingSmsProvider).value?.length ?? 0;
    final upcoming = ref.watch(upcomingProvider);
    final categories = categoryMap(ref);
    final forecast = ref.watch(forecastProvider);
    final history = ref.watch(historyProvider).value;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final backup = ref.watch(settingsProvider).lastBackupAt;
    final daysLeft = daysBetween(today, period.end);

    return HeroPage(
      header: WalletHeader(
        summary: overall == null
            ? _HeroNumber('Money you can use'.tr(), formatMoney(worth.money, base),
                action: ('Set a monthly budget to see what is safe to spend'.tr(),
                    () => showSheet(context, const BudgetSheet())))
            : _SafeToSpend(
                overall: overall,
                safe: safeToSpend(
                    overall: overall, upcoming: upcoming, rates: rates, today: today, end: period.end),
                bills: billsBefore(period.end, upcoming, rates),
                elapsed: 1 - daysLeft / daysBetween(period.start, period.end),
                daysLeft: daysLeft,
                currency: base),
        stats: [
          if (overall != null) ('Balance'.tr(), formatMoney(worth.money, base)),
          ('Income'.tr(), formatMoney(month.income, base)),
          ('Spent'.tr(), formatMoney(month.expense, base)),
        ],
        note: worth.owed == 0 ? null : 'You owe {amount} on cards'.tr({'amount': formatMoney(worth.owed, base)}),
        actions: [
          HeroButton(Icons.swap_horiz, 'Transfer between accounts'.tr(),
              () => showSheet(context, const QuickEntrySheet(type: TxType.transfer)), label: 'Transfer'.tr()),
          HeroButton(Icons.sms_outlined, 'Bank messages'.tr(), () => push(context, const SmsReviewScreen()),
              label: 'Bank SMS'.tr(), badge: sms),
        ],
      ),
      children: [
        if (ref.watch(updateProvider).value case final update?)
          Notice(
              icon: Icons.system_update_outlined,
              text: 'Mint {version} is ready to install'.tr({'version': update.version}),
              onTap: () => offerUpdate(context, ref, update)),
        MissingRates({...worth.missing, ...month.missingRates}, onTap: () => openRates(context)),
        if (forecast != null && forecast.line.first.$2 >= 0)
          if (forecast.line.where((d) => d.$2 < 0).firstOrNull case (final day, _))
            Notice(
                icon: Icons.trending_down, warning: true, text: 'At this pace your money runs out on {date}'.tr({'date': shortDate(day)}),
                onTap: () => HomeShell.open(context, 'Insights')),
        if (sms > 0)
          Notice(
              icon: Icons.sms_outlined,
              text: trCount(sms, '{n} bank message to review', '{n} bank messages to review'),
              onTap: () => push(context, const SmsReviewScreen())),
        if (alerts.isNotEmpty)
          Notice(
            icon: Icons.warning_amber_rounded,
            warning: alerts.any((b) => b.state == BudgetState.over),
            text: 'Budget used: {list}'.tr({
              'list': [
                for (final b in alerts)
                  '${b.isOverall ? 'whole month'.tr() : b.budget.name ?? (categories[b.budget.categoryId]?.name ?? 'other').tr()} ${(b.ratio * 100).round()}%',
              ].join(useArabic ? '، ' : ', '),
            }),
            onTap: () => HomeShell.open(context, 'Insights'),
          ),
        if (history != null && history.isEmpty && worth.money == 0 && worth.owed == 0 && accounts.isNotEmpty)
          Notice(
              icon: Icons.account_balance_wallet_outlined,
              text: 'Start with the cash you have now'.tr(),
              onTap: () => showSheet(context, AccountSheet(edit: accounts.first))),
        if (ref.watch(settingsProvider).autoBackupError case final error?)
          Notice(
              icon: Icons.sync_problem,
              warning: true,
              text: 'Automatic backup did not work. {why}'.tr({'why': error.tr()}),
              onTap: () => push(context, const AutoBackupScreen())),
        // shortcut: only counts entries of the last 12 months, enough to know there is something to lose.
        if (history != null && history.length >= 20 && (backup == null || daysBetween(backup, today) > 30))
          Notice(
              icon: Icons.save_alt,
              text: backup == null
                  ? 'You have no backup. If you lose this phone, your data is gone.'.tr()
                  : 'Last backup: {date}. Make a new one.'.tr({'date': shortDate(backup)}),
              onTap: () => push(context, const SettingsScreen())),
        const AccountStrip(),
        RecentTransactions('Nothing here yet. Tap + to add your first transaction.'.tr()),
        if (upcoming.isNotEmpty)
          Section('Coming up'.tr(), children: [for (final u in upcoming.take(4)) UpcomingTile(u)]),
        Section('Spending in {month}'.tr({'month': dateFormat('MMMM').format(period.start)}), children: [
          CategoryBreakdown(summary: month, categories: categories, currency: base),
        ]),
      ],
    );
  }
}

class WalletHeader extends StatelessWidget {
  const WalletHeader({super.key, required this.summary, required this.stats, this.note, required this.actions});
  final Widget summary;
  final List<(String, String)> stats;
  final String? note;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(spacing: 12, children: [
        const MintMark(size: 32),
        Expanded(child: Text('Mint', style: text.titleLarge?.copyWith(color: context.hero.ink))),
        Consumer(builder: (context, ref, _) {
          final hidden = ref.watch(hideAmountsProvider);
          return HeroButton(
              hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              (hidden ? 'Show amounts' : 'Hide amounts').tr(),
              () => ref.read(dbProvider).settingsDao.put('hideAmounts', '${!hidden}'));
        }),
        HeroButton(Icons.search, 'Search transactions'.tr(), () => push(context, const ActivityPage())),
        HeroButton(Icons.settings_outlined, 'Settings'.tr(), () => push(context, const SettingsScreen())),
      ]),
      const SizedBox(height: 20),
      summary,
      const SizedBox(height: 20),
      Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
        for (final (name, amount) in stats)
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: text.bodySmall?.copyWith(color: context.hero.soft)),
              BigMoney(amount, style: text.titleSmall?.copyWith(color: context.hero.ink)),
            ]),
          ),
      ]),
      if (note case final note?)
        Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(note, style: text.bodySmall?.copyWith(color: context.hero.soft))),
      const SizedBox(height: 16),
      // Clear of the header's round corner.
      Padding(padding: const EdgeInsetsDirectional.only(end: 32), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
    ]);
  }
}

/// A headline amount, with an optional next step under it.
class _HeroNumber extends StatelessWidget {
  const _HeroNumber(this.label, this.value, {this.action});
  final String label, value;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: text.bodyMedium?.copyWith(color: context.hero.soft)),
      BigMoney(value, style: text.displaySmall?.copyWith(color: context.hero.ink)),
      if (action case (final label, final onTap))
        TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.primary, padding: EdgeInsets.zero),
            onPressed: onTap,
            child: Text(label)),
    ]);
  }
}

/// The month at a glance: what is spent, what bills will take, what is free,
/// and how far the month has gone.
class _SafeToSpend extends StatelessWidget {
  const _SafeToSpend({
    required this.overall,
    required this.safe,
    required this.bills,
    required this.elapsed,
    required this.daysLeft,
    required this.currency,
  });
  final BudgetStatus overall;
  final int safe, bills, daysLeft;
  final double elapsed;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final soft = text.bodyMedium?.copyWith(color: context.hero.soft);
    final free = overall.remaining - bills;
    final days = trCount(daysLeft, '{n} day left', '{n} days left');
    return Column(children: [
      MonthArc(
        spent: overall.ratio,
        bills: bills / overall.budget.amount,
        elapsed: elapsed,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              (free < 0 ? (overall.remaining < 0 ? 'Over your plan by' : 'Bills will put you over by') : 'Safe to spend today').tr(),
              style: soft),
          Text(formatMoney(free < 0 ? -free : safe, currency),
              style: text.displaySmall?.copyWith(color: free < 0 ? context.hero.warning : context.hero.ink)),
          Text(days, style: soft),
        ]),
      ),
      const SizedBox(height: 12),
      Wrap(alignment: WrapAlignment.center, spacing: 16, runSpacing: 4, children: [
        for (final (color, label) in [
          (context.hero.accent, '{p}% spent'.tr({'p': (overall.ratio * 100).round()})),
          if (bills > 0) (context.hero.warm, '{amount} for bills'.tr({'amount': formatMoney(bills, currency)})),
          if (free > 0) (context.hero.track, '{amount} free'.tr({'amount': formatMoney(free, currency)})),
        ])
          Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            Text(label, style: text.bodySmall?.copyWith(color: context.hero.soft)),
          ]),
        Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
          const MintMark(size: 14),
          Text('Today'.tr(), style: text.bodySmall?.copyWith(color: context.hero.soft)),
        ]),
      ]),
    ]);
  }
}

/// Accounts as cards that scroll sideways off the page edge.
class AccountStrip extends ConsumerWidget {
  const AccountStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balances = ref.watch(balancesProvider).value ?? const {};
    final text = Theme.of(context).textTheme;
    final accounts = (ref.watch(accountsProvider).value ?? const <Account>[]).where((a) => !a.archived);
    if (accounts.isEmpty) return const SizedBox.shrink();
    return Section('Accounts'.tr(), boxed: false, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(spacing: 12, children: [
          for (final a in accounts)
            SizedBox(
              width: 168,
              child: Card(
                child: InkWell(
                  onTap: () => push(context, AccountPage(a.id)),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
                      Row(spacing: 10, children: [
                        Mark(accountEmoji[a.type]!, size: 32, name: a.name),
                        Expanded(
                            child: Text(a.name.tr(), maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium)),
                      ]),
                      BigMoney(formatMoney(balances[a.id] ?? 0, a.currency), style: text.titleMedium),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    ]);
  }
}

class RecentTransactions extends ConsumerWidget {
  const RecentTransactions(this.empty, {super.key});
  final String empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = (ref.watch(historyProvider).value ?? const <Txn>[]).take(5);
    return Section('Recent transactions'.tr(), action: 'View all'.tr(), onAction: () => push(context, const ActivityPage()), children: [
      if (recent.isEmpty) EmptyHint(empty),
      for (final t in recent) TxnTile(t, showDate: true),
    ]);
  }
}
