import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/prices.dart';
import '../providers/providers.dart';
import '../widgets/common.dart';

/// Under a gold or silver price field: where the price comes from, and the way back to it.
class WorldPriceNote extends StatelessWidget {
  const WorldPriceNote(this.prices, {super.key, this.onUse});
  final Prices prices;
  final VoidCallback? onUse;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            'World price of {date}. Shops in Egypt add a making charge and may differ, so you can type your own.'
                .tr({'date': shortDate(prices.date)}),
            style: Theme.of(context).textTheme.bodySmall),
        if (onUse != null)
          TextButton.icon(
              onPressed: onUse, icon: const Icon(Icons.cloud_download_outlined), label: Text('Use the internet price'.tr())),
      ]);
}

/// Asks once, because the prices of the internet replace the ones typed before 1.9.
Future<void> askAboutPrices(BuildContext context, WidgetRef ref) async {
  final dao = ref.read(dbProvider).settingsDao, prices = ref.read(onlinePricesProvider);
  final yes = await confirm(
      context, 'Get currency and gold prices from the internet?'.tr(),
      'They replace the rates and the gold and silver prices you typed. Mint only downloads prices. Nothing about you or your money is sent. You can change this in Settings.'.tr(),
      action: 'Use internet prices');
  await dao.put('onlinePrices', '$yes');
  if (yes && context.mounted) await guarded(context, () => prices.refresh(DateTime.now(), force: true));
}

/// The switch, the day of the prices and the button to get new ones.
class OnlinePricesCard extends ConsumerStatefulWidget {
  const OnlinePricesCard({super.key});
  @override
  ConsumerState<OnlinePricesCard> createState() => _OnlinePricesCardState();
}

class _OnlinePricesCardState extends ConsumerState<OnlinePricesCard> {
  bool _busy = false;

  Future<void> _refresh() => guarded(context, () async {
        setState(() => _busy = true);
        try {
          await ref.read(onlinePricesProvider).refresh(DateTime.now(), force: true);
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        if (mounted) toast(context, 'Prices updated'.tr());
      });

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    return Card(
      child: Column(children: divided([
        SwitchListTile(
            secondary: const Icon(Icons.cloud_download_outlined),
            title: Text('Prices from the internet'.tr()),
            subtitle: Text(
                'Exchange rates, gold and silver. Mint only downloads prices. Nothing about you or your money is sent.'.tr()),
            value: s.onlinePrices,
            onChanged: _busy
                ? null
                : (on) async {
                    await guarded(context, () => ref.read(dbProvider).settingsDao.put('onlinePrices', '$on'));
                    if (on && mounted) await _refresh();
                  }),
        if (s.onlinePrices)
          ListTile(
            title: Text(s.prices == null ? 'No prices yet'.tr() : 'Prices of {date}'.tr({'date': shortDate(s.prices!.date)})),
            subtitle: Text('Mint looks for new ones twice a day, when you open it.'.tr()),
            trailing: IconButton(
                tooltip: 'Get the newest prices'.tr(),
                onPressed: _busy ? null : _refresh,
                icon: _busy
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh)),
          ),
      ])),
    );
  }
}
