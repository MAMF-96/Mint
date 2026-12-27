import 'package:flutter/services.dart';

typedef SmsMessage = ({String sender, String body, DateTime date});

/// The few Android calls that need Kotlin. See MainActivity.kt.
abstract final class Native {
  static const _channel = MethodChannel('mint/native');

  /// Asks for READ_SMS if needed. False when the user refuses.
  static Future<bool> requestSmsPermission() async => await _channel.invokeMethod<bool>('requestSms') ?? false;

  static Future<bool> hasSmsPermission() async => await _channel.invokeMethod<bool>('hasSms') ?? false;

  static Future<List<SmsMessage>> readSms(DateTime since) async {
    final rows = await _channel.invokeListMethod<Map>('readSms', since.millisecondsSinceEpoch) ?? [];
    return [
      for (final r in rows)
        (
          sender: r['sender'] as String? ?? '',
          body: r['body'] as String? ?? '',
          date: DateTime.fromMillisecondsSinceEpoch(r['date'] as int),
        ),
    ];
  }

  /// Hides the app from screenshots and the recent-apps preview.
  static Future<void> setSecure(bool on) => _channel.invokeMethod('setSecure', on);

  /// Milliseconds since the phone started, sleep included.
  static Future<int> uptime() async => (await _channel.invokeMethod<int>('uptime'))!;

  /// The picture at [path] as an upright JPEG, at most 1600 pixels a side.
  static Future<Uint8List> shrinkPhoto(String path) async => (await _channel.invokeMethod<Uint8List>('shrinkPhoto', path))!;

  /// True once if the app was opened from the widget or the "Add" shortcut.
  static Future<bool> takeAddRequest() async => await _channel.invokeMethod<bool>('takeAddRequest') ?? false;
}
