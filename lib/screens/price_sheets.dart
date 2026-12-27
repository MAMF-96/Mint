import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';

String formatChange(double v) {
  final text = '${v < 0 ? '−' : '+'}${(v.abs() * 100).round()}%';
  // Isolated, or right-to-left text moves the sign to the other end.
  return useArabic ? '\u2066$text\u2069' : text;
}

class PriceTile extends StatelessWidget {
  const PriceTile(this.p, {super.key});
  final PriceStatus p;

  @override
  Widget build(BuildContext context) {
    final last = p.points.lastOrNull;
    String money(PricePoint x) => formatMoney(x.amount, p.item.currency);
    return ListTile(
      leading: const Mark(('🏷️', Color(0xFFF59E0B))),
      title: Text(p.item.name),
      subtitle: last == null
          ? null
          : Text(p.change == null ? shortDate(last.date) : 'Was {amount} on {date}'
              .tr({'amount': money(p.from!), 'date': shortDate(p.from!.date)})),
      // Shrinks with large text: a ListTile gives its end a fixed height.
      trailing: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (last != null) RowMoney(money(last)),
          if (p.change case final c?) Text(formatChange(c), style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
      onTap: () => showSheet(context, PriceSheet(id: p.item.id)),
    );
  }
}

/// A new item, or one more price for the item [id].
class PriceSheet extends ConsumerStatefulWidget {
  const PriceSheet({super.key, this.id});
  final int? id;
  @override
  ConsumerState<PriceSheet> createState() => _PriceSheetState();
}

class _PriceSheetState extends ConsumerState<PriceSheet> {
  late String _currency = ref.read(settingsProvider).baseCurrency;
  final _name = TextEditingController(), _amount = TextEditingController(), _place = TextEditingController();
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    for (final c in [_name, _amount, _place]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    final p = widget.id == null ? null : ref.watch(pricesProvider).where((p) => p.item.id == widget.id).firstOrNull;
    if (widget.id != null && p == null) return const SizedBox.shrink();
    final currency = p?.item.currency ?? _currency;
    return FormSheet(
      title: p?.item.name ?? 'Track a price'.tr(),
      saveLabel: p == null ? 'Save'.tr() : 'Add price'.tr(),
      onDelete: p == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete "{name}"?'.tr({'name': p.item.name}), 'All its prices are deleted.'.tr())) return false;
              await (db.delete(db.priceItems)..where((x) => x.id.equals(p.item.id))).go();
              return true;
            },
      onSave: () => db.transaction(() async {
        final amount = readMoney(_amount, currency, name: 'price');
        final item = p?.item.id ??
            await db.into(db.priceItems).insert(PriceItemsCompanion.insert(
                workspaceId: ref.workspaceId, name: readText(_name, 'name'), currency: currency));
        await db.into(db.pricePoints).insert(PricePointsCompanion.insert(
            itemId: item, amount: amount, date: dayOf(_date), place: Value(_place.text.trim())));
      }),
      children: [
        if (p == null) TextInput(_name, 'Item and size'.tr(), hint: 'Cooking oil, 1 litre'.tr()),
        Row(children: [
          Expanded(child: MoneyField(_amount, currency, label: p == null ? 'Price'.tr() : 'Price now'.tr())),
          if (p == null) ...[
            const SizedBox(width: 8),
            SizedBox(width: currencyWidth(context), child: CurrencyPicker(_currency, (c) => setState(() => _currency = c))),
          ],
        ]),
        TextInput(_place, 'Shop (optional)'.tr()),
        DateField(_date, (d) => setState(() => _date = d)),
        if (p != null) ...[
          Text('Prices'.tr(), style: Theme.of(context).textTheme.titleSmall),
          for (final x in p.points.reversed)
            Row(children: [
              Expanded(child: Text([shortDate(x.date), if (x.place.isNotEmpty) x.place].join(' · '))),
              Text(formatMoney(x.amount, currency)),
              IconButton(
                  tooltip: 'Delete price'.tr(),
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () async {
                    if (await confirm(context, 'Delete this price?'.tr(), '${shortDate(x.date)}, ${formatMoney(x.amount, currency)}')) {
                      await (db.delete(db.pricePoints)..where((q) => q.id.equals(x.id))).go();
                    }
                  }),
            ]),
        ],
      ],
    );
  }
}
