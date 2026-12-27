import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../repositories/ledger_repository.dart';
import 'common.dart';
import 'theme.dart';

// The whole sentence is the key, because the name's form depends on it in Arabic.
String _sentence(String english) => english.tr();

/// Reads a money field, or explains what is wrong with it.
int readMoney(TextEditingController c, String currency, {bool allowZero = false, String name = 'amount'}) {
  final text = c.text.trim();
  if (text.isEmpty && allowZero) return 0;
  final v = parseMoney(text, currency);
  if (v == null || (v <= 0 && !allowZero)) throw RuleException(_sentence('Enter a valid $name.'));
  return v;
}

String readText(TextEditingController c, String name) =>
    c.text.trim().isEmpty ? throw RuleException(_sentence('Enter a $name.')) : c.text.trim();

class MoneyField extends StatelessWidget {
  const MoneyField(this.controller, this.currency, {super.key, this.label = 'Amount', this.onChanged, this.autofocus = false, this.large = false});
  final TextEditingController controller;
  final String currency, label;
  final ValueChanged<String>? onChanged;
  final bool autofocus, large;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        autofocus: autofocus,
        onChanged: onChanged,
        style: large ? Theme.of(context).textTheme.headlineSmall : null,
        keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
        // Keeps the minus sign in front of the number.
        textDirection: TextDirection.ltr,
        textAlign: useArabic ? TextAlign.right : TextAlign.left,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[-0-9٠-٩۰-۹.,٫٬]'))],
        decoration: InputDecoration(labelText: label.tr(), prefixText: '$currency '),
      );
}

class TextInput extends StatelessWidget {
  const TextInput(this.controller, this.label, {super.key, this.hint, this.onChanged, this.keyboard, this.lines = 1});
  final TextEditingController controller;
  final String label;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboard;
  final int lines;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        onChanged: onChanged,
        keyboardType: keyboard,
        minLines: 1,
        maxLines: lines,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: label, hintText: hint),
      );
}

class Picker<T> extends StatelessWidget {
  const Picker({super.key, required this.label, required this.value, required this.items, required this.onChanged});
  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<T>(
        // The field keeps its own state, so rebuild it when the value changes elsewhere.
        key: ValueKey((label, value, items.length)),
        initialValue: items.containsKey(value) ? value : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final e in items.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged == null ? null : (v) => onChanged!(v as T),
      );
}

/// Room for a currency code at the user's text size.
double currencyWidth(BuildContext context) => 60 + MediaQuery.textScalerOf(context).scale(44);

class CurrencyPicker extends StatelessWidget {
  const CurrencyPicker(this.value, this.onChanged, {super.key, this.label = 'Currency'});
  final String value, label;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Picker<String>(
      label: label.tr(), value: value, items: {for (final c in {...currencies, value}) c: c}, onChanged: onChanged);
}

/// Open accounts, plus [selected] even if it is archived.
Map<int, String> accountItems(List<Account> accounts, {int? selected, String? currency}) => {
      for (final a in accounts)
        if ((!a.archived || a.id == selected) && (currency == null || a.currency == currency))
          a.id: '${a.name.tr()} (${a.currency})',
    };

class DateField extends StatelessWidget {
  const DateField(this.value, this.onChanged, {super.key, this.label = 'Date', this.onClear});
  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final String label;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          final now = DateTime.now();
          final old = value ?? now;
          final d = await showDatePicker(
              context: context, initialDate: old, firstDate: DateTime(2000), lastDate: DateTime(now.year + 30));
          // Keep the time of day so same-day items stay in entry order.
          if (d != null) onChanged(DateTime(d.year, d.month, d.day, old.hour, old.minute));
        },
        child: InputDecorator(
          isEmpty: value == null,
          decoration: InputDecoration(
            labelText: label.tr(),
            suffixIcon: value != null && onClear != null
                ? IconButton(tooltip: 'Clear'.tr(), onPressed: onClear, icon: const Icon(Icons.close))
                : const Icon(Icons.calendar_today_outlined, size: 20),
          ),
          child: Text(value == null ? '' : relativeOrDate(value!)),
        ),
      );

  static String relativeOrDate(DateTime d) => daysBetween(DateTime.now(), d) == 0 ? 'Today'.tr() : shortDate(d);
}

/// The groups Mint has, then the ones the user typed.
List<String> groupsIn(List<Category> categories) =>
    {...categoryGroups, for (final c in categories) ?c.groupName}.toList();

/// Spending categories by group, with the groups' names once there are many.
class CategoryChips extends StatelessWidget {
  const CategoryChips({super.key, required this.categories, required this.selected, required this.onChanged});
  final List<Category> categories;
  final int? selected;
  final ValueChanged<int?> onChanged;

  static const _many = 12;

  @override
  Widget build(BuildContext context) {
    final byGroup = [
      for (final g in groupsIn(categories))
        (g, [for (final c in categories) if (!c.isIncome && groupOf(c.groupName, c.icon) == g) c]),
      (null, [for (final c in categories) if (c.isIncome) c]),
    ]..removeWhere((g) => g.$2.isEmpty);
    Widget chips(Iterable<Category> all) => Wrap(spacing: 8, runSpacing: 4, children: [
          for (final c in all)
            ChoiceChip(
              avatar: ExcludeSemantics(
                  child: Text((categoryEmoji[c.icon] ?? categoryEmoji['other']!).$1, textScaler: TextScaler.noScaling)),
              showCheckmark: false,
              label: Text(c.name.tr()),
              selected: c.id == selected,
              onSelected: (on) => onChanged(on ? c.id : null),
            ),
        ]);
    if (categories.length <= _many) return chips(byGroup.expand((g) => g.$2));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, (name, all)) in byGroup.indexed) ...[
        if (name != null)
          Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8, bottom: 2),
              child: Semantics(header: true, child: Text(name.tr(), style: Theme.of(context).textTheme.bodySmall))),
        chips(all),
      ],
    ]);
  }
}
