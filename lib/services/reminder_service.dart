import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/reports.dart';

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

  Future<void> cancelAll() => _queued(_cancel);

  Future<void> _cancel() async {
    await _init();
    await _plugin.cancelAllPendingNotifications();
  }

  /// Replaces all reminders: 9:00 the day before and on the day,
  /// and two weeks before a warranty ends.
  Future<void> schedule(List<Upcoming> items, DateTime now) => _queued(() => _schedule(items, now));

  Future<void> _schedule(List<Upcoming> items, DateTime now) async {
    await _cancel();
    var id = 0;
    for (final item in items) {
      for (final (daysBefore, label) in [
        // Time to use a warranty before it ends.
        if (item.kind == UpcomingKind.warranty) (14, 'in two weeks'),
        (1, 'tomorrow'),
        (0, 'today'),
      ]) {
        final at = DateTime(item.date.year, item.date.month, item.date.day - daysBefore, 9);
        if (!at.isAfter(now)) continue;
        // shortcut: 100 alarms at most (Android caps an app at 500); refreshed on every launch.
        if (id >= 100) return;
        await _plugin.zonedSchedule(
          id: id++,
          title: item.title,
          // No amount: reminders can show on the lock screen.
          body: item.kind == UpcomingKind.warranty ? 'Ends $label' : item.incoming ? 'Expected $label' : 'Due $label',
          scheduledDate: tz.TZDateTime.from(at, tz.UTC),
          notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails('due', 'Due dates',
                  channelDescription: 'Bills, installments and debts',
                  // Names people and shops. "private" hides them only if the phone is set to hide sensitive content.
                  visibility: NotificationVisibility.secret)),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    }
  }
}
