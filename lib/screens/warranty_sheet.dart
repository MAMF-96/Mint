import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../models/dates.dart';
import '../providers/lock_provider.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/native.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';

/// Loads the picture first, so saving can never drop one that is not shown yet.
Future<void> openWarranty(BuildContext context, WidgetRef ref, Warranty w) async {
  final photo = await ref.read(dbProvider).planningDao.warrantyPhoto(w.id);
  if (context.mounted) await showSheet(context, WarrantySheet(edit: w, photo: photo));
}

class WarrantySheet extends ConsumerStatefulWidget {
  const WarrantySheet({super.key, this.edit, this.photo});
  final Warranty? edit;
  final String? photo;
  @override
  ConsumerState<WarrantySheet> createState() => _WarrantySheetState();
}

class _WarrantySheetState extends ConsumerState<WarrantySheet> {
  late final w = widget.edit;
  late final _name = TextEditingController(text: w?.name), _store = TextEditingController(text: w?.store);
  late DateTime _bought = w?.bought ?? dayOf(DateTime.now());
  late DateTime _expires = w?.expires ?? addMonths(_bought, 12);

  /// Years of cover, so a new purchase date moves the end. Null for any other end date.
  late int? _years = const [1, 2, 3, 5].where((y) => _expires == addMonths(_bought, y * 12)).firstOrNull;
  void _cover(int? years, DateTime bought) => setState(() {
        _bought = bought;
        _years = years;
        if (years != null) _expires = addMonths(bought, years * 12);
      });
  late Uint8List? _photo = widget.photo == null ? null : base64Decode(widget.photo!);

  @override
  void dispose() {
    _name.dispose();
    _store.dispose();
    super.dispose();
  }

  Future<void> _pick() => guarded(context, () async {
        final path = await ref.read(lockProvider.notifier).whileAway(() => FlutterFileDialog.pickFile(
            params: const OpenFileDialogParams(mimeTypesFilter: ['image/*'])));
        if (path == null) return;
        try {
          final small = await Native.shrinkPhoto(path);
          if (mounted) setState(() => _photo = small);
        } finally {
          // The picker leaves a copy in the app cache.
          await File(path).delete();
        }
      });

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    return FormSheet(
      title: w == null ? 'New warranty' : 'Edit warranty',
      onDelete: w == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete this warranty?', 'The receipt photo is deleted too.')) return false;
              await (db.delete(db.warranties)..where((x) => x.id.equals(w!.id))).go();
              return true;
            },
      onSave: () {
        if (_expires.isBefore(_bought)) throw RuleException('The warranty cannot end before you bought it.');
        return db.planningDao.saveWarranty(
            WarrantiesCompanion(
              id: w == null ? const Value.absent() : Value(w!.id),
              workspaceId: Value(ref.workspaceId),
              name: Value(readText(_name, 'name')),
              store: Value(_store.text.trim()),
              bought: Value(_bought),
              expires: Value(_expires),
            ),
            _photo == null ? null : base64Encode(_photo!));
      },
      children: [
        TextInput(_name, 'Item', hint: 'Washing machine'),
        TextInput(_store, 'Shop (optional)'),
        DateField(_bought, (d) => _cover(_years, dayOf(d)), label: 'Bought on'),
        Wrap(spacing: 8, children: [
          for (final (years, label) in const [(1, '1 year'), (2, '2 years'), (3, '3 years'), (5, '5 years')])
            ChoiceChip(
                showCheckmark: false,
                label: Text(label),
                selected: years == _years,
                onSelected: (_) => _cover(years, _bought)),
        ]),
        DateField(_expires, (d) => setState(() {
              _expires = dayOf(d);
              _years = null;
            }), label: 'Warranty ends'),
        if (_photo != null)
          Semantics(
            button: true,
            label: 'Receipt photo, open full size',
            child: InkWell(
              onTap: () => showDialog<void>(
                context: context,
                builder: (c) => Dialog.fullscreen(
                  child: Scaffold(
                    appBar: AppBar(title: const Text('Receipt')),
                    body: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(_photo!))),
                  ),
                ),
              ),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(16), child: Image.memory(_photo!, height: 180, fit: BoxFit.cover)),
            ),
          ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(_photo == null ? 'Add receipt photo' : 'Change photo')),
          if (_photo != null) TextButton(onPressed: () => setState(() => _photo = null), child: const Text('Remove')),
        ]),
      ],
    );
  }
}
