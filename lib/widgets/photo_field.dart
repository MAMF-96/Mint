import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../providers/lock_provider.dart';
import '../repositories/ledger_repository.dart';
import '../services/native.dart';
import 'common.dart';

/// A receipt photo: take, choose, view and remove. Saving it is the form's job.
class PhotoField extends ConsumerWidget {
  const PhotoField(this.photo, this.onChanged, {super.key, this.onOriginal, this.onRead});
  final Uint8List? photo;
  final ValueChanged<Uint8List?> onChanged;

  /// Given the picture before it is shrunk, just ahead of [onChanged].
  final ValueChanged<Uint8List>? onOriginal;

  /// Offers to read what the photo says.
  final VoidCallback? onRead;

  static const _camera = MethodChannel('mint/camera');

  /// The path of a new picture from the phone's camera app. Null when the user goes back.
  static Future<String?> _take() async {
    try {
      return await _camera.invokeMethod<String>('take');
    } on PlatformException {
      throw RuleException('The camera could not be opened. Choose a photo instead.'.tr());
    }
  }

  static Future<String?> _pick() => FlutterFileDialog.pickFile(params: const OpenFileDialogParams(mimeTypesFilter: ['image/*']));

  /// The same choice as a sheet, for a button elsewhere in the form.
  Future<void> choose(BuildContext context, WidgetRef ref) async {
    final source = await showSheet<Future<String?> Function()>(
      context,
      SafeArea(
        child: Builder(
          builder: (c) => Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text('Take a photo'.tr()),
                onTap: () => Navigator.pop(c, _take)),
            ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: Text('Choose a photo'.tr()),
                onTap: () => Navigator.pop(c, _pick)),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
    if (source != null && context.mounted) await _get(context, ref, source);
  }

  Future<void> _get(BuildContext context, WidgetRef ref, Future<String?> Function() source) => guarded(context, () async {
        final path = await ref.read(lockProvider.notifier).whileAway(source);
        if (path == null) return;
        final Uint8List small;
        Uint8List? original;
        try {
          small = await Native.shrinkPhoto(path);
          if (onOriginal != null) original = await File(path).readAsBytes();
        } on PlatformException {
          throw RuleException('This picture cannot be read.'.tr());
        } finally {
          // The picker and the camera leave a copy in the app cache.
          await File(path).delete();
        }
        if (!context.mounted) return;
        if (original != null) onOriginal?.call(original);
        onChanged(small);
      });

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
        if (photo case final photo?)
          Semantics(
            button: true,
            label: 'Receipt photo, open full size'.tr(),
            child: InkWell(
              onTap: () => showDialog<void>(
                context: context,
                builder: (c) => Dialog.fullscreen(
                  child: Scaffold(
                    appBar: AppBar(title: Text('Receipt'.tr())),
                    body: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(photo))),
                  ),
                ),
              ),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(16), child: Image.memory(photo, height: 180, fit: BoxFit.cover)),
            ),
          ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
              onPressed: () => _get(context, ref, _take),
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text('Take a photo'.tr())),
          OutlinedButton.icon(
              onPressed: () => _get(context, ref, _pick),
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text((photo == null ? 'Add receipt photo' : 'Change photo').tr())),
          if (photo != null && onRead != null)
            OutlinedButton.icon(
                onPressed: onRead, icon: const Icon(Icons.document_scanner_outlined), label: Text('Read the receipt'.tr())),
          if (photo != null) TextButton(onPressed: () => onChanged(null), child: Text('Remove'.tr())),
        ]),
      ]);
}
