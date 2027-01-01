import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/tr.dart';
import 'models/brands.dart';
import 'providers/lock_provider.dart';
import 'providers/providers.dart';
import 'screens/draft_sheets.dart';
import 'screens/quick_entry_sheet.dart';
import 'services/logo_service.dart';
import 'widgets/common.dart';
import 'widgets/theme.dart';

/// Only the Add panel, over the phone's home screen. See AddActivity.kt.
class QuickAddApp extends ConsumerWidget {
  const QuickAddApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(hideAmountsProvider);
    final arabic = ref.watch(arabicProvider);
    // Android darkens what is behind.
    ThemeData theme(Brightness b) {
      final t = mintTheme(b);
      return t.copyWith(bottomSheetTheme: t.bottomSheetTheme.copyWith(modalBarrierColor: Colors.transparent));
    }

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: ThemeMode.values.byName(ref.watch(settingsProvider).themeMode),
      locale: Locale(arabic ? 'ar' : 'en'),
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorObservers: [_Sheets(() => _panel.currentState?._left())],
      home: _Panel(key: _panel),
    );
  }
}

final _panel = GlobalKey<_PanelState>();

/// Tells when a sheet closed.
class _Sheets extends NavigatorObserver {
  _Sheets(this.closed);
  final VoidCallback closed;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => closed();
}

class _Panel extends ConsumerStatefulWidget {
  const _Panel({super.key});
  @override
  ConsumerState<_Panel> createState() => _PanelState();
}

class _PanelState extends ConsumerState<_Panel> with WidgetsBindingObserver {
  static const _channel = MethodChannel('mint/panel');
  bool? _pin;
  bool _changed = false, _recorded = false, _closing = false;
  Timer? _timer;
  StreamSubscription<Object?>? _updates;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(logosProvider, (_, now) => ownLogos.value = readLogos(now), fireImmediately: true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _updates?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Riverpod pauses what nothing listens to, and [_open] waits for these.
    ref
      ..listen(settingsReadyProvider, (_, _) {})
      ..listen(categoriesProvider, (_, _) {})
      ..listen(historyProvider, (_, _) {});
    return const Scaffold(backgroundColor: Colors.transparent);
  }

  /// One that cannot be read counts as a PIN.
  Future<bool> _hasPin() async {
    try {
      return await ref.read(authProvider).hasPin();
    } catch (_) {
      return true;
    }
  }

  /// A PIN set in the app while this was left open.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.resumed && _pin == false && await _hasPin()) await _close();
  }

  Future<void> _open() async {
    try {
      await ref.read(settingsReadyProvider.future);
      await ref.read(categoriesProvider.future);
      await ref.read(historyProvider.future); // For the categories used most.
      final db = ref.read(dbProvider);
      _updates = db.tableUpdates().listen((tables) {
        _changed = true;
        if (tables.any((t) => t.table != db.settings.actualTableName)) _recorded = true;
      });
      final pin = _pin = await _hasPin();
      if (!mounted) return;
      showSheet<void>(context, pin ? DraftSheet(onOpenApp: () => _close(open: true)) : const QuickEntrySheet(shortcuts: false));
    } catch (_) {
      // The app says what is wrong with the data.
      await _close(open: true);
    }
  }

  /// A form can open another one as it closes.
  void _left() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 350), () {
      if (mounted && !Navigator.of(context).canPop()) _close();
    });
  }

  Future<void> _close({bool open = false}) async {
    if (_closing) return;
    _closing = true;
    final text = _pin == true && _changed
        ? 'Saved. Confirm it when you open Mint.'.tr()
        : _recorded ? 'Saved in Mint.'.tr() : null;
    // Not awaited: it waits for every stream, and Riverpod may have paused one. All is written by now.
    unawaited(ref.read(dbProvider).close());
    await _channel.invokeMethod<void>('close', {'text': text, 'changed': _changed, 'open': open});
  }
}
