import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../providers/lock_provider.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';

String _tooMany(Duration wait) => trCount(
    wait.inSeconds + 1, 'Too many tries. Wait {n} seconds.', 'Too many tries. Wait {n} seconds.');

/// Covers the whole app while it is locked.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});
  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> with WidgetsBindingObserver {
  final _pin = TextEditingController();
  String? _error;
  bool _busy = false, _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoBiometrics());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pin.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _autoBiometrics();
  }

  // Only in front of the user, once per appearance: the prompt itself pauses
  // and resumes the app on some phones.
  DateTime? _lastPrompt;
  void _autoBiometrics() {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    if (_lastPrompt != null && DateTime.now().difference(_lastPrompt!) < const Duration(seconds: 3)) return;
    if (ref.read(lockProvider).biometrics) _authenticate();
  }

  Future<void> _authenticate({bool deviceCredential = false}) async {
    if (_asking) return;
    _asking = true;
    try {
      if (await ref.read(authProvider).authenticate(allowDeviceCredential: deviceCredential) && mounted) {
        ref.read(lockProvider.notifier).unlock();
      }
    } finally {
      _asking = false;
      _lastPrompt = DateTime.now();
    }
  }

  Future<void> _submit() async {
    if (_busy || _pin.text.isEmpty) return;
    setState(() => _busy = true);
    final auth = ref.read(authProvider);
    final ok = await auth.checkPin(_pin.text);
    if (!mounted) return;
    if (ok) return ref.read(lockProvider.notifier).unlock();
    final wait = await auth.lockedFor();
    if (!mounted) return;
    _pin.clear();
    setState(() {
      _busy = false;
      _error = wait > Duration.zero ? _tooMany(wait) : 'Wrong PIN. Try again.'.tr();
    });
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(lockProvider);
    final broken = lock.status == LockStatus.storageError;
    return Scaffold(
      body: AnnotatedRegion(value: barsOn(Brightness.dark), child: MintPattern(child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: lock.status == LockStatus.loading
                  // As the start screen, which this follows.
                  ? const Center(child: MintMark(size: 100))
                  : Card(child: Padding(padding: const EdgeInsets.all(24), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
                      const Center(child: MintMark(size: 84)),
                      Text((broken ? 'Mint cannot read its PIN' : 'Enter your PIN').tr(),
                          textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
                      if (broken) ...[
                        Text('Use your phone\'s screen lock, then set the PIN again in Settings.'.tr(),
                            textAlign: TextAlign.center),
                        FilledButton(
                            onPressed: () => _authenticate(deviceCredential: true), child: Text('Unlock'.tr())),
                      ] else ...[
                        PinField(_pin, 'PIN'.tr(), onSubmitted: _submit, autofocus: !lock.biometrics),
                        if (_error != null)
                          Semantics(
                              liveRegion: true,
                              child: Text(_error!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Theme.of(context).colorScheme.error))),
                        FilledButton(onPressed: _busy ? null : _submit, child: Text((_busy ? 'Checking' : 'Unlock').tr())),
                        if (lock.biometrics)
                          TextButton.icon(
                              onPressed: _authenticate,
                              icon: const Icon(Icons.fingerprint),
                              label: Text('Use fingerprint or face'.tr())),
                      ],
                    ]))),
            ),
          ),
        ),
      ))),
    );
  }
}

class PinField extends StatelessWidget {
  const PinField(this.controller, this.label, {super.key, this.onSubmitted, this.autofocus = false});
  final TextEditingController controller;
  final String label;
  final VoidCallback? onSubmitted;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        autofocus: autofocus,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)],
        decoration: InputDecoration(labelText: label),
        onSubmitted: (_) => onSubmitted?.call(),
      );
}

/// Sets, changes or removes the PIN. Asks for the current one first.
class PinSheet extends ConsumerStatefulWidget {
  const PinSheet({super.key, this.remove = false});
  final bool remove;
  @override
  ConsumerState<PinSheet> createState() => _PinSheetState();
}

class _PinSheetState extends ConsumerState<PinSheet> {
  final _old = TextEditingController(), _new = TextEditingController(), _again = TextEditingController();

  @override
  void dispose() {
    for (final c in [_old, _new, _again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final auth = ref.read(authProvider);
    final lock = ref.read(lockProvider.notifier);
    if (!widget.remove) {
      if (_new.text.length < 4) throw RuleException('Use at least 4 digits.'.tr());
      if (_new.text != _again.text) throw RuleException('The two PINs do not match.'.tr());
    }
    if (ref.read(lockProvider).hasPin && !await auth.checkPin(_old.text)) {
      final wait = await auth.lockedFor();
      throw RuleException(
          wait > Duration.zero ? _tooMany(wait) : 'The current PIN is wrong.'.tr());
    }
    widget.remove ? await lock.removePin() : await lock.setPin(_new.text);
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: (widget.remove ? 'Turn off PIN' : 'Set PIN').tr(),
        saveLabel: (widget.remove ? 'Turn off' : 'Save PIN').tr(),
        onSave: _save,
        children: [
          if (ref.watch(lockProvider).hasPin) PinField(_old, 'Current PIN'.tr()),
          if (!widget.remove) ...[
            PinField(_new, 'New PIN (4 to 12 digits)'.tr()),
            PinField(_again, 'New PIN again'.tr()),
            Text('There is no reset. If you forget it, you need fingerprint or face unlock, or a backup file and a reinstall.'.tr()),
          ],
        ],
      );
}
