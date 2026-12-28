import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/daos/ledger_dao.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/insights.dart';
import '../providers/providers.dart';
import '../repositories/ledger_repository.dart';
import '../services/backup/report_html.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';

/// [from] inclusive, [to] exclusive.
typedef ExportChoice = ({DateTime? from, DateTime? to, bool report});

final photoSizeProvider = StreamProvider.autoDispose((ref) => ref.watch(backupProvider).watchPhotoSize());

/// A warning when photos make the backup slow to save, send and restore.
String photosNote(({int count, int bytes})? photos) {
  final mb = (photos?.bytes ?? 0) / 1000000;
  return mb < 20
      ? ''
      : '\n${trCount(photos!.count, 'About {mb} MB because of 1 receipt photo. Saving it can take a minute.', //
          'About {mb} MB because of {n} receipt photos. Saving it can take a minute.', {'mb': mb.round()})}';
}

Future<String> buildReport(WidgetRef ref, DateTime? from, DateTime? to) async {
  final db = ref.read(dbProvider), rates = ref.read(ratesProvider), ws = ref.workspaceId;
  return reportHtml(
    refunds: await db.ledgerDao.watchRefunds().first,
    parts: await db.ledgerDao.watchParts().first,
    txns: await db.ledgerDao.watchTransactions(ws, TxFilter(from: from, to: to)).first,
    categories: {for (final c in await db.ledgerDao.watchCategories(ws).first) c.id: c.name.tr()},
    accounts: {for (final a in await db.ledgerDao.watchAccounts(ws).first) a.id: a.name.tr()},
    rates: rates,
    from: from,
    to: to == null ? null : plusDays(to, -1),
    madeOn: DateTime.now(),
  );
}

/// What to export and for which dates. Saving is the caller's job.
class ExportSheet extends ConsumerStatefulWidget {
  const ExportSheet(this.onChoose, {super.key});
  final ValueChanged<ExportChoice> onChoose;
  @override
  ConsumerState<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends ConsumerState<ExportSheet> {
  DateTime? _from, _to;
  bool _report = false;

  @override
  Widget build(BuildContext context) {
    final period = ref.watch(currentPeriodProvider), year = ref.watch(todayProvider).year;
    void range(DateTime? from, DateTime? end) => setState(() {
          _from = from;
          _to = end == null ? null : plusDays(end, -1);
        });
    return FormSheet(
      title: 'Export transactions'.tr(),
      saveLabel: 'Choose where to save'.tr(),
      onSave: () async {
        if (_from != null && _to != null && _to!.isBefore(_from!)) {
          throw RuleException('The first date must come before the last one.'.tr());
        }
        widget.onChoose((from: _from, to: _to == null ? null : plusDays(_to!, 1), report: _report));
      },
      children: [
        PillTabs(
            items: {false: 'CSV for Excel'.tr(), true: 'Report to print'.tr()},
            value: _report,
            onChanged: (v) => setState(() => _report = v)),
        Text(
            (_report
                    ? 'A page with totals and every transaction. Open it in a browser and print it. It is not encrypted.'
                    : 'One row for each transaction. It is not encrypted.')
                .tr(),
            style: Theme.of(context).textTheme.bodySmall),
        Wrap(spacing: 8, children: [
          for (final (label, from, end) in [
            ('All dates', null, null),
            ('This month', period.start, period.end),
            ('Last month', period.shift(-1).start, period.start),
            ('This year', DateTime(year), DateTime(year + 1)),
            ('Last year', DateTime(year - 1), DateTime(year)),
          ])
            ActionChip(label: Text(label.tr()), onPressed: () => range(from, end)),
        ]),
        Row(spacing: 12, children: [
          Expanded(
              child: DateField(_from, (d) => setState(() => _from = dayOf(d)),
                  label: 'From'.tr(), onClear: () => setState(() => _from = null))),
          Expanded(
              child: DateField(_to, (d) => setState(() => _to = dayOf(d)),
                  label: 'To'.tr(), onClear: () => setState(() => _to = null))),
        ]),
      ],
    );
  }
}
