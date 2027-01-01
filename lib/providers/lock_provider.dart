import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/auth_service.dart';
import '../services/native.dart';
import 'providers.dart';

final authProvider = Provider((ref) => AuthService());

enum LockStatus { loading, locked, unlocked, storageError }

class AppLock {
  const AppLock(this.status, {this.hasPin = false, this.biometrics = false});
  final LockStatus status;
  final bool hasPin, biometrics;
}

final lockProvider = NotifierProvider<LockNotifier, AppLock>(LockNotifier.new);

class LockNotifier extends Notifier<AppLock> {
  /// How long one of our own system screens may keep the app unlocked.
  static const _grace = Duration(seconds: 60);

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  bool _suspended = false;

  /// When the app went behind a system screen we opened.
  DateTime? _leftAt;

  /// The PIN could not be read, so one may exist although hasPin is false.
  /// hasPin stays false: Settings must allow a new PIN without the old one.
  bool _broken = false;

  @override
  AppLock build() {
    // onShow comes before the first frame, so nothing is seen before the lock.
    final lifecycle = AppLifecycleListener(onShow: _onReturn);
    ref.onDispose(lifecycle.dispose);
    _load();
    return const AppLock(LockStatus.loading);
  }

  Future<void> _load() async {
    final auth = ref.read(authProvider);
    try {
      final hasPin = await auth.hasPin();
      state = AppLock(hasPin ? LockStatus.locked : LockStatus.unlocked,
          hasPin: hasPin, biometrics: hasPin && await auth.biometricsOn());
      await Native.setSecure(hasPin);
    } catch (_) {
      // Unreadable key storage must not open the app. The lock screen offers
      // the phone's own screen lock instead.
      _broken = true;
      state = const AppLock(LockStatus.storageError);
      await Native.setSecure(true);
    }
  }

  void onBackground() {
    if (_suspended) {
      _leftAt = now();
    } else {
      _lock();
    }
  }

  void _onReturn() {
    final left = _leftAt;
    _leftAt = null;
    if (left == null) return;
    final away = now().difference(left);
    // Negative when the phone's clock was moved back meanwhile.
    if (away.isNegative || away > _grace) _lock();
  }

  void _lock() {
    if (state.status != LockStatus.unlocked) return;
    if (_broken) {
      state = const AppLock(LockStatus.storageError);
    } else if (state.hasPin) {
      state = AppLock(LockStatus.locked, hasPin: true, biometrics: state.biometrics);
    }
  }

  /// Keeps the app unlocked while a system screen we opened (file picker,
  /// permission dialog) is in front, for a minute at most.
  Future<T> whileAway<T>(Future<T> Function() action) async {
    _suspended = true;
    try {
      return await action();
    } finally {
      _suspended = false;
    }
  }

  void unlock() => state = AppLock(LockStatus.unlocked, hasPin: state.hasPin, biometrics: state.biometrics);

  Future<void> setPin(String pin) async {
    await ref.read(authProvider).setPin(pin);
    _broken = false;
    state = AppLock(LockStatus.unlocked, hasPin: true, biometrics: state.biometrics);
    await Native.setSecure(true);
  }

  Future<void> removePin() async {
    await ref.read(authProvider).removePin();
    state = const AppLock(LockStatus.unlocked);
    await Native.setSecure(false);
  }

  Future<void> setBiometrics(bool on) async {
    await ref.read(authProvider).setBiometrics(on);
    state = AppLock(state.status, hasPin: state.hasPin, biometrics: on);
  }
}

/// Asks Android once to let Mint tell of each bank message it records. A no is kept.
Future<void> askForAlerts(WidgetRef ref) async {
  final s = ref.read(settingsProvider);
  if (!s.smsImport || !s.autoSms || !s.alertsUnasked) return;
  final allowed = await ref.read(lockProvider.notifier).whileAway(ref.read(reminderProvider).requestPermission);
  await ref.read(dbProvider).settingsDao.put('liveSms', '$allowed');
  await ref.read(captureProvider).applySettings();
}
