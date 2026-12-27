import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../repositories/hr_repository.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import '../widgets/upcoming_tile.dart';
import 'dashboard_screen.dart';
import 'quick_entry_sheet.dart';
import 'settings_screen.dart';

String balanceText(int balance, String currency) => balance == 0
    ? 'Settled'
    : balance > 0
        ? 'Owes ${formatMoney(balance, currency)}'
        : 'We owe ${formatMoney(-balance, currency)}';

class HrDashboardScreen extends ConsumerWidget {
  const HrDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(settingsProvider).baseCurrency;
    final rates = ref.watch(ratesProvider);
    final employees = ref.watch(employeesProvider).value ?? const [];
    final currency = {for (final e in employees) e.id: e.currency};
    final ledger = ref.watch(staffLedgerProvider);
    final month = ref.watch(summaryProvider(ref.watch(currentPeriodProvider)));
    final worth = ref.watch(netWorthProvider);
    ({int total, Set<String> missing}) sum(Set<StaffEntryKind> kinds) => sumInBase([
          for (final e in ledger.entries)
            for (final s in e.value)
              if (kinds.contains(s.entry.kind)) (s.outstanding, currency[e.key] ?? base),
        ], rates);
    final advances = sum({StaffEntryKind.advance}), custody = sum({StaffEntryKind.custody});
    final deductions = sum({StaffEntryKind.deduction}), reimburse = sum({StaffEntryKind.reimbursement});
    final payroll = sumInBase([for (final e in employees) if (!e.archived) (e.salary, e.currency)], rates);
    final upcoming = ref.watch(upcomingProvider);

    Widget line(String emoji, String label, String arabic, int amount) => ListTile(
        leading: Mark((emoji, harbour)),
        title: Text(label),
        subtitle: Text(arabic),
        trailing: RowMoney(formatMoney(amount, base)));

    return HeroPage(
      color: harbour,
      header: WalletHeader(
        summary: HeroNumber('HR balance', formatMoney(worth.cash, base)),
        stats: [
          ('Monthly salaries', formatMoney(payroll.total, base)),
          ('Spent this month', formatMoney(month.expense, base)),
        ],
        actions: [
          HeroButton(Icons.payments_outlined, 'Give an advance',
              () => showSheet(context, const QuickEntrySheet(type: TxType.advance)), label: 'Advance'),
          HeroButton(Icons.receipt_long_outlined, 'Record a reimbursement',
              () => showSheet(context, const QuickEntrySheet(type: TxType.reimbursement)), label: 'Reimburse'),
          HeroButton(Icons.person_add_alt, 'New employee', () => showSheet(context, const EmployeeSheet()),
              label: 'Employee'),
        ],
      ),
      children: [
      MissingRates({...worth.missing, ...advances.missing, ...custody.missing, ...deductions.missing, ...reimburse.missing, ...payroll.missing},
          onTap: () => openRates(context)),
      Section('Open with staff', children: [
        line('💵', 'Advances', 'سلف', advances.total),
        line('🔐', 'Custody', 'عهد', custody.total),
        line('✂️', 'Deductions not yet applied', 'خصومات', deductions.total),
        line('🧾', 'Reimbursements we owe', 'تعويضات', reimburse.total),
      ]),
      if (upcoming.isNotEmpty) Section('Coming up', children: [for (final u in upcoming.take(4)) UpcomingTile(u)]),
      const AccountStrip(),
      const RecentTransactions('Nothing here yet. Add staff in the Staff tab, then record an advance with +.'),
      ],
    );
  }
}

class StaffScreen extends ConsumerStatefulWidget {
  const StaffScreen({super.key});
  @override
  ConsumerState<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends ConsumerState<StaffScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(employeesProvider).value ?? const [];
    final ledger = ref.watch(staffLedgerProvider);
    final q = _query.toLowerCase();
    final shown = all.where((e) => e.name.toLowerCase().contains(q) || e.role.toLowerCase().contains(q));
    Widget tile(Employee e) {
      final balance = staffBalance(ledger[e.id] ?? const []);
      return ListTile(
        leading: CircleAvatar(
            radius: 22,
            backgroundColor: harbour.withValues(alpha: context.isDark ? 0.4 : 0.12),
            child: Text(e.name.characters.first.toUpperCase(),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(color: context.isDark ? Colors.white : harbour))),
        title: Text(e.name),
        subtitle: e.role.isEmpty ? null : Text(e.role),
        trailing: RowMoney(balanceText(balance, e.currency)),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => EmployeePage(e.id))),
      );
    }

    return TitledPage('Staff', children: [
      if (all.length > 5)
        TextField(
            onChanged: (v) => setState(() => _query = v),
            decoration:
                const InputDecoration(hintText: 'Search staff', prefixIcon: Icon(Icons.search), isDense: true)),
      Section('Employees', action: 'Add', onAction: () => showSheet(context, const EmployeeSheet()), children: [
        if (all.isEmpty) const EmptyHint('Add an employee to track advances, custody, deductions and payroll.'),
        for (final e in shown) if (!e.archived) tile(e),
      ]),
      if (shown.any((e) => e.archived))
        Section('Archived', children: [for (final e in shown) if (e.archived) tile(e)]),
    ]);
  }
}

class EmployeePage extends ConsumerWidget {
  const EmployeePage(this.id, {super.key});
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = (ref.watch(employeesProvider).value ?? const []).where((e) => e.id == id).firstOrNull;
    if (e == null) return const Scaffold();
    final entries = ref.watch(staffLedgerProvider)[id] ?? const [];
    final open = entries.where((s) => s.outstanding > 0).toList();
    final notes = entries.where((s) => s.entry.kind == StaffEntryKind.note);
    final closed = entries.where((s) => s.outstanding <= 0 && s.entry.kind != StaffEntryKind.note);
    final balance = staffBalance(entries);
    final history = [
      for (final s in entries)
        for (final x in s.settlements) (s.entry, x),
    ]..sort((a, b) => b.$2.date.compareTo(a.$2.date));

    Widget entryTile(StaffEntryStatus s) => ListTile(
          title: Text('${s.entry.kind.label} · ${s.entry.kind.arabic}'),
          subtitle: Text([
            shortDate(s.entry.date),
            if (s.outstanding != s.entry.amount && s.outstanding > 0) 'of ${formatMoney(s.entry.amount, e.currency)}',
            if (s.entry.note.isNotEmpty) s.entry.note,
          ].join(' · ')),
          trailing: RowMoney(formatMoney(s.outstanding > 0 ? s.outstanding : s.entry.amount, e.currency)),
          onTap: () => showSheet(context, SettleSheet(e, s)),
        );

    return Scaffold(
      appBar: AppBar(title: Text(e.name), actions: [
        IconButton(
            tooltip: 'Edit employee',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final deleted = await showSheet<bool>(context, EmployeeSheet(edit: e));
              if (deleted == true && context.mounted) Navigator.pop(context);
            }),
      ]),
      body: ListView(padding: pagePadding, children: [
        BalanceCard(
          label: [if (e.role.isNotEmpty) e.role, if (e.phone.isNotEmpty) e.phone].join(' · ').ifEmpty('Balance'),
          value: balanceText(balance, e.currency),
          stats: [('Salary', formatMoney(e.salary, e.currency))],
        ),
        if (e.note.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 0), child: Text(e.note)),
        gap,
        Row(spacing: 12, children: [
          Expanded(
              child: FilledButton.icon(
                  onPressed: () => showSheet(context, StaffEntrySheet(e)),
                  icon: const Icon(Icons.add),
                  label: const Text('Add entry'))),
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: () => showSheet(context, PayrollSheet(e, open)),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Run payroll'))),
        ]),
        Section('Open', children: [
          if (open.isEmpty) const EmptyHint('Nothing outstanding.'),
          for (final s in open) entryTile(s),
        ]),
        if (notes.isNotEmpty)
          Section('Payroll notes', children: [
            for (final s in notes)
              ListTile(
                title: Text(s.entry.note),
                subtitle: Text([
                  shortDate(s.entry.date),
                  if (s.entry.amount > 0) formatMoney(s.entry.amount, e.currency),
                ].join(' · ')),
                trailing: IconButton(
                    tooltip: 'Delete note',
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () async {
                      if (await confirm(context, 'Delete this note?', s.entry.note)) {
                        await ref.read(hrProvider).deleteEntry(s.entry);
                      }
                    }),
              ),
          ]),
        if (history.isNotEmpty)
          Section('Settlement history', children: [
            for (final (entry, x) in history)
              ListTile(
                title: Text('${entry.kind.label}: ${x.method.label}'),
                subtitle: Text([shortDate(x.date), if (x.note.isNotEmpty) x.note].join(' · ')),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  RowMoney(formatMoney(x.amount, e.currency)),
                  IconButton(
                      tooltip: 'Undo settlement',
                      icon: const Icon(Icons.undo, size: 20),
                      onPressed: () async {
                        if (await confirm(context, 'Undo this settlement?',
                            'The amount becomes outstanding again and any transaction it made is deleted.',
                            action: 'Undo')) {
                          await ref.read(hrProvider).undoSettlement(x);
                        }
                      }),
                ]),
              ),
          ]),
        if (closed.isNotEmpty) Section('Settled', children: [for (final s in closed) entryTile(s)]),
      ]),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

class EmployeeSheet extends ConsumerStatefulWidget {
  const EmployeeSheet({super.key, this.edit});
  final Employee? edit;
  @override
  ConsumerState<EmployeeSheet> createState() => _EmployeeSheetState();
}

class _EmployeeSheetState extends ConsumerState<EmployeeSheet> {
  late final e = widget.edit;
  late String _currency = e?.currency ?? ref.read(settingsProvider).baseCurrency;
  late final _name = TextEditingController(text: e?.name);
  late final _role = TextEditingController(text: e?.role);
  late final _phone = TextEditingController(text: e?.phone);
  late final _salary = TextEditingController(text: e == null || e!.salary == 0 ? '' : moneyToInput(e!.salary, e!.currency));
  late final _note = TextEditingController(text: e?.note);

  @override
  void dispose() {
    for (final c in [_name, _role, _phone, _salary, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: e == null ? 'New employee' : e!.archived ? 'Restore employee' : 'Edit employee',
        saveLabel: e?.archived ?? false ? 'Restore' : 'Save',
        onSave: () => ref.read(hrProvider).saveEmployee(EmployeesCompanion(
              id: e == null ? const Value.absent() : Value(e!.id),
              workspaceId: Value(ref.workspaceId),
              name: Value(readText(_name, 'name')),
              role: Value(_role.text.trim()),
              phone: Value(_phone.text.trim()),
              salary: Value(readMoney(_salary, _currency, allowZero: true, name: 'salary')),
              currency: Value(_currency),
              note: Value(_note.text.trim()),
              archived: const Value(false),
            )),
        onDelete: e == null
            ? null
            : () async {
                if (!await confirm(context, 'Remove ${e!.name}?',
                    'If they have ledger entries they are archived instead, and their history stays.',
                    action: 'Remove')) {
                  return false;
                }
                final deleted = await ref.read(hrProvider).removeEmployee(e!);
                if (context.mounted) Navigator.pop(context, deleted);
                return false;
              },
        children: [
          TextInput(_name, 'Name'),
          TextInput(_role, 'Job title'),
          TextInput(_phone, 'Phone', keyboard: TextInputType.phone),
          Row(children: [
            Expanded(child: MoneyField(_salary, _currency, label: 'Monthly salary')),
            const SizedBox(width: 8),
            SizedBox(width: 104, child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
          ]),
          TextInput(_note, 'Note', lines: 3),
        ],
      );
}

class StaffEntrySheet extends ConsumerStatefulWidget {
  const StaffEntrySheet(this.employee, {super.key});
  final Employee employee;
  @override
  ConsumerState<StaffEntrySheet> createState() => _StaffEntrySheetState();
}

class _StaffEntrySheetState extends ConsumerState<StaffEntrySheet> {
  final _amount = TextEditingController(), _note = TextEditingController();
  StaffEntryKind _kind = StaffEntryKind.advance;
  DateTime _date = DateTime.now();
  late int? _account =
      (ref.read(accountsProvider).value ?? const []).where((a) => !a.archived).firstOrNull?.id;

  static const _help = {
    StaffEntryKind.advance: 'Cash given now, taken back from salary or repaid.',
    StaffEntryKind.custody: 'Company cash they hold, cleared with receipts or returned.',
    StaffEntryKind.deduction: 'An amount to take from their next salary.',
    StaffEntryKind.reimbursement: 'They paid for the company. You owe them.',
    StaffEntryKind.note: 'A reminder for payroll. It does not change their balance.',
  };

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.employee;
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final movesCash = _kind == StaffEntryKind.advance || _kind == StaffEntryKind.custody;
    final isNote = _kind == StaffEntryKind.note;
    return FormSheet(
      title: 'New entry for ${e.name}',
      onSave: () => ref.read(hrProvider).addEntry(e, _kind, readMoney(_amount, e.currency, allowZero: isNote),
          account: movesCash ? accounts.where((a) => a.id == _account).firstOrNull : null,
          date: _date,
          note: _note.text,
          rates: ref.read(ratesProvider)),
      children: [
        Wrap(spacing: 8, children: [
          for (final k in StaffEntryKind.values)
            ChoiceChip(
                showCheckmark: false,
                label: Text('${k.label} · ${k.arabic}'),
                selected: k == _kind,
                onSelected: (_) => setState(() => _kind = k)),
        ]),
        Text(_help[_kind]!, style: Theme.of(context).textTheme.bodySmall),
        MoneyField(_amount, e.currency, label: isNote ? 'Amount (optional)' : 'Amount', large: true),
        if (movesCash)
          Picker<int?>(
              label: 'Paid from',
              value: _account,
              items: {null: 'Do not change any balance', ...accountItems(accounts)},
              onChanged: (v) => setState(() => _account = v)),
        DateField(_date, (d) => setState(() => _date = d)),
        TextInput(_note, 'Note', lines: 3),
      ],
    );
  }
}

class SettleSheet extends ConsumerStatefulWidget {
  const SettleSheet(this.employee, this.status, {super.key});
  final Employee employee;
  final StaffEntryStatus status;
  @override
  ConsumerState<SettleSheet> createState() => _SettleSheetState();
}

class _SettleSheetState extends ConsumerState<SettleSheet> {
  late final _entry = widget.status.entry;
  late final _amount = TextEditingController(text: moneyToInput(widget.status.outstanding, widget.employee.currency));
  final _note = TextEditingController();
  late SettlementMethod _method =
      _entry.kind == StaffEntryKind.custody ? SettlementMethod.receipts : SettlementMethod.cash;
  DateTime _date = DateTime.now();
  late int? _account =
      (ref.read(accountsProvider).value ?? const []).where((a) => !a.archived).firstOrNull?.id;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.employee;
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final open = widget.status.outstanding > 0;
    return FormSheet(
      title: '${_entry.kind.label} · ${formatMoney(_entry.amount, e.currency)}',
      saveLabel: open ? 'Settle' : 'Close',
      onSave: () async {
        if (!open) return;
        await ref.read(hrProvider).settle(e, _entry, readMoney(_amount, e.currency), _method,
            account: _method == SettlementMethod.cash ? accounts.where((a) => a.id == _account).firstOrNull : null,
            date: _date,
            note: _note.text,
            rates: ref.read(ratesProvider));
      },
      onDelete: () async {
        if (!await confirm(context, 'Delete this entry?',
            'Its settlements and the transactions they made are deleted too, and balances change back.')) {
          return false;
        }
        await ref.read(hrProvider).deleteEntry(_entry);
        return true;
      },
      children: [
        Text([shortDate(_entry.date), if (_entry.note.isNotEmpty) _entry.note].join(' · ')),
        if (!open)
          const Text('Fully settled.')
        else ...[
          Wrap(spacing: 8, children: [
            for (final m in SettlementMethod.values)
              // Receipts only make sense for company cash the employee holds.
              if (m != SettlementMethod.receipts || _entry.kind == StaffEntryKind.custody)
                ChoiceChip(
                    showCheckmark: false, label: Text(m.label), selected: m == _method, onSelected: (_) => setState(() => _method = m)),
          ]),
          MoneyField(_amount, e.currency),
          if (_method == SettlementMethod.cash)
            Picker<int?>(
                label: _entry.kind == StaffEntryKind.reimbursement ? 'Paid from' : 'Received into',
                value: _account,
                items: {null: 'Do not change any balance', ...accountItems(accounts)},
                onChanged: (v) => setState(() => _account = v)),
          DateField(_date, (d) => setState(() => _date = d)),
          TextInput(_note, 'Note'),
        ],
      ],
    );
  }
}

class PayrollSheet extends ConsumerStatefulWidget {
  const PayrollSheet(this.employee, this.open, {super.key});
  final Employee employee;
  final List<StaffEntryStatus> open;
  @override
  ConsumerState<PayrollSheet> createState() => _PayrollSheetState();
}

class _PayrollSheetState extends ConsumerState<PayrollSheet> {
  late final _salary = TextEditingController(
      text: widget.employee.salary == 0 ? '' : moneyToInput(widget.employee.salary, widget.employee.currency));
  late final _note = TextEditingController(text: 'Salary ${DateFormat.yMMMM().format(DateTime.now())}');

  /// Custody is company cash still in use, so it starts unticked.
  late final _ticked = {
    for (final s in widget.open) if (s.entry.kind != StaffEntryKind.custody) s.entry.id,
  };
  DateTime _date = DateTime.now();
  late int? _account =
      (ref.read(accountsProvider).value ?? const []).where((a) => !a.archived).firstOrNull?.id;

  List<(StaffEntry, int)> get _lines =>
      [for (final s in widget.open) if (_ticked.contains(s.entry.id)) (s.entry, s.outstanding)];

  @override
  void dispose() {
    _salary.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.employee;
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final net = HrRepository.netPay(parseMoney(_salary.text, e.currency) ?? 0, _lines);
    final text = Theme.of(context).textTheme;
    return FormSheet(
      title: 'Payroll for ${e.name}',
      saveLabel: 'Pay ${formatMoney(net < 0 ? 0 : net, e.currency)}',
      onSave: () => ref.read(hrProvider).runPayroll(e, readMoney(_salary, e.currency, name: 'salary'), _lines,
          account: accounts.where((a) => a.id == _account).firstOrNull ?? (throw RuleException('Choose an account.')),
          date: _date,
          note: _note.text,
          rates: ref.read(ratesProvider)),
      children: [
        MoneyField(_salary, e.currency, label: 'Salary', onChanged: (_) => setState(() {})),
        for (final s in widget.open)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text('${s.entry.kind.label} · ${s.entry.kind.arabic}'),
            subtitle: Text([shortDate(s.entry.date), if (s.entry.note.isNotEmpty) s.entry.note].join(' · ')),
            secondary: RowMoney(formatMoney(-s.entry.kind.sign * s.outstanding, e.currency, sign: true)),
            value: _ticked.contains(s.entry.id),
            onChanged: (on) => setState(() => on! ? _ticked.add(s.entry.id) : _ticked.remove(s.entry.id)),
          ),
        Row(children: [
          Expanded(child: Text('Net pay', style: text.titleMedium)),
          Text(formatMoney(net, e.currency), style: text.titleLarge),
        ]),
        Picker<int?>(
            label: 'Paid from',
            value: _account,
            items: accountItems(accounts),
            onChanged: (v) => setState(() => _account = v)),
        DateField(_date, (d) => setState(() => _date = d)),
        TextInput(_note, 'Note'),
      ],
    );
  }
}
