import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/brands.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'quick_entry_sheet.dart';

/// Services people pay for again and again. Each has a logo in brands.dart.
const subscriptionNames = [
  'Netflix', 'YouTube Premium', 'Spotify', 'Anghami', 'Shahid VIP', 'Watch It', 'OSN+', 'Disney+', 'Amazon Prime', //
  'Apple TV+', 'TOD TV', 'Yango Play', 'STARZPLAY', 'Crunchyroll', 'ChatGPT', 'Claude', 'Gemini', 'Copilot', 'Perplexity',
  'SuperGrok', 'Midjourney', 'Canva', 'Adobe', 'Notion', 'GitHub', 'Cursor', 'Microsoft 365', 'Google One', 'iCloud',
  'Dropbox', 'LinkedIn', 'NordVPN', 'Telegram', 'Snapchat', 'X Premium', 'Discord', 'Twitch', 'PlayStation', 'Xbox',
  'Nintendo', 'Roblox', 'Duolingo', 'Coursera', 'Udemy', "Gold's Gym",
];

/// Those [query] finds, in English or by their Arabic name.
List<String> findSubscriptions(String query) {
  final q = query.trim().toLowerCase(), brand = brandOf(query);
  return [for (final n in subscriptionNames) if (n.toLowerCase().contains(q) || brand != null && brandOf(n) == brand) n];
}

/// Picks the service, then asks for its price.
class SubscriptionSheet extends StatefulWidget {
  const SubscriptionSheet({super.key});
  @override
  State<SubscriptionSheet> createState() => _SubscriptionSheetState();
}

class _SubscriptionSheetState extends State<SubscriptionSheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _choose(String name) {
    Navigator.pop(context);
    showSheet(context, QuickEntrySheet(type: TxType.expense, repeat: Frequency.monthly, title: name, subscription: true));
  }

  @override
  Widget build(BuildContext context) {
    final found = findSubscriptions(_query.text);
    return FormSheet(
      title: 'Add subscription'.tr(),
      saveLabel: 'Close'.tr(),
      onSave: () async {},
      children: [
        TextInput(_query, 'Search for a service'.tr(), onChanged: (_) => setState(() {})),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Mark(categoryEmoji['subscription']!),
          title: Text('Something else'.tr()),
          subtitle: Text('Type its name yourself'.tr()),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _choose(_query.text.trim()),
        ),
        LayoutBuilder(builder: (context, box) {
          final across = max(2, box.maxWidth ~/ MediaQuery.textScalerOf(context).scale(96));
          return Wrap(children: [
            for (final n in found)
              SizedBox(
                width: box.maxWidth / across,
                child: Semantics(
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _choose(n),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                      child: Column(spacing: 6, children: [
                        Mark(categoryEmoji['subscription']!, size: 52, name: n),
                        Text(n, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                      ]),
                    ),
                  ),
                ),
              ),
          ]);
        }),
      ],
    );
  }
}
