import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../providers/lock_provider.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import 'settings_screen.dart';

/// Every notification Mint can give, each with its own switch.
class AlertsScreen extends ConsumerWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final dao = ref.read(dbProvider).settingsDao;
    final service = ref.read(reminderProvider);

    Widget toggle(String key, String title, String text, bool value, {String on = 'true', String off = 'false'}) => SwitchListTile(
          title: Text(title.tr()),
          subtitle: SwitchNote(text.tr(), on: value, allowed: service.hasPermission),
          value: value,
          onChanged: (v) => guarded(context, () async {
            if (v && !await ref.read(lockProvider.notifier).whileAway(service.requestPermission)) {
              throw RuleException('Allow notifications for Mint in your phone settings.'.tr());
            }
            // The app root schedules or clears notifications when this changes.
            await dao.put(key, v ? on : off);
          }),
        );
    Widget choice(String key, String label, int value, Map<int, String> items) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Picker<int>(
              label: label.tr(), value: value, items: items, onChanged: (v) => guarded(context, () => dao.put(key, '$v'))),
        );

    const week = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final time = TimeOfDay(hour: s.reminderMinutes ~/ 60, minute: s.reminderMinutes % 60);
    return Scaffold(
      appBar: AppBar(title: Text('Alerts'.tr())),
      body: ListView(padding: pagePadding, children: [
        Text('Alerts come from this phone only. They are hidden on the lock screen and never show an amount.'.tr()),
        Section('Reminders'.tr(), children: [
          toggle('reminders', 'Due date reminders', 'Bills, installments, cards and warranties', s.reminders),
          if (s.reminders)
            choice('reminderDays', 'First reminder', s.reminderDays, {
              0: 'Only on the day'.tr(),
              for (final d in {1, 2, 3, 5, 7, if (s.reminderDays > 0) s.reminderDays}.toList()..sort())
                d: trCount(d, '1 day before', '{n} days before'),
            }),
          toggle('weeklyDay', 'Your week is ready', 'Once a week, to look back at your spending', s.weeklyDay != null,
              on: '${DateTime.friday}', off: ''),
          if (s.weeklyDay case final day?)
            choice('weeklyDay', 'Day', day, {
              // The week starts on Saturday in Egypt.
              for (final d in const [6, 7, 1, 2, 3, 4, 5]) d: week[d - 1].tr(),
            }),
          ListTile(
            title: Text('Time'.tr()),
            subtitle: Text('For reminders and your week'.tr()),
            trailing: Text(time.format(context)),
            onTap: () => guarded(context, () async {
              final t = await showTimePicker(context: context, initialTime: time);
              if (t != null) await dao.put('reminderMinutes', '${t.hour * 60 + t.minute}');
            }),
          ),
        ]),
        Section('When something changes'.tr(), children: [
          toggle('budgetAlerts', 'Budgets', 'At its warning level and when it is used up, once a month each', s.budgetAlerts),
          toggle('runOutAlerts', 'Money running out', 'When Mint expects less than zero in the next 45 days', s.runOutAlerts),
          toggle('cardAlerts', 'Card limit', 'When 90% of a credit card is used', s.cardAlerts),
          toggle('postedAlerts', 'Automatic payments', 'When Mint records a planned payment by itself', s.postedAlerts),
        ]),
        gap,
        Text('Mint checks these when you open it.'.tr(), style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }
}
