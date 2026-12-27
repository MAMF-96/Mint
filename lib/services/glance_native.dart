import 'package:flutter/services.dart';

/// Widgets, the flip sensor, encryption and the backup folder. See Glance.kt.
abstract final class GlanceNative {
  static const _channel = MethodChannel('mint/glance');

  /// Replaces what the home-screen widgets show with this JSON.
  static Future<void> push(String json) => _channel.invokeMethod('push', json);

  /// The tab a widget was tapped for, once.
  static Future<String?> takeTab() => _channel.invokeMethod<String>('takeTab');

  /// Calls [onFlip] when the phone is laid face down, until called with null.
  /// False when the phone has no motion sensor.
  static Future<bool> watchFlip(Future<void> Function()? onFlip) async {
    _channel.setMethodCallHandler(onFlip == null ? null : (_) => onFlip());
    return await _channel.invokeMethod<bool>('watchFlip', onFlip != null) ?? false;
  }

  /// AES-256-GCM with a key from PBKDF2-HMAC-SHA256. Fails with the code
  /// "bad" when the passphrase is wrong or the data or [header] was changed.
  static Future<Uint8List> crypt({
    required bool encrypt,
    required String passphrase,
    required Uint8List header,
    required Uint8List salt,
    required int iterations,
    required Uint8List nonce,
    required Uint8List data,
  }) async =>
      (await _channel.invokeMethod<Uint8List>('crypt', {
        'encrypt': encrypt, 'passphrase': passphrase, 'header': header, 'salt': salt, 'iterations': iterations, //
        'nonce': nonce, 'data': data,
      }))!;

  /// Lets the user choose the folder for automatic backups. Its name, or null if cancelled.
  static Future<String?> pickFolder() => _channel.invokeMethod<String>('pickFolder');

  /// The name of the chosen folder. Null when there is none or access to it is gone.
  static Future<String?> folder() => _channel.invokeMethod<String>('folder');

  /// Saves a file there, then deletes all but the last [keep] files saved this way.
  static Future<void> writeBackup(String name, Uint8List data, {required int keep}) =>
      _channel.invokeMethod('writeBackup', {'name': name, 'data': data, 'keep': keep});
}
