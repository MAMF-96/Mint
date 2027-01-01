import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/tr.dart';
import '../repositories/settings_repository.dart';
import '../widgets/theme.dart';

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

  /// Lets [repository] record a bank SMS that came while the app is alive, or answer a button, and calls
  /// [changed] after one was recorded while it was not.
  static void listen({required SettingsRepository Function() repository, required void Function() changed, required void Function() newDay}) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'arrived' && (call.arguments as Map)['widgets'] == true) {
          // The app keeps the widgets right itself. It only has to hear of a new day.
          newDay();
          return null;
        }
        if (call.method == 'arrived') return await answer(call.arguments as Map, repository());
        if (call.method == 'changed') changed();
        return null;
      });

  /// What became of a message, or of a button tapped, from Capture.kt, in the form it reads.
  static Future<Map<String, Object?>> answer(Map message, SettingsRepository repository) async {
    final a = message['answer'] == null
        ? await repository.recordArrived(message['text'] as String, minutes: message['minutes'] as int)
        : await repository.answerTracked(message['txn'] as int, message['answer'] as String);
    return {
      'outcome': a.outcome.name, 'title': a.title, 'text': a.text, 'txn': a.txn, 'about': a.about, //
      'actions': [
        for (final x in a.actions) {'id': x.id, 'label': x.icon == null ? x.label : '${(categoryEmoji[x.icon] ?? categoryEmoji['other']!).$1} ${x.label}'},
      ],
    };
  }

  /// Asks to be told when an SMS arrives. False when the user refuses.
  static Future<bool> requestLiveSms() async => await _channel.invokeMethod<bool>('requestLiveSms') ?? false;
  static Future<bool> hasLiveSms() async => await _channel.invokeMethod<bool>('hasLiveSms') ?? false;

  /// True once if the app was opened from the "New bank message" alert.
  static Future<bool> takeReviewRequest() async => await _channel.invokeMethod<bool>('takeReviewRequest') ?? false;

  /// The transaction whose notification opened the app, once.
  static Future<int?> takeTracked() => _channel.invokeMethod<int>('takeTracked');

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
