import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/tr.dart';
import '../repositories/settings_repository.dart';

/// New bank messages and payment notifications. See Capture.kt.
abstract final class CaptureNative {
  static const _channel = MethodChannel('mint/capture');

  static Future<void> configure(AppSettings s, List<String> keywords) => _channel.invokeMethod('configure', {
        'liveSms': s.smsImport && (s.liveSms || s.autoSms),
        'alerts': s.liveSms,
        'notifications': s.notificationImport,
        'keywords': keywords,
        'blocked': s.blockedApps.keys.toList(),
        // The alert is shown while the app is closed, so Android keeps its text.
        'title': 'New bank message'.tr(),
        'text': 'Tap to add it.'.tr(),
        'auto': s.smsImport && s.autoSms,
        'addedTitle': 'Mint recorded a bank message'.tr(),
        'addedText': 'Tap to open Mint.'.tr(),
        'channel': 'Bank messages'.tr(),
      });

  /// Calls [arrived] with the text of a bank SMS that came within some minutes while the app is alive, and
  /// [changed] after one was recorded while it was not.
  static void listen({required Future<Arrival> Function(String body, int minutes) arrived, required void Function() changed}) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'arrived') return await answer(call.arguments as Map, arrived);
        if (call.method == 'changed') changed();
        return null;
      });

  /// What [arrived] made of a message from Capture.kt, in the form it reads.
  static Future<Map<String, String>> answer(Map message, Future<Arrival> Function(String body, int minutes) arrived) async {
    final a = await arrived(message['text'] as String, message['minutes'] as int);
    return {'outcome': a.outcome.name, 'title': a.title, 'text': a.text};
  }

  /// Asks to be told when an SMS arrives. False when the user refuses.
  static Future<bool> requestLiveSms() async => await _channel.invokeMethod<bool>('requestLiveSms') ?? false;
  static Future<bool> hasLiveSms() async => await _channel.invokeMethod<bool>('hasLiveSms') ?? false;

  /// True once if the app was opened from the "New bank message" alert.
  static Future<bool> takeReviewRequest() async => await _channel.invokeMethod<bool>('takeReviewRequest') ?? false;

  static Future<bool> hasNotificationAccess() async =>
      await _channel.invokeMethod<bool>('hasNotificationAccess') ?? false;

  /// Opens Android's notification access page and waits until the user is back.
  static Future<void> openNotificationAccess() async {
    final back = Completer<void>();
    final lifecycle = AppLifecycleListener(onResume: () => back.isCompleted ? null : back.complete());
    try {
      await _channel.invokeMethod('openNotificationAccess');
      await back.future;
    } finally {
      lifecycle.dispose();
    }
  }

  /// Payment notifications kept since the last time, each a line of JSON.
  static Future<List<String>> readNotifications() async =>
      await _channel.invokeListMethod<String>('readNotifications') ?? const [];
  static Future<void> forgetNotifications(List<String> lines) =>
      _channel.invokeMethod('forgetNotifications', lines);
}
