import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import 'accounts_screen.dart';
import 'budgets_screen.dart';
import 'dashboard_screen.dart';
import 'hr_screens.dart';
import 'plan_screen.dart';
import 'quick_entry_sheet.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

typedef _Tab = ({String label, IconData icon, IconData active, Widget page});

const _personal = <_Tab>[
  (label: 'Home', icon: Icons.home_outlined, active: Icons.home, page: DashboardScreen()),
  (label: 'Activity', icon: Icons.receipt_long_outlined, active: Icons.receipt_long, page: TransactionsScreen()),
  (label: 'Budgets', icon: Icons.bar_chart_outlined, active: Icons.bar_chart, page: BudgetsScreen()),
  (label: 'Plan', icon: Icons.event_note_outlined, active: Icons.event_note, page: PlanScreen()),
  (label: 'Accounts', icon: Icons.account_balance_wallet_outlined, active: Icons.account_balance_wallet, page: AccountsScreen()),
];
const _hr = <_Tab>[
  (label: 'Home', icon: Icons.home_outlined, active: Icons.home, page: HrDashboardScreen()),
  (label: 'Staff', icon: Icons.groups_outlined, active: Icons.groups, page: StaffScreen()),
  (label: 'Activity', icon: Icons.receipt_long_outlined, active: Icons.receipt_long, page: TransactionsScreen()),
  (label: 'Budgets', icon: Icons.bar_chart_outlined, active: Icons.bar_chart, page: BudgetsScreen()),
  (label: 'Accounts', icon: Icons.account_balance_wallet_outlined, active: Icons.account_balance_wallet, page: AccountsScreen()),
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
        appBar: AppBar(
          title: SegmentedButton<int>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              for (final w in ref.watch(workspacesProvider).value ?? const <Workspace>[])
                ButtonSegment(value: w.id, label: Text(w.name)),
            ],
            selected: {workspace.id},
            onSelectionChanged: (s) {
              setState(() => _index = 0);
              ref.read(dbProvider).settingsDao.put('workspaceId', '${s.single}');
            },
          ),
          centerTitle: false,
          actions: [
            IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () =>
                    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SettingsScreen()))),
            const SizedBox(width: 8),
          ],
        ),
        // Keyed by workspace so searches and filters never carry across.
        body: KeyedSubtree(key: ValueKey((workspace.id, _index)), child: tabs[_index].page),
        floatingActionButton: FloatingActionButton(
            tooltip: 'Add transaction',
            onPressed: () => showSheet(context, const QuickEntrySheet()),
            child: const Icon(Icons.add)),
        // Five labels only fit a narrow phone up to this text size.
        bottomNavigationBar: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            destinations: [
              for (final t in tabs)
                NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.active), label: t.label),
            ],
          ),
        ),
      ),
    );
  }
}
