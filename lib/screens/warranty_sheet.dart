import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/logo_field.dart';
import '../widgets/theme.dart';
import '../widgets/photo_field.dart';

/// Loads the picture first, so saving can never drop one that is not shown yet.
Future<void> openWarranty(BuildContext context, WidgetRef ref, Warranty w) async {
  final photo = await ref.read(dbProvider).planningDao.warrantyPhoto(w.id);
  if (context.mounted) await showSheet(context, WarrantySheet(edit: w, photo: photo));
}

class WarrantySheet extends ConsumerStatefulWidget {
  const WarrantySheet({super.key, this.edit, this.photo, this.name = ''});

  /// Filled in for a new one.
  final String name;
  final Warranty? edit;
  final String? photo;
  @override
  ConsumerState<WarrantySheet> createState() => _WarrantySheetState();
}

class _WarrantySheetState extends ConsumerState<WarrantySheet> {
  late final w = widget.edit;
  late final _name = TextEditingController(text: w?.name ?? widget.name), _store = TextEditingController(text: w?.store);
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

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    return FormSheet(
      title: w == null ? 'New warranty'.tr() : 'Edit warranty'.tr(),
      onDelete: w == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete this warranty?'.tr(), 'The receipt photo is deleted too.'.tr())) return false;
              await (db.delete(db.warranties)..where((x) => x.id.equals(w!.id))).go();
              return true;
            },
      onSave: () {
        if (_expires.isBefore(_bought)) throw RuleException('The warranty cannot end before you bought it.'.tr());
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
        LogoField(_name, 'Item'.tr(), warrantyLook, hint: 'Washing machine'.tr()),
        TextInput(_store, 'Shop (optional)'.tr()),
        DateField(_bought, (d) => _cover(_years, dayOf(d)), label: 'Bought on'.tr()),
        Wrap(spacing: 8, children: [
          for (final years in const [1, 2, 3, 5])
            ChoiceChip(
                showCheckmark: false,
                label: Text(trCount(years, '1 year', '{n} years')),
                selected: years == _years,
                onSelected: (_) => _cover(years, _bought)),
        ]),
        DateField(_expires, (d) => setState(() {
              _expires = dayOf(d);
              _years = null;
            }), label: 'Warranty ends'.tr()),
        PhotoField(_photo, (p) => setState(() => _photo = p)),
      ],
    );
  }
}
