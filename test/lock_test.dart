import 'package:material_ui/material_ui.dart';
import 'package:mint/providers/providers.dart';
import 'package:mint/screens/home_shell.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/providers/lock_provider.dart';
import 'package:mint/services/auth_service.dart';

class _FakeAuth extends AuthService {
  _FakeAuth({this.broken = false});
  final bool broken;
  @override
  Future<bool> hasPin() async => broken ? throw PlatformException(code: 'keystore') : true;
  @override
  Future<bool> biometricsOn() async => false;
  @override
  Future<void> setPin(String pin) async {}
}

void main() {
  testWidgets('data that cannot be opened says so instead of loading for ever', (tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [
      workspaceProvider.overrideWithValue(null),
      openErrorProvider.overrideWithValue('disk full'),
    ], child: const MaterialApp(home: HomeShell())));
    expect(find.textContaining('Do not uninstall Mint'), findsOneWidget);
  });

  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  bool? secure;
  var uptime = 0;

  setUp(() {
    secure = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('mint/native'), (call) async {
      if (call.method == 'setSecure') secure = call.arguments as bool;
      return call.method == 'uptime' ? uptime : null;
    });
  });

  void go(List<AppLifecycleState> states) => states.forEach(binding.handleAppLifecycleStateChanged);
  void leave() => go([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
  void comeBack() => go([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);

  Future<(ProviderContainer, LockNotifier)> start({bool broken = false}) async {
    go([AppLifecycleState.resumed]);
    final container = ProviderContainer(overrides: [authProvider.overrideWithValue(_FakeAuth(broken: broken))]);
    addTearDown(container.dispose);
    final lock = container.read(lockProvider.notifier);
    await pumpEventQueue();
    return (container, lock);
  }

  for (final (name, away, status) in [
    ('a short visit to a picker keeps the app open', const Duration(seconds: 60), LockStatus.unlocked),
    ('a long visit to a picker locks the app', const Duration(seconds: 61), LockStatus.locked),
    ('a clock moved back during a picker locks the app', const Duration(hours: -1), LockStatus.locked),
  ]) {
    test(name, () async {
      final (container, lock) = await start();
      lock.unlock();
      var time = DateTime(2026);
      lock.now = () => time;
      // The picked file still arrives, whether or not the app locked.
      final picked = await lock.whileAway(() async {
        leave();
        lock.onBackground();
        time = time.add(away);
        comeBack();
        return 'file';
      });
      expect(picked, 'file');
      expect(container.read(lockProvider).status, status);
    });
  }

  test('a picker that ends in the background still locks on a late return', () async {
    final (container, lock) = await start();
    lock.unlock();
    var time = DateTime(2026);
    lock.now = () => time;
    await lock.whileAway(() async {
      leave();
      lock.onBackground();
    });
    time = time.add(const Duration(hours: 1));
    comeBack();
    expect(container.read(lockProvider).status, LockStatus.locked);
  });

  test('unreadable PIN storage locks again and allows a new PIN', () async {
    final (container, lock) = await start(broken: true);
    AppLock state() => container.read(lockProvider);
    expect(state().status, LockStatus.storageError);
    expect(secure, isTrue);

    lock.unlock();
    // False, so Settings does not ask for a PIN nobody can check.
    expect(state().hasPin, isFalse);
    lock.onBackground();
    // Not "locked": that screen offers only the unreadable PIN.
    expect(state().status, LockStatus.storageError);

    lock.unlock();
    await lock.setPin('1234');
    lock.onBackground();
    expect(state().status, LockStatus.locked);
  });

  test('the wait after wrong PINs follows uptime and starts again after a reboot', () async {
    FlutterSecureStorage.setMockInitialValues({'failures': '5', 'lockedUntil': '1030000'});
    final auth = AuthService();
    uptime = 1010000;
    expect(await auth.lockedFor(), const Duration(seconds: 20));
    uptime = 5000; // Rebooted.
    expect(await auth.lockedFor(), const Duration(seconds: 30));
    uptime = 15000;
    expect(await auth.lockedFor(), const Duration(seconds: 20));
    uptime = 35000;
    expect(await auth.lockedFor(), Duration.zero);
  });
}
