import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'budgets_screen.dart';
import 'dashboard_screen.dart';
import 'hr_screens.dart';
import 'plan_screen.dart';
import 'quick_entry_sheet.dart';

typedef TabItem = ({String label, IconData icon, Widget page});

const _personal = <TabItem>[
  (label: 'Home', icon: Icons.eco_outlined, page: DashboardScreen()),
  (label: 'Plan', icon: Icons.event_note_outlined, page: PlanScreen()),
  (label: 'Insights', icon: Icons.donut_large, page: BudgetsScreen()),
  (label: 'Wealth', icon: Icons.account_balance_wallet_outlined, page: AccountsScreen()),
];
const _hr = <TabItem>[
  (label: 'Home', icon: Icons.eco_outlined, page: HrDashboardScreen()),
  (label: 'Staff', icon: Icons.groups_outlined, page: StaffScreen()),
  (label: 'Insights', icon: Icons.donut_large, page: BudgetsScreen()),
  (label: 'Accounts', icon: Icons.account_balance_wallet_outlined, page: AccountsScreen()),
];

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});
  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(workspaceProvider);
    if (workspace == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final tabs = workspace.kind == WorkspaceKind.hr ? _hr : _personal;
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _index = 0);
      },
      child: Scaffold(
        extendBody: true,
        // Keyed by workspace so searches and filters never carry across.
        body: KeyedSubtree(key: ValueKey((workspace.id, _index)), child: tabs[_index].page),
        bottomNavigationBar: MintNavBar(tabs: tabs, index: _index, onSelect: (i) => setState(() => _index = i)),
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
    final bar = context.isDark ? const Color(0xFF1C2A23) : const Color(0xFF12382C);
    Widget tab(int i) {
      final on = i == index;
      final color = on ? mintAccent : const Color(0xFFD3E0D9);
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: InkResponse(
            onTap: () => onSelect(i),
            radius: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(mainAxisSize: MainAxisSize.min, spacing: 3, children: [
                Icon(tabs[i].icon, size: 24, color: color),
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.2,
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(tabs[i].label,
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
          shadowColor: const Color(0x66122A20),
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              tab(0),
              tab(1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: IconButton(
                  tooltip: 'Add transaction',
                  onPressed: () => showSheet(context, const QuickEntrySheet()),
                  style: IconButton.styleFrom(
                      fixedSize: const Size.square(52),
                      backgroundColor: mintAccent,
                      foregroundColor: const Color(0xFF06281D),
                      shape: RoundedRectangleBorder(borderRadius: leaf(52))),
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
