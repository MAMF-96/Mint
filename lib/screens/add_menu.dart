import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../widgets/common.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';
import 'asset_sheets.dart';
import 'circle_sheets.dart';
import 'company_sheet.dart';
import 'plan_sheets.dart';
import 'quick_entry_sheet.dart';
import 'subscription_sheet.dart';
import 'warranty_sheet.dart';

enum AddTab { accounts, own, plan }

/// Everything that can be added but a transaction, in one place. Opens the form
/// of the one chosen, after [closing] the page it was asked from, if any.
Future<void> showAddMenu(BuildContext context, {bool closing = false, AddTab tab = AddTab.accounts}) async {
  final navigator = Navigator.of(context);
  final form = await showSheet<Widget>(context, _AddMenu(tab));
  if (form == null || !navigator.mounted) return;
  if (closing) navigator.pop();
  await showSheet<void>(navigator.context, form);
}

typedef _Item = ((String, Color) look, String title, String about, List<String> logos, Widget form);

List<_Item> _accountItems([ValueChanged<int>? onAdded]) => [
      (accountEmoji[AccountType.bank]!, 'Bank account or debit card', 'Your own money in a bank', const ['NBE', 'Banque Misr', 'CIB'],
          CompanySheet(AccountType.bank, onAdded: onAdded)),
      (accountEmoji[AccountType.card]!, 'Credit card', 'The bank lends you the money and sends a bill', const [],
          CompanySheet(AccountType.card, onAdded: onAdded)),
      (accountEmoji[AccountType.wallet]!, 'E-wallet', 'Money on your phone', const ['Vodafone Cash', 'Orange Cash', 'e& Cash'],
          CompanySheet(AccountType.wallet, onAdded: onAdded)),
      (accountEmoji[AccountType.cash]!, 'Cash', 'In your pocket or at home', const [], AccountSheet(type: AccountType.cash, onAdded: onAdded)),
    ];

/// Makes an account without leaving the form that needs it.
Future<void> newAccount(BuildContext context, ValueChanged<int> onAdded, {AccountType? only}) async {
  if (only != null) return showSheet<void>(context, CompanySheet(only, onAdded: onAdded));
  final form = await showSheet<Widget>(
      context,
      Builder(
          builder: (context) => FormSheet(title: 'New account'.tr(), children: [
                _ItemCard(_accountItems(onAdded), (form) => Navigator.pop(context, form)),
              ])));
  if (form != null && context.mounted) await showSheet<void>(context, form);
}

/// Offers what usually goes with something just added, with the two already tied.
class NextSheet extends StatelessWidget {
  const NextSheet(this.name, this.items, {super.key});
  final String name;
  final List<((String, Color) look, String title, String about, Widget form)> items;

  @override
  Widget build(BuildContext context) => FormSheet(
        title: '{name} is added'.tr({'name': name}),
        saveLabel: 'Done',
        onSave: () async {},
        children: [
          Text('Add what goes with it, or finish here.'.tr()),
          _ItemCard([for (final (look, title, about, form) in items) (look, title, about, const [], form)], (form) {
            final navigator = Navigator.of(context)..pop();
            showSheet<void>(navigator.context, form);
          }),
        ],
      );
}

class _ItemCard extends StatelessWidget {
  const _ItemCard(this.items, this.onTap);
  final List<_Item> items;
  final ValueChanged<Widget> onTap;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: divided([
          for (final (look, title, about, logos, form) in items)
            ListTile(
              leading: Mark(look),
              title: Text(title.tr()),
              subtitle: Text(about.tr()),
              trailing: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                for (final n in logos) Mark(look, name: n, size: 22),
                const Icon(Icons.chevron_right),
              ]),
              onTap: () => onTap(form),
            ),
        ])),
      );
}

class _AddMenu extends StatefulWidget {
  const _AddMenu(this.tab);
  final AddTab tab;

  @override
  State<_AddMenu> createState() => _AddMenuState();
}

class _AddMenuState extends State<_AddMenu> {
  late var _tab = widget.tab;

  static final _items = <AddTab, List<_Item>>{
    AddTab.accounts: _accountItems(),
    AddTab.own: [
      for (final (kind, about) in const [
        (AssetKind.certificate, 'Pays you interest on fixed dates'),
        (AssetKind.gold, 'Bars, coins or jewellery, by weight'),
        (AssetKind.silver, 'Bars, coins or jewellery, by weight'),
        (AssetKind.investment, 'Shares, funds or digital coins'),
        (AssetKind.property, 'A home, land or a shop'),
        (AssetKind.vehicle, 'What it would sell for today'),
        (AssetKind.business, 'Your share in a business'),
        (AssetKind.item, 'Anything else worth money'),
      ])
        (assetEmoji[kind]!, kind.english, about, kind == AssetKind.certificate ? const ['NBE', 'Banque Misr', 'CIB'] : const [], AssetSheet(kind: kind)),
    ],
    AddTab.plan: [
      (const ('📺', Color(0xFF8B5CF6)), 'Subscription', 'Paid again and again until you stop it',
          const ['Netflix', 'Spotify', 'YouTube Premium'], const SubscriptionSheet()),
      (const ('🧾', Color(0xFF06B6D4)), 'Bill that repeats', 'Rent, electricity, internet', const [],
          const QuickEntrySheet(type: TxType.expense, repeat: Frequency.monthly)),
      (const ('💰', Color(0xFF10B981)), 'Salary or income', 'Money that comes again and again', const [],
          const QuickEntrySheet(type: TxType.income, repeat: Frequency.monthly)),
      (const ('📅', Color(0xFF6366F1)), 'Installments or loan', 'What you pay back in parts', const ['valU', 'MNT-Halan', 'Souhoola'],
          const DebtSheet(installment: true)),
      (const ('🤝', Color(0xFFF59E0B)), 'Debt', 'Money you borrowed or lent someone', const [], const DebtSheet()),
      (circleLook, "Gam'eya", 'Your share and your turn', const [], const CircleSheet()),
      (const ('🎯', Color(0xFFEF4444)), 'Goal', 'Something you are saving for', const [], const GoalSheet()),
      (warrantyLook, 'Warranty', 'When the warranty of something you bought ends', const [], const WarrantySheet()),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
          Row(children: [
            const SizedBox(width: 4),
            Expanded(child: Text('What do you want to add?'.tr(), style: text.headlineSmall)),
            IconButton.filledTonal(
                tooltip: 'Close'.tr(), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, size: 20)),
          ]),
          PillTabs<AddTab>(
              items: {AddTab.accounts: 'Accounts'.tr(), AddTab.own: 'What you own'.tr(), AddTab.plan: 'Plan'.tr()},
              value: _tab,
              onChanged: (t) => setState(() => _tab = t)),
          Flexible(
            child: SingleChildScrollView(
              // The next tab starts from its top.
              key: ValueKey(_tab),
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                _ItemCard(_items[_tab]!, (form) => Navigator.pop(context, form)),
                if (_tab == AddTab.own)
                  TextButton(
                      onPressed: () => Navigator.pop(context, const DebtSheet(installment: true)),
                      child: Text('Still paying for it? Add what is left as installments too'.tr(), textAlign: TextAlign.center)),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
