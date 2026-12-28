import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../providers/providers.dart';
import 'common.dart';
import 'fields.dart';

/// A part of a transaction in another category, as it is typed.
class PartInput {
  PartInput({this.categoryId, String amount = ''}) : amount = TextEditingController(text: amount);
  int? categoryId;
  final TextEditingController amount;
}

/// Someone who owes me their share, as it is typed.
class PersonInput {
  final name = TextEditingController(), amount = TextEditingController();

  /// Whether the amount was typed, and not worked out.
  bool typed = false;
}

/// Shares [total] equally between me and those of [people] whose amount was not typed.
void shareEqually(List<PersonInput> people, int total, String currency) {
  final rest = people.where((p) => p.typed).fold(total, (s, p) => s - (parseMoney(p.amount.text, currency) ?? 0));
  final equal = [for (final p in people) if (!p.typed) p];
  final each = rest <= 0 ? 0 : rest ~/ (equal.length + 1);
  for (final p in equal) {
    p.amount.text = each == 0 ? '' : moneyToInput(each, currency);
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.first, required this.amount, required this.currency, required this.onAmount, required this.onRemove});
  final Widget first;
  final TextEditingController amount;
  final String currency;
  final VoidCallback onAmount, onRemove;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
            first,
            MoneyField(amount, currency, onChanged: (_) => onAmount()),
          ]),
        ),
        IconButton(tooltip: 'Remove'.tr(), onPressed: onRemove, icon: const Icon(Icons.close)),
      ]);
}

/// The other categories of one purchase, such as soap on a grocery bill.
class PartsField extends StatelessWidget {
  const PartsField(this.parts, {super.key, required this.currency, required this.total, required this.categories, required this.often, required this.onChanged});
  final List<PartInput> parts;
  final String currency;
  final int? total;
  final List<Category> categories;
  final List<int> often;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final rest = parts.fold(total ?? 0, (s, p) => s - (parseMoney(p.amount.text, currency) ?? 0));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
      for (final p in parts)
        _Row(
          key: ObjectKey(p),
          first: CategoryField(
              categories: categories,
              selected: p.categoryId,
              often: often,
              onChanged: (id) {
                p.categoryId = id;
                onChanged();
              }),
          amount: p.amount,
          currency: currency,
          onAmount: onChanged,
          onRemove: () {
            parts.remove(p);
            onChanged();
          },
        ),
      if (parts.isNotEmpty && total != null)
        Text(
            rest > 0
                ? '{amount} stays in the first category.'.tr({'amount': formatMoney(rest, currency)})
                : 'The other categories must add up to less than the whole amount.'.tr(),
            style: Theme.of(context).textTheme.bodySmall),
      OutlinedButton.icon(
          onPressed: () {
            parts.add(PartInput());
            onChanged();
          },
          icon: const Icon(Icons.call_split),
          label: Text((parts.isEmpty ? 'Split between categories' : 'Another category').tr())),
    ]);
  }
}

/// People who will pay me back their share of what I paid.
class PeopleField extends StatelessWidget {
  const PeopleField(this.people, {super.key, required this.currency, required this.total, required this.onChanged});
  final List<PersonInput> people;
  final String currency;
  final int? total;
  final VoidCallback onChanged;

  void _share() {
    shareEqually(people, total ?? 0, currency);
    onChanged();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
        for (final p in people)
          _Row(
            key: ObjectKey(p),
            first: TextInput(p.name, 'Name'.tr()),
            amount: p.amount,
            currency: currency,
            onAmount: () {
              p.typed = true;
              _share();
            },
            onRemove: () {
              people.remove(p);
              _share();
            },
          ),
        if (people.isNotEmpty)
          Text('You paid all of it. Each share goes to Plan, under Debts, as money owed to you.'.tr(),
              style: Theme.of(context).textTheme.bodySmall),
        OutlinedButton.icon(
            onPressed: () {
              people.add(PersonInput());
              _share();
            },
            icon: const Icon(Icons.group_add_outlined),
            label: Text((people.isEmpty ? 'Share the cost with others' : 'Another person').tr())),
      ]);
}

/// Words that bring transactions together, chosen or typed.
class TagsField extends ConsumerWidget {
  const TagsField(this.selected, {super.key, required this.onChanged});
  final Set<int> selected;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
        Text('Tags'.tr(), style: Theme.of(context).textTheme.labelLarge),
        Wrap(spacing: 8, children: [
          for (final t in ref.watch(tagsProvider).value ?? const <Tag>[])
            FilterChip(
                label: Text(t.name),
                selected: selected.contains(t.id),
                onSelected: (on) {
                  on ? selected.add(t.id) : selected.remove(t.id);
                  onChanged();
                }),
          ActionChip(
              avatar: const Icon(Icons.add),
              label: Text('New tag'.tr()),
              onPressed: () => showSheet<void>(
                  context,
                  TagSheet(onSaved: (id) {
                    selected.add(id);
                    onChanged();
                  }))),
        ]),
      ]);
}

/// Adds, renames or deletes a tag.
class TagSheet extends ConsumerStatefulWidget {
  const TagSheet({super.key, this.edit, this.onSaved});
  final Tag? edit;
  final ValueChanged<int>? onSaved;
  @override
  ConsumerState<TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends ConsumerState<TagSheet> {
  late final _name = TextEditingController(text: widget.edit?.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ledger = ref.read(ledgerProvider), edit = widget.edit;
    return FormSheet(
      title: (edit == null ? 'New tag' : 'Edit tag').tr(),
      onSave: () async {
        final name = readText(_name, 'name');
        final id = edit == null ? await ledger.tag(ref.workspaceId, name) : await ledger.renameTag(edit, name);
        widget.onSaved?.call(id);
      },
      onDelete: edit == null
          ? null
          : () async {
              if (!await confirm(context, 'Delete {name}?'.tr({'name': edit.name}),
                  'Its transactions stay, without this tag. A budget for it is deleted.'.tr())) {
                return false;
              }
              await ledger.deleteTag(edit);
              return true;
            },
      children: [TextInput(_name, 'Name'.tr(), hint: 'Summer trip 2027'.tr())],
    );
  }
}
