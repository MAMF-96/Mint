import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/home_card.dart';
import '../models/money.dart';
import '../models/plans.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/charts.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import '../widgets/txn_tile.dart';
import '../widgets/upcoming_tile.dart';
import 'accounts_screen.dart';
import 'add_menu.dart';
import 'bills_calendar.dart';
import 'asset_sheets.dart';
import 'backup_screens.dart';
import 'budgets_screen.dart';
import 'home_cards.dart';
import 'home_shell.dart';
import 'online_prices.dart';
import 'settings_screen.dart';
import 'shortcuts.dart';
import 'update_dialog.dart';
import 'transactions_screen.dart';
import 'transfer_question.dart';

void push(BuildContext context, Widget page) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

class HomeAccountNotifier extends Notifier<int?> {
  @override
  int? build() => null;
  void select(int? id) => state = id;
}

/// The account tapped on Home. Read [homeAccountProvider]: this one can be gone.
final homeAccountIdProvider = NotifierProvider<HomeAccountNotifier, int?>(HomeAccountNotifier.new);

/// The account Home is about, or null for all of them. Null too when the card that changes it is not there.
final homeAccountProvider = Provider<Account?>((ref) {
  final id = ref.watch(homeAccountIdProvider);
  final open = [for (final a in ref.watch(accountsProvider).value ?? const <Account>[]) if (!a.archived) a];
  if (open.length < 2 || !ref.watch(settingsProvider).homeCards.contains(HomeCard.accounts)) return null;
  return open.where((a) => a.id == id).firstOrNull;
});

/// This month of one account, in its own currency when nothing in it needs converting, else in the base currency.
final accountMonthProvider = Provider.family<({Summary summary, String currency}), Account>((ref, a) {
  final period = ref.watch(currentPeriodProvider);
  final txns = [
    for (final t in ref.watch(countedProvider))
      if (t.accountId == a.id && (t.type.isExpense || t.type.isIncome) && period.contains(t.date)) t,
  ];
  final own = txns.every((t) => t.currency == a.currency);
  final rates = own ? Rates(a.currency, const {}) : ref.watch(ratesProvider);
  return (summary: Summary(txns, rates), currency: rates.base);
});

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
    final upcoming = ref.watch(upcomingProvider);
    final categories = categoryMap(ref);
    final suggestion = ref.watch(suggestionsProvider).firstOrNull;
    final forecast = ref.watch(forecastProvider);
    final history = ref.watch(historyProvider).value;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final daysLeft = daysBetween(today, period.end);
    final account = ref.watch(homeAccountProvider);
    final shown = account == null ? (summary: month, currency: base) : ref.watch(accountMonthProvider(account));

    return HeroPage(
      header: WalletHeader(
        summary: account != null
            ? _HeroNumber(account.name.tr(), formatMoney(ref.watch(balancesProvider).value?[account.id] ?? 0, account.currency),
                action: ('Open account'.tr(), () => push(context, AccountPage(account.id))))
            : overall == null
            ? _HeroNumber('Money you can use'.tr(), formatMoney(worth.money, base),
                // One question at a time: first the cash, then the first entry, then this.
                action: history?.isEmpty ?? true
                    ? null
                    : ('Set a monthly budget to see what is safe to spend'.tr(), () => showSheet(context, const BudgetSheet())))
            : _SafeToSpend(
                overall: overall,
                safe: safeToSpend(
                    overall: overall, upcoming: upcoming, rates: rates, today: today, end: period.end),
                bills: billsBefore(period.end, upcoming, rates),
                elapsed: 1 - daysLeft / daysBetween(period.start, period.end),
                daysLeft: daysLeft,
                currency: base),
        stats: [
          ('Income'.tr(), formatMoney(shown.summary.income, shown.currency)),
          ('Spent'.tr(), formatMoney(shown.summary.expense, shown.currency)),
        ],
        note: worth.owed == 0 || account != null ? null : 'You owe {amount} on cards'.tr({'amount': formatMoney(worth.owed, base)}),
      ),
      children: [
        const AccountQuestionCard(),
        const TransferQuestion(),
        if (ref.watch(updateProvider).value case final update?)
          Notice(
              icon: Icons.system_update_outlined,
              text: 'Mint {version} is ready to install'.tr({'version': update.version}),
              onTap: () => offerUpdate(context, ref, update)),
        if (ref.watch(settingsProvider).askPrices)
          Notice(
              icon: Icons.cloud_download_outlined,
              text: 'Get currency and gold prices from the internet?'.tr(),
              onTap: () => askAboutPrices(context, ref)),
        MissingRates({...worth.missing, ...month.missingRates, ...leftToPay(upcoming, today, rates).missing}, onTap: () => openRates(context)),
        const StaleValues(),
        if (forecast != null && forecast.line.first.$2 >= 0)
          if (forecast.line.where((d) => d.$2 < 0).firstOrNull case (final day, _))
            Notice(
                icon: Icons.trending_down, warning: true, text: 'At this pace your money runs out on {date}'.tr({'date': shortDate(day)}),
                onTap: () => HomeShell.open(context, 'Insights')),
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
            onTap: () => HomeShell.open(context, 'Insights', view: 1),
          ),
        if (history != null && history.isEmpty && worth.money == 0 && worth.owed == 0 && accounts.isNotEmpty)
          Notice(
              icon: Icons.account_balance_wallet_outlined,
              text: 'How much cash do you have now?'.tr(),
              onTap: () => showSheet(context, StartSheet(accounts.first))),
        for (final card in ref.watch(settingsProvider).homeCards)
          switch (card) {
            HomeCard.accounts => const AccountStrip(),
            HomeCard.recent => RecentTransactions('Nothing here yet. Tap + to add your first transaction.'.tr(), account: account),
            HomeCard.upcoming => upcoming.isEmpty && suggestion == null
                ? const SizedBox.shrink()
                : Section(card.label,
                    action: 'Calendar'.tr(),
                    onAction: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const BillsCalendarPage())),
                    children: [
                      if (upcoming.isNotEmpty)
                        ListTile(
                            title: Text('Left to pay in {month}'.tr({'month': dateFormat('MMMM').format(today)})),
                            trailing: RowMoney(formatMoney(leftToPay(upcoming, today, rates).total, base))),
                      for (final u in upcoming.take(4)) UpcomingTile(u),
                      if (suggestion != null) SuggestionTile(suggestion),
                    ]),
            HomeCard.spending => Section(
                  'Spending in {month}'.tr({'month': dateFormat('MMMM').format(period.start)}), children: [
                CategoryBreakdown(
                    summary: shown.summary, categories: categories, groups: categoryGroupMap(ref), currency: shown.currency),
              ]),
            HomeCard.shortcuts => const ShortcutsCard(),
            _ => ExtraCard(card),
          },
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Center(
            child: TextButton.icon(
                onPressed: () => push(context, const EditHomePage()),
                icon: const Icon(Icons.tune, size: 18),
                label: Text('Edit Home'.tr())),
          ),
        ),
      ],
    );
  }
}

class WalletHeader extends StatelessWidget {
  const WalletHeader({super.key, required this.summary, required this.stats, this.note});
  final Widget summary;
  final List<(String, String)> stats;
  final String? note;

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
        // The dot leads to bank messages to review, or to what Settings says about the backup.
        Consumer(builder: (context, ref, _) {
          final waits = [
            if (ref.watch(pendingSmsProvider).value?.length case final n? when n > 0)
              trCount(n, '{n} bank message to review', '{n} bank messages to review'),
            ?backupWarning(ref)?.text,
          ];
          return HeroButton(Icons.settings_outlined, ['Settings'.tr(), ...waits].join('. '),
              () => push(context, const SettingsScreen()), dot: waits.isNotEmpty);
        }),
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
        bills: bills / overall.limit,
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

/// Accounts as cards that scroll sideways off the page edge. With two or more, a
/// tap makes Home about that account and a second tap opens it.
/// The one question Mint starts with.
class StartSheet extends ConsumerStatefulWidget {
  const StartSheet(this.cash, {super.key});
  final Account cash;
  @override
  ConsumerState<StartSheet> createState() => _StartSheetState();
}

class _StartSheetState extends ConsumerState<StartSheet> {
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'How much cash do you have now?'.tr(),
        onSave: () => ref.read(ledgerProvider).correctBalance(widget.cash,
            current: ref.read(balancesProvider).value?[widget.cash.id] ?? 0, target: readMoney(_amount, widget.cash.currency, allowZero: true)),
        children: [
          MoneyField(_amount, widget.cash.currency, large: true, autofocus: true),
          Text('In your pocket or at home. You can add your bank and cards after.'.tr(), style: Theme.of(context).textTheme.bodySmall),
        ],
      );
}

class AccountStrip extends ConsumerWidget {
  const AccountStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balances = ref.watch(balancesProvider).value ?? const {};
    final accounts = ref.watch(homeAccountsProvider);
    final selected = ref.watch(homeAccountProvider)?.id;
    if (accounts.isEmpty) return const SizedBox.shrink();
    void select(int? id) => ref.read(homeAccountIdProvider.notifier).select(id);
    final several = accounts.length > 1;
    return Section('Accounts'.tr(),
        boxed: false,
        action: several ? 'Arrange'.tr() : null,
        onAction: () => push(context, const ArrangeAccountsPage()),
        children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
          if (several)
            _AccountCard(const Mark(('👛', Color(0xFF10B981)), size: 32), 'All accounts'.tr(),
                formatMoney(ref.watch(netWorthProvider).money, ref.watch(settingsProvider).baseCurrency),
                selected: selected == null, onTap: () => select(null)),
          for (final a in accounts)
            _Reveal(key: ValueKey(a.id), when: several && a.id == selected, child: _AccountCard(Mark(accountEmoji[a.type]!, size: 32, name: a.name), a.name.tr(), formatMoney(balances[a.id] ?? 0, a.currency),
                note: a.excluded ? 'Not in totals'.tr() : null,
                selected: several ? a.id == selected : null,
                onTap: () => several && a.id != selected ? select(a.id) : push(context, AccountPage(a.id)))),
          const _AddCard(),
        ])),
      ),
    ]);
  }
}

/// Scrolls the row it is in to [child] when it becomes the chosen one.
class _Reveal extends StatefulWidget {
  const _Reveal({super.key, required this.when, required this.child});
  final bool when;
  final Widget child;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = mounted ? context.findRenderObject() : null;
        // Of the row alone, so the page itself stays where it is.
        if (box != null) Scrollable.maybeOf(context)?.position.ensureVisible(box, alignment: 0.5, duration: const Duration(milliseconds: 300));
      });

  @override
  void initState() {
    super.initState();
    if (widget.when) _show();
  }

  @override
  void didUpdateWidget(_Reveal old) {
    super.didUpdateWidget(old);
    if (widget.when && !old.when) _show();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Ends the row of accounts.
class _AddCard extends StatelessWidget {
  const _AddCard();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      label: 'Add an account or card'.tr(),
      child: CustomPaint(
        painter: _Dashes(color.withValues(alpha: 0.6)),
        child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => showAddMenu(context),
            child: SizedBox(width: 72, child: Icon(Icons.add, color: color))),
      ),
    );
  }
}

class _Dashes extends CustomPainter {
  const _Dashes(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final edge = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(1), const Radius.circular(20)));
    for (final line in edge.computeMetrics()) {
      for (var at = 0.0; at < line.length; at += 9) {
        canvas.drawPath(line.extractPath(at, at + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.color != color;
}

class _AccountCard extends StatelessWidget {
  const _AccountCard(this.mark, this.name, this.amount, {this.note, required this.selected, required this.onTap});
  final Widget mark;
  final String name, amount;
  final String? note;

  /// Null when there is nothing to choose from.
  final bool? selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SizedBox(
      width: 168,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          selected: selected,
          child: Card(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: selected ?? false
                    ? BorderSide(color: Theme.of(context).colorScheme.primary, width: 1.5)
                    : BorderSide.none),
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(spacing: 10, children: [
                    mark,
                    Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium)),
                  ]),
                  const SizedBox(height: 10),
                  BigMoney(amount, style: text.titleMedium),
                  if (note case final note?) Text(note, style: text.bodySmall),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RecentTransactions extends ConsumerWidget {
  const RecentTransactions(this.empty, {super.key, this.account});
  final String empty;

  /// Only what went in or out of this one.
  final Account? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = account;
    final recent = (ref.watch(historyProvider).value ?? const <Txn>[])
        .where((t) => a == null || t.accountId == a.id || t.toAccountId == a.id)
        .take(5);
    return Section('Recent transactions'.tr(),
        action: 'View all'.tr(),
        onAction: () => a == null ? push(context, const ActivityPage()) : openTxns(context, a.name.tr(), TxFilter(accountId: a.id)),
        children: [
      if (recent.isEmpty) EmptyHint(empty),
      for (final t in recent) TxnTile(t, showDate: true),
    ]);
  }
}
