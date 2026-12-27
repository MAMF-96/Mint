import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../providers/lock_provider.dart';
import '../services/update_service.dart';
import '../widgets/common.dart';

/// Asks, downloads, then leaves the rest to Android's own install dialog.
Future<void> offerUpdate(BuildContext context, WidgetRef ref, Update update) => guarded(context, () async {
      final size = (update.size / 1000000).round();
      if (!await confirm(
          context,
          'Update to Mint {version}?'.tr({'version': update.version}),
          ['Download: {size} MB. Your data stays as it is.'.tr({'size': size}), update.notes].join('\n\n').trim(),
          action: 'Update')) {
        return;
      }
      if (!context.mounted) return;
      final progress = ValueNotifier(0);
      final navigator = Navigator.of(context, rootNavigator: true);
      final dialog = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text('Downloading Mint {version}'.tr({'version': update.version})),
            content: ValueListenableBuilder(
              valueListenable: progress,
              builder: (_, percent, _) => LinearProgressIndicator(value: percent == 0 ? null : percent / 100),
            ),
          ),
        ),
      );
      navigator.push(dialog);
      try {
        await ref.read(lockProvider.notifier).whileAway(() => UpdateService.install(update, (p) => progress.value = p));
      } finally {
        if (dialog.isActive) navigator.removeRoute(dialog);
      }
    });
