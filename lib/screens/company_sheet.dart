import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/brands.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'accounts_screen.dart';

const _popular = ['NBE', 'Banque Misr', 'CIB', 'QNB', 'Banque du Caire', 'AAIB', 'AlexBank'];
const _banks = [
  'ABK Egypt', 'Abu Dhabi Commercial Bank', 'Abu Dhabi Islamic Bank', 'Al Baraka Bank', 'Arab Bank', 'Arab Investment Bank', //
  'Attijariwafa Bank', 'Crédit Agricole', 'EGBank', 'Egypt Post', 'Emirates NBD', 'FABMISR', 'Faisal Islamic Bank',
  'Housing and Development Bank', 'HSBC', 'KFH', 'Mashreq', 'NBK', 'SAIB', 'Suez Canal Bank', 'United Bank',
];
const _wallets = ['Vodafone Cash', 'Orange Cash', 'e& Cash', 'WE Pay'];
const _apps = ['Telda', 'Klivvr', 'MNT-Halan', 'Khazna', 'myFawry', 'Thndr', 'PayPal', 'Wise', 'Revolut', 'Binance'];

/// Where an account of [type] can be, by group. Each has a logo in brands.dart.
Map<String, List<String>> companiesFor(AccountType type) => switch (type) {
      AccountType.wallet => const {'E-wallets': _wallets, 'Apps': _apps},
      AccountType.card => const {'Popular': _popular, 'More banks': _banks},
      _ => const {'Popular': _popular, 'More banks': _banks, 'Apps': _apps},
    };

/// Picks the bank or app, then asks for the rest of the account.
class CompanySheet extends StatefulWidget {
  const CompanySheet(this.type, {super.key, this.onAdded}) : pick = false;

  /// Only gives back the name of the bank of a certificate.
  const CompanySheet.pick({super.key})
      : type = AccountType.card,
        onAdded = null,
        pick = true;

  /// As in [AccountSheet].
  final ValueChanged<int>? onAdded;
  final AccountType type;
  final bool pick;

  @override
  State<CompanySheet> createState() => _CompanySheetState();
}

class _CompanySheetState extends State<CompanySheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _choose(String name) {
    Navigator.pop(context, widget.pick ? name : null);
    if (widget.pick) return;
    showSheet<void>(context, AccountSheet(type: widget.type, name: name, credit: widget.type == AccountType.card, onAdded: widget.onAdded));
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.pick ? assetEmoji[AssetKind.certificate]! : accountEmoji[widget.type]!;
    final q = _query.text.trim().toLowerCase(), brand = brandOf(_query.text);
    bool fits(String n) =>
        n.toLowerCase().contains(q) || n.tr().contains(q) || brand != null && brandOf(n) == brand;
    final other = Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Mark(look),
        title: Text(q.isEmpty ? 'Not in the list'.tr() : 'Use "{name}"'.tr({'name': _query.text.trim()})),
        subtitle: q.isEmpty ? Text('Type its name yourself'.tr()) : null,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _choose(_query.text.trim()),
      ),
    );
    return FormSheet(
      lazy: true,
      title: widget.type == AccountType.wallet ? 'Which wallet?'.tr() : 'Which bank?'.tr(),
      children: [
        TextInput(_query, 'Search or type a name'.tr(), onChanged: (_) => setState(() {})),
        if (q.isNotEmpty) other,
        for (final MapEntry(key: group, value: names) in companiesFor(widget.type).entries)
          if (names.any(fits))
            PictureCard(group, [
              for (final n in names)
                if (fits(n)) (mark: Mark(look, name: n, size: 48), label: n.tr(), selected: false, onTap: () => _choose(n.tr())),
            ]),
        if (q.isEmpty) other,
      ],
    );
  }
}
