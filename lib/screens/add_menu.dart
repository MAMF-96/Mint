import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'asset_sheets.dart';
import 'circle_sheets.dart';
import 'plan_sheets.dart';
import 'quick_entry_sheet.dart';
import 'subscription_sheet.dart';
import 'warranty_sheet.dart';

/// Everything that can be added but a transaction, in one place. Opens the form
/// of the one chosen, after [closing] the page it was asked from, if any.
Future<void> showAddMenu(BuildContext context, {bool closing = false}) async {
  final navigator = Navigator.of(context);
  final form = await showSheet<Widget>(context, const _AddMenu());
  if (form == null || !navigator.mounted) return;
  if (closing) navigator.pop();
  await showSheet<void>(navigator.context, form);
}

class _AddMenu extends StatelessWidget {
  const _AddMenu();

  // Not kept: the labels follow the language.
  static List<(String, List<((String, Color), String, Widget)>)> get _groups => [
    ('Accounts', [
      (accountEmoji[AccountType.bank]!, AccountType.bank.label, const AccountSheet()),
      (accountEmoji[AccountType.card]!, AccountType.card.label, const AccountSheet(type: AccountType.card)),
      (accountEmoji[AccountType.wallet]!, AccountType.wallet.label, const AccountSheet(type: AccountType.wallet)),
      (accountEmoji[AccountType.cash]!, AccountType.cash.label, const AccountSheet(type: AccountType.cash)),
    ]),
    ('Plan', [
      (const ('📺', Color(0xFF8B5CF6)), 'Subscription'.tr(), const SubscriptionSheet()),
      (const ('🔁', Color(0xFF06B6D4)), 'Bill or salary'.tr(), const QuickEntrySheet(repeat: Frequency.monthly)),
      (circleLook, "Gam'eya".tr(), const CircleSheet()),
      (const ('📅', Color(0xFF6366F1)), 'Debt or installments'.tr(), const DebtSheet()),
      (const ('🎯', Color(0xFF10B981)), 'Goal'.tr(), const GoalSheet()),
      (warrantyLook, 'Warranty'.tr(), const WarrantySheet()),
    ]),
    ('What you own', [
      for (final kind in const [
        AssetKind.certificate, AssetKind.gold, AssetKind.silver, AssetKind.investment, AssetKind.property, //
        AssetKind.vehicle, AssetKind.business, AssetKind.item,
      ])
        (assetEmoji[kind]!, kind.label, AssetSheet(kind: kind)),
    ]),
  ];

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text('What do you want to add?'.tr(), style: Theme.of(context).textTheme.headlineSmall)),
            for (final (name, items) in _groups)
              PictureCard(name, [
                for (final (look, label, form) in items)
                  (mark: Mark(look), label: label, selected: false, onTap: () => Navigator.pop(context, form)),
              ]),
          ]),
        ),
      );
}
