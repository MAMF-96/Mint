import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../repositories/ledger_repository.dart';
import '../screens/add_menu.dart';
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
  const MoneyField(this.controller, this.currency, {super.key, this.label = 'Amount', this.onChanged, this.autofocus = false, this.large = false, this.showCurrency = true, this.suffix});
  final TextEditingController controller;

  /// False next to a [CurrencyPicker], which shows it already.
  final bool showCurrency;
  final Widget? suffix;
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
        decoration: InputDecoration(labelText: label.tr(), prefixText: showCurrency ? '${currencySign(currency)} ' : null, suffixIcon: suffix),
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

/// A whole number, typed or changed one at a time.
class CountField extends StatelessWidget {
  const CountField(this.controller, this.label, {super.key, this.min = 1, required this.max, required this.onChanged});
  final TextEditingController controller;
  final String label;
  final int min, max;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final n = int.tryParse(asciiDigits(controller.text.trim()));
    Widget step(IconData icon, String name, int by) {
      final next = ((n ?? 0) + by).clamp(min, max);
      return IconButton(
          tooltip: '$name: $label',
          icon: Icon(icon),
          onPressed: next == n
              ? null
              : () {
                  controller.text = '$next';
                  onChanged();
                });
    }

    return Row(spacing: 4, children: [
      step(Icons.remove, 'Less'.tr(), -1),
      Expanded(
        child: TextField(
          controller: controller,
          onChanged: (_) => onChanged(),
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          decoration: InputDecoration(labelText: label),
        ),
      ),
      step(Icons.add, 'More'.tr(), 1),
    ]);
  }
}

class Picker<T> extends StatelessWidget {
  const Picker({super.key, required this.label, required this.value, required this.items, required this.onChanged, this.marks = const {}});
  final String label;
  final T value;
  final Map<T, String> items;
  final Map<T, Widget> marks;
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
            DropdownMenuItem(
                value: e.key,
                child: Row(spacing: 12, children: [?marks[e.key], Expanded(child: Text(e.value, overflow: TextOverflow.ellipsis))])),
        ],
        onChanged: onChanged == null ? null : (v) => onChanged!(v as T),
      );
}

/// Room for a currency code at the user's text size.
double currencyWidth(BuildContext context) => 60 + MediaQuery.textScalerOf(context).scale(44);

/// The pictures of [categories], for [Picker.marks].
Map<int?, Widget> categoryMarks(Iterable<Category> categories) => {for (final c in categories) c.id: Mark.category(c.icon, size: 28)};

class CurrencyPicker extends StatelessWidget {
  const CurrencyPicker(this.value, this.onChanged, {super.key, this.label = 'Currency'});
  final String value, label;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Picker<String>(
      label: label.tr(), value: value, items: {for (final c in {...currencies, value}) c: c}, onChanged: onChanged);
}

/// Open accounts, plus [selected] even if it is archived.
Map<int, String> accountItems(List<Account> accounts, {int? selected, bool archived = false}) => {
      for (final a in accounts)
        if (archived || !a.archived || a.id == selected)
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

/// The category, chosen on a sheet of its own.
class CategoryField extends StatelessWidget {
  const CategoryField(
      {super.key, required this.categories, required this.selected, required this.onChanged, this.often = const [], this.onNew, this.onMove});
  final List<Category> categories;
  final int? selected;
  final ValueChanged<int?> onChanged;

  /// Offers [MoneyMove]s next to the categories.
  final ValueChanged<MoneyMove>? onMove;

  /// The ids used most, first.
  final List<int> often;

  /// Makes a new category and returns its id.
  final Future<int?> Function()? onNew;

  @override
  Widget build(BuildContext context) {
    final category = categories.where((c) => c.id == selected).firstOrNull;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () async {
        // Or the keyboard comes back over the form once the sheet closes.
        FocusScope.of(context).unfocus();
        final choice = await showSheet<Object>(
            context, CategorySheet(categories, selected: selected, often: often, onNew: onNew, moves: onMove != null));
        if (choice is MoneyMove) onMove!(choice);
        if (choice is int) onChanged(choice);
      },
      child: InputDecorator(
        isEmpty: category == null,
        decoration: InputDecoration(
          labelText: 'Category'.tr(),
          suffixIcon: category == null
              ? const Icon(Icons.chevron_right)
              : IconButton(tooltip: 'Clear'.tr(), onPressed: () => onChanged(null), icon: const Icon(Icons.close)),
        ),
        child: Row(spacing: 8, children: [
          if (category != null) ...[
            Mark.category(category.icon, size: 28),
            Expanded(child: Text(category.name.tr(), overflow: TextOverflow.ellipsis)),
          ],
        ]),
      ),
    );
  }
}

/// Every category by group, those used most first. Closes with the id tapped,
/// or with a [MoneyMove].
class CategorySheet extends StatefulWidget {
  const CategorySheet(this.categories, {super.key, this.selected, this.often = const [], this.onNew, this.moves = false});
  final List<Category> categories;
  final int? selected;
  final bool moves;
  final List<int> often;
  final Future<int?> Function()? onNew;
  @override
  State<CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<CategorySheet> {
  static const _many = 12, _few = 4;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final CategorySheet(:selected, :often, :onNew) = widget;
    final text = Theme.of(context).textTheme;
    final many = widget.categories.length > _many;
    final categories = [
      for (final c in widget.categories)
        if (c.name.tr().toLowerCase().contains(_search) || c.name.toLowerCase().contains(_search)) c,
    ];
    final moves = [
      if (widget.moves)
        for (final m in MoneyMove.values) if (m.label.toLowerCase().contains(_search)) m,
    ];
    final groups = [
      if (many && _search.isEmpty) ('Most used', [for (final id in often) ...categories.where((c) => c.id == id)].take(_few).toList()),
      for (final g in groupsIn(categories))
        (g, [for (final c in categories) if (!c.isIncome && groupOf(c.groupName, c.icon) == g) c]),
      (null, [for (final c in categories) if (c.isIncome) c]),
    ]..removeWhere((g) => g.$2.isEmpty);
    PictureItem tile(Object value, String label, Widget mark) =>
        (mark: mark, label: label, selected: value == selected, onTap: () => Navigator.pop(context, value));
    final cards = [
      for (final (name, all) in groups)
        PictureCard(many ? name : null, [for (final c in all) tile(c.id, c.name.tr(), Mark.category(c.icon))]),
    ];
    if (moves.isNotEmpty) {
      cards.insert(groups.firstOrNull?.$1 == 'Most used' ? 1 : 0,
          PictureCard('Not spending', [for (final m in moves) tile(m, m.label, Mark(moveLook[m]!))]));
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const SizedBox(width: 4),
          Expanded(child: Text('Choose a category'.tr(), style: text.headlineSmall)),
          IconButton.filledTonal(
              tooltip: 'Close'.tr(), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, size: 20)),
        ]),
        gap,
        if (many) ...[
          TextField(
              onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
              decoration: InputDecoration(labelText: 'Search categories'.tr(), prefixIcon: const Icon(Icons.search))),
          gap,
        ],
        Flexible(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              ...cards,
                if (groups.isEmpty && moves.isEmpty) EmptyHint('No category has this name.'.tr()),
                if (onNew != null)
                  OutlinedButton.icon(
                      onPressed: () async {
                        final id = await onNew();
                        if (id != null && context.mounted) Navigator.pop(context, id);
                      },
                      icon: const Icon(Icons.add),
                      label: Text('New category'.tr())),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// An account, chosen on a sheet that shows its bank's logo.
class AccountField extends StatelessWidget {
  const AccountField(
      {super.key, required this.label, required this.accounts, required this.selected, required this.onChanged, this.none, this.archived = false, this.newType, this.mayAdd = true});
  final String label;

  /// The only type of account that fits, when a new one is made from here.
  final AccountType? newType;
  final bool mayAdd;
  final List<Account> accounts;
  final int? selected;
  final ValueChanged<int?> onChanged;

  /// What the choice of no account is called, where there is one.
  final String? none;

  /// Whether archived accounts are offered too.
  final bool archived;

  @override
  Widget build(BuildContext context) {
    final names = accountItems(accounts, selected: selected, archived: archived);
    final byId = {for (final a in accounts) a.id: a};
    Widget mark(int id, double size) => Mark(accountEmoji[byId[id]!.type]!, name: byId[id]!.name, size: size);
    final name = names[selected] ?? none;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () async {
        FocusScope.of(context).unfocus();
        // In a record: null is an answer too.
        final choice = await showSheet<(int?,)>(
          context,
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Text(label, style: Theme.of(context).textTheme.headlineSmall)),
                Card(
                  child: Column(children: divided([
                    if (none case final none?)
                      Builder(
                          builder: (c) => ListTile(
                              // In line with the names below, which have a picture.
                              leading: const SizedBox(width: 40),
                              title: Text(none),
                              trailing: selected == null ? const Icon(Icons.check) : null,
                              onTap: () => Navigator.pop(c, (null,)))),
                    for (final MapEntry(key: id, value: name) in names.entries)
                      Builder(
                          builder: (c) => ListTile(
                              leading: mark(id, 40),
                              title: Text(name),
                              selected: id == selected,
                              trailing: id == selected ? const Icon(Icons.check) : null,
                              onTap: () => Navigator.pop(c, (id,)))),
                    // A filter only offers what there is.
                    if (mayAdd && !archived)
                      Builder(
                          builder: (c) => ListTile(
                              leading: const SizedBox(width: 40, child: Icon(Icons.add)),
                              title: Text(newType == AccountType.card ? 'New credit card'.tr() : 'New account'.tr()),
                              onTap: () {
                                Navigator.pop(c);
                                newAccount(context, onChanged, only: newType);
                              })),
                  ])),
                ),
              ]),
            ),
          ),
        );
        if (choice != null) onChanged(choice.$1);
      },
      child: InputDecorator(
        isEmpty: name == null,
        decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Icons.chevron_right)),
        child: Row(spacing: 10, children: [
          if (names.containsKey(selected)) mark(selected!, 28),
          if (name != null) Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
        ]),
      ),
    );
  }
}

typedef PictureItem = ({Widget mark, String label, bool selected, VoidCallback onTap});

/// Pictures with a name to choose from, under one heading.
class PictureCard extends StatelessWidget {
  const PictureCard(this.title, this.items, {super.key});
  final String? title;
  final List<PictureItem> items;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: LayoutBuilder(builder: (context, box) {
          // Wide enough for the longest single word.
          final columns = (box.maxWidth / MediaQuery.textScalerOf(context).scale(84)).floor().clamp(1, 8);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title case final title?)
              Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                  child: Semantics(header: true, child: Text(title.tr(), style: text.titleSmall))),
            Wrap(children: [
              for (final i in items)
                SizedBox(
                  width: (box.maxWidth / columns).floorToDouble(),
                  child: Semantics(
                    button: true,
                    selected: i.selected,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: i.onTap,
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: i.selected
                            ? BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                color: scheme.primaryContainer,
                                border: Border.all(color: scheme.primary, width: 1.5))
                            : null,
                        child: Column(spacing: 6, children: [
                          i.mark,
                          Text(i.label,
                              textAlign: TextAlign.center,
                              // Keeps the plus of "Disney+" at its end in Arabic.
                              textDirection: RegExp('[\u0600-\u06FF]').hasMatch(i.label) ? null : TextDirection.ltr,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ]);
        }),
      ),
    );
  }
}
