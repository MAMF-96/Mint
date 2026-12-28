import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

import '../l10n/tr.dart';
import 'native.dart';

/// PBKDF2-HMAC-SHA256, first block only (32 bytes).
Uint8List pbkdf2(String secret, List<int> salt, int iterations) {
  final mac = Hmac(sha256, utf8.encode(secret));
  var u = mac.convert([...salt, 0, 0, 0, 1]).bytes;
  final out = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = mac.convert(u).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return out;
}

/// Wait after [failures] wrong PINs in a row: none for 4, then 30s, doubling to 1h.
Duration lockoutFor(int failures) =>
    failures < 5 ? Duration.zero : Duration(seconds: min(3600, 30 * pow(2, min(failures - 5, 10)).toInt()));

/// PIN hash and attempt counter, kept in Android Keystore-backed storage and
/// never in the database or in backups.
class AuthService {
  // Do not wipe on a Keystore error: that would silently remove the lock.
  static const _store = FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: false));
  static const _iterations = 60000;
  final _local = LocalAuthentication();

  Future<bool> hasPin() async => await _store.read(key: 'pin') != null;
  Future<bool> biometricsOn() async => await _store.read(key: 'biometrics') == 'true';
  Future<void> setBiometrics(bool on) => _store.write(key: 'biometrics', value: '$on');

  Future<void> setPin(String pin) async {
    final random = Random.secure();
    final salt = List.generate(16, (_) => random.nextInt(256));
    final hash = await _hash(pin, salt);
    await _store.write(key: 'pin', value: '${base64.encode(salt)}:${base64.encode(hash)}');
    await _clearFailures();
  }

  // Separate so the isolate closure captures only these two arguments.
  static Future<Uint8List> _hash(String pin, List<int> salt) =>
      Isolate.run(() => pbkdf2(pin, salt, _iterations));

  Future<void> removePin() async {
    await _store.delete(key: 'biometrics');
    await _store.delete(key: 'pin');
  }

  Future<Duration> lockedFor() async {
    final until = int.tryParse(await _store.read(key: 'lockedUntil') ?? '');
    if (until == null) return Duration.zero;
    final left = Duration(milliseconds: until - await Native.uptime());
    if (left <= Duration.zero) return Duration.zero;
    final wait = lockoutFor(await _failures());
    if (left <= wait) return left;
    // More than the whole wait: uptime started again with a reboot, so the wait does too.
    await _startWait(wait);
    return wait;
  }

  Future<int> _failures() async => int.tryParse(await _store.read(key: 'failures') ?? '') ?? 0;

  // In uptime, because the user can move the phone's date forward.
  Future<void> _startWait(Duration wait) async =>
      _store.write(key: 'lockedUntil', value: '${await Native.uptime() + wait.inMilliseconds}');

  Future<bool> checkPin(String pin) async {
    if (await lockedFor() > Duration.zero) return false;
    final stored = (await _store.read(key: 'pin'))?.split(':');
    if (stored == null) return false;
    // Counted before checking, so killing the app mid-check gains nothing.
    final failures = await _failures() + 1;
    await _store.write(key: 'failures', value: '$failures');
    final wait = lockoutFor(failures);
    if (wait > Duration.zero) await _startWait(wait);
    final salt = base64.decode(stored[0]), expected = base64.decode(stored[1]);
    final hash = await _hash(pin, salt);
    var diff = 0;
    for (var i = 0; i < hash.length; i++) {
      diff |= hash[i] ^ expected[i];
    }
    if (diff == 0) {
      await _clearFailures();
      return true;
    }
    return false;
  }

  Future<void> _clearFailures() async {
    await _store.delete(key: 'failures');
    await _store.delete(key: 'lockedUntil');
  }

  Future<bool> biometricsAvailable() async =>
      await _local.canCheckBiometrics && (await _local.getAvailableBiometrics()).isNotEmpty;

  /// [allowDeviceCredential] also accepts the phone's own PIN or pattern.
  Future<bool> authenticate({bool allowDeviceCredential = false}) async {
    try {
      return await _local.authenticate(
          localizedReason: 'Unlock Mint'.tr(),
          authMessages: [
            AndroidAuthMessages(
                signInTitle: 'Authentication required'.tr(), signInHint: 'Verify identity'.tr(), cancelButton: 'Cancel'.tr()),
          ],
          biometricOnly: !allowDeviceCredential);
    } on LocalAuthException {
      return false; // Cancelled or unavailable: the PIN pad stays on screen.
    }
  }
}
