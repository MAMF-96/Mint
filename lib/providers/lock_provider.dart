import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/auth_service.dart';
import '../services/native.dart';

final authProvider = Provider((ref) => AuthService());

enum LockStatus { loading, locked, unlocked, storageError }

class AppLock {
  const AppLock(this.status, {this.hasPin = false, this.biometrics = false});
  final LockStatus status;
  final bool hasPin, biometrics;
}

final lockProvider = NotifierProvider<LockNotifier, AppLock>(LockNotifier.new);

class LockNotifier extends Notifier<AppLock> {
  bool _suspended = false;

  @override
  AppLock build() {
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
      state = const AppLock(LockStatus.storageError);
    }
  }

  void onBackground() {
    if (state.hasPin && !_suspended && state.status == LockStatus.unlocked) {
      state = AppLock(LockStatus.locked, hasPin: true, biometrics: state.biometrics);
    }
  }

  /// Keeps the app unlocked while a system screen we opened (file picker,
  /// permission dialog) is in front.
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
