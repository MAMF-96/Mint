import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/tr.dart';
import '../repositories/settings_repository.dart';

/// New bank messages and payment notifications. See Capture.kt.
abstract final class CaptureNative {
  static const _channel = MethodChannel('mint/capture');

  static Future<void> configure(AppSettings s) => _channel.invokeMethod('configure', {
        'liveSms': s.smsImport && s.liveSms,
        'notifications': s.notificationImport,
        'blocked': s.blockedApps.keys.toList(),
        // The alert is shown while the app is closed, so Android keeps its text.
        'title': 'New bank message'.tr(),
        'text': 'Tap to add it.'.tr(),
        'channel': 'Bank messages'.tr(),
      });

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
