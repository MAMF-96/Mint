import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../providers/providers.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'budgets_screen.dart';
import 'dashboard_screen.dart';
import 'plan_screen.dart';
import 'quick_entry_sheet.dart';

/// No icon means the logo.
typedef TabItem = ({String label, IconData? icon, Widget page});

const _tabs = <TabItem>[
  (label: 'Home', icon: null, page: DashboardScreen()),
  (label: 'Plan', icon: Icons.event_note_outlined, page: PlanScreen()),
  (label: 'Insights', icon: Icons.donut_large, page: BudgetsScreen()),
  (label: 'Wealth', icon: Icons.account_balance_wallet_outlined, page: AccountsScreen()),
];

/// A tab asked for from outside the app, by a home-screen widget.
final tabRequest = ValueNotifier<String?>(null);

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  /// Switches to the tab with [label] from inside another tab.
  static void open(BuildContext context, String label, {int view = 0}) {
    final shell = context.findAncestorStateOfType<_HomeShellState>();
    shell?.ref.read(tabViewProvider(label).notifier).show(view);
    shell?._go(_tabs.indexWhere((t) => t.label == label));
  }

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    tabRequest.addListener(_openRequested);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openRequested());
  }

  @override
  void dispose() {
    tabRequest.removeListener(_openRequested);
    super.dispose();
  }

  void _openRequested() {
    final i = _tabs.indexWhere((t) => t.label == tabRequest.value);
    if (i < 0 || !mounted) return;
    ref.read(tabViewProvider(_tabs[i].label).notifier).show(0);
    tabRequest.value = null;
    // An open sheet stays: it may hold something half typed.
    Navigator.of(context).popUntil((r) => r.isFirst || r is PopupRoute);
    _go(i);
  }

  void _go(int i) => setState(() => _index = i);

  @override
  Widget build(BuildContext context) {
    if (ref.watch(workspaceProvider) == null) {
      final error = ref.watch(openErrorProvider);
      return Scaffold(
        body: Center(
          child: error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                      'Mint could not open your data. Free some space on the phone and restart it. '
                      'Do not uninstall Mint, because that deletes the data.\n\n{error}'.tr({'error': error}),
                      textAlign: TextAlign.center),
                ),
        ),
      );
    }
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _index = 0);
      },
      child: Scaffold(
        extendBody: true,
        body: _tabs[_index].page,
        bottomNavigationBar: MintNavBar(tabs: _tabs, index: _index, onSelect: (i) => setState(() => _index = i)),
      ),
    );
  }
}

/// Two tabs each side of the add button, which every tab can reach.
class MintNavBar extends StatelessWidget {
  const MintNavBar({super.key, required this.tabs, required this.index, required this.onSelect});
  final List<TabItem> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bar = context.isDark ? const Color(0xFF3D4744) : Colors.white;
    Widget tab(int i) {
      final on = i == index;
      final color = on ? scheme.primary : scheme.onSurfaceVariant;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: InkResponse(
            onTap: () => onSelect(i),
            radius: 40,
            child: Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 10),
              child: Column(mainAxisSize: MainAxisSize.min, spacing: 3, children: [
                Container(
                    width: 20,
                    height: 3,
                    decoration: ShapeDecoration(color: on ? color : Colors.transparent, shape: const StadiumBorder())),
                switch (tabs[i].icon) {
                  final icon? => Icon(icon, size: 24, color: color),
                  null => MintMark(size: 24, color: color),
                },
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.2,
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(tabs[i].label.tr(),
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 11, color: color))),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return SafeArea(
      minimum: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
          color: bar,
          elevation: 6,
          shadowColor: const Color(0x33405048),
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              tab(0),
              tab(1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: IconButton(
                  tooltip: 'Add transaction'.tr(),
                  onPressed: () => showSheet(context, const QuickEntrySheet()),
                  style: IconButton.styleFrom(
                      fixedSize: const Size.square(52),
                      backgroundColor: context.isDark ? scheme.primary : const Color(0xFF3C7D67),
                      foregroundColor: scheme.onPrimary,
                      shape: const CoinLeafBorder()),
                  icon: const Icon(Icons.add, size: 28),
                ),
              ),
              tab(2),
              tab(3),
            ]),
          ),
        ),
      ),
    );
  }
}
