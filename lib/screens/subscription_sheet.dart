import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/brands.dart';
import '../widgets/common.dart';
import '../widgets/fields.dart';
import '../widgets/theme.dart';
import 'quick_entry_sheet.dart';

/// Services people pay for again and again, by group. Each has a logo in brands.dart, or a picture in [_plain].
const subscriptionGroups = {
  'Popular': [
    'Netflix', 'YouTube Premium', 'Spotify', 'Anghami', 'Shahid VIP', 'Watch It', 'OSN+', 'Disney+', 'Amazon Prime', //
    'ChatGPT', 'Claude', 'iCloud',
  ],
  'Phone & internet': ['Vodafone', 'Orange', 'e&', 'WE'],
  'Watch & listen': [
    'Apple TV+', 'Apple Music', 'TOD TV', 'beIN Sports', 'Yango Play', 'STARZPLAY', 'Jawwy TV', 'Viu', 'Weyyak', 'Deezer', //
    'HBO Max', 'Crunchyroll', 'Audible', 'Kindle Unlimited', 'Hulu', 'Paramount+', 'Peacock', 'Tidal', 'SoundCloud', 'Mubi',
    'Letterboxd', 'Rumble', 'Twitch', 'IPTV',
  ],
  'Smart tools': ['Gemini', 'Copilot', 'Perplexity', 'SuperGrok', 'Midjourney', 'Cursor', 'GitHub', 'Grammarly'],
  'Work & storage': [
    'Google One', 'Microsoft 365', 'Dropbox', 'Canva', 'Adobe', 'Notion', 'Figma', 'Todoist', 'Evernote', 'Apple One', 'GoDaddy', //
    'CamScanner', 'CapCut', 'Freepik', 'Notability', 'LinkedIn',
  ],
  'Chat & social': [
    'Telegram', 'Snapchat', 'X Premium', 'Discord', 'Instagram', 'WhatsApp Business', 'Truecaller', 'Getcontact', 'Slack', //
    'Zoom', 'Tinder', 'Bumble',
  ],
  'Privacy & security': ['NordVPN', 'ExpressVPN', 'Surfshark', '1Password'],
  'Games': ['PlayStation', 'Xbox', 'Nintendo', 'Roblox'],
  'Health & fitness': ['Gym', "Gold's Gym", 'Headspace', 'Calm', 'Strava', 'Peloton', 'MyFitnessPal'],
  'Learning & news': [
    'Duolingo', 'Coursera', 'Udemy', 'Skillshare', 'MasterClass', 'Blinkist', 'The New York Times', 'Medium', 'Substack', //
    'The Economist',
  ],
  'Shopping & more': ['Talabat Pro', 'Uber One', 'Telda', 'Fawry', 'Thndr', 'Apple Developer', 'Costco', 'Radarbot'],
};
final subscriptionNames = [for (final group in subscriptionGroups.values) ...group];

/// Those that are no company.
const _plain = {'Gym': 'sport', 'IPTV': 'fun'};

/// Those [query] finds, in English or by their Arabic name.
List<String> findSubscriptions(String query) {
  final q = query.trim().toLowerCase(), brand = brandOf(query);
  return [
    for (final n in subscriptionNames)
      if (n.toLowerCase().contains(q) || n.tr().contains(q) || brand != null && brandOf(n) == brand) n,
  ];
}

/// Picks the service, then asks for its price.
class SubscriptionSheet extends StatefulWidget {
  const SubscriptionSheet({super.key, this.account});
  final int? account;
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
    showSheet(context, QuickEntrySheet(type: TxType.expense, repeat: Frequency.monthly, title: name, subscription: true, account: widget.account));
  }

  @override
  Widget build(BuildContext context) {
    final found = findSubscriptions(_query.text).toSet();
    return FormSheet(
      lazy: true,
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
        for (final MapEntry(key: group, value: names) in subscriptionGroups.entries)
          if (names.any(found.contains))
            PictureCard(group, [
              for (final n in names)
                if (found.contains(n))
                  (
                    mark: Mark(categoryEmoji[_plain[n] ?? 'subscription']!, size: 48, name: n),
                    label: n.tr(),
                    selected: false,
                    onTap: () => _choose(n.tr()),
                  ),
            ]),
      ],
    );
  }
}
