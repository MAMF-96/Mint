import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/tr.dart';
import '../models/reports.dart';

typedef ReminderPlan = ({List<Upcoming> items, int minutes, int daysBefore, int? weeklyDay});

typedef Note = ({DateTime at, String title, String body});

/// What to schedule after [now]: each due date, some days before and on the day,
/// two weeks before a warranty ends, and the weekly note.
List<Note> scheduledNotes(ReminderPlan plan, DateTime now) {
  DateTime at(DateTime d, int daysBefore) => DateTime(d.year, d.month, d.day - daysBefore, 0, plan.minutes);
  final due = <Note>[
    for (final item in plan.items)
      // Time to use a warranty before it ends.
      for (final days in {if (item.kind == UpcomingKind.warranty) 14, plan.daysBefore, 0})
        (
          at: at(item.date, days),
          title: item.title.tr(),
          // No amount: reminders can show on the lock screen.
          body: switch (item) {
            Upcoming(kind: UpcomingKind.warranty) => _when(days, 'Ends today', 'Ends tomorrow', 'Ends in {n} days'),
            Upcoming(incoming: true) => _when(days, 'Expected today', 'Expected tomorrow', 'Expected in {n} days'),
            _ => _when(days, 'Due today', 'Due tomorrow', 'Due in {n} days'),
          },
        ),
  ].where((n) => n.at.isAfter(now)).toList()
    ..sort((a, b) => a.at.compareTo(b.at));
  return [
    // About a month. After that the user has stopped opening Mint, so it stops too.
    if (plan.weeklyDay case final day?)
      for (var w = 0; w < 5; w++)
        if (at(now, -((day - now.weekday) % 7 + 7 * w)) case final time when time.isAfter(now))
          (at: time, title: 'Your week is ready'.tr(), body: 'Open Mint to see how it went.'.tr()),
    // shortcut: 100 alarms at most (Android caps an app at 500); refreshed on every launch.
    ...due.take(100),
  ];
}

String _when(int days, String today, String tomorrow, String later) =>
    days == 0 ? today.tr() : trCount(days, tomorrow, later);

enum Alert {
  budget('Budget alert'),
  runOut('Your money may run out'),
  card('A card is almost full'),
  posted('Added for you');

  const Alert(this.title);
  final String title;
}

/// Local notifications through Android's AlarmManager. No push service.
class ReminderService {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;

  Future<void> _init() => _ready ??= _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('ic_notification')));

  Future<bool> requestPermission() async {
    await _init();
    return await _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission() ??
        false;
  }

  Future<bool> hasPermission() async =>
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.areNotificationsEnabled() ??
      false;

  // One change at a time, so an older schedule never lands on a newer one.
  Future<void> _last = Future.value();
  Future<void> _queued(Future<void> Function() action) =>
      _last = _last.catchError((_) {}).then((_) => action());

  Future<void> _cancel() async {
    await _init();
    await _plugin.cancelAllPendingNotifications();
  }

  /// Replaces everything scheduled. Android keeps it through a restart: see
  /// ScheduledNotificationBootReceiver in the manifest.
  Future<void> schedule(ReminderPlan plan, DateTime now) => _queued(() async {
        await _cancel();
        for (final (id, n) in scheduledNotes(plan, now).indexed) {
          await _plugin.zonedSchedule(
            id: id,
            title: n.title,
            body: n.body,
            scheduledDate: tz.TZDateTime.from(n.at, tz.UTC),
            notificationDetails: _details('due', 'Due dates'.tr(), 'Bills, installments and debts'.tr()),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          );
        }
      });

  /// Shows [alert] now, in place of an earlier one of its kind.
  Future<void> show(Alert alert, String body) => _queued(() async {
        await _init();
        await _plugin.show(
            id: 200 + alert.index,
            title: alert.title.tr(),
            body: body,
            notificationDetails: _details('alerts', 'Alerts'.tr(), 'Budgets, cards and money running out'.tr()));
      });

  static NotificationDetails _details(String id, String name, String description) => NotificationDetails(
      android: AndroidNotificationDetails(id, name,
          channelDescription: description,
          // Names people and shops. "private" hides them only if the phone is set to hide sensitive content.
          visibility: NotificationVisibility.secret));
}
