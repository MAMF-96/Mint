import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/brands.dart';
import '../providers/providers.dart';
import '../services/logo_service.dart';
import 'common.dart';
import 'fields.dart';
import 'theme.dart';

/// A name with its picture beside it. Tapping the picture looks for a logo on the internet.
class LogoField extends StatelessWidget {
  const LogoField(this.controller, this.label, this.look, {super.key, this.hint, this.onChanged, this.offer = true});
  final TextEditingController controller;
  final String label;
  final String? hint;
  final (String, Color) look;
  final ValueChanged<String>? onChanged;

  /// Whether to say so in words too, while the name has no logo.
  final bool offer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([controller, ownLogos]),
      builder: (context, _) {
        final name = controller.text.trim();
        void search() {
          FocusScope.of(context).unfocus();
          showSheet<void>(context, LogoSheet(name, look));
        }

        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(spacing: 12, children: [
            Semantics(
              button: true,
              label: 'Find a logo'.tr(),
              child: InkWell(borderRadius: BorderRadius.circular(14), onTap: search, child: Mark(look, name: name, size: 48)),
            ),
            Expanded(child: TextInput(controller, label, hint: hint, onChanged: onChanged)),
          ]),
          if (offer && name.length > 1 && brandOf(name) == null && ownLogoKey(name, ownLogos.value) == null)
            TextButton.icon(
                onPressed: search, icon: const Icon(Icons.image_search_outlined), label: Text('Find its logo on the internet'.tr())),
        ]);
      });
}

/// Searches only when asked to, so nothing is sent by opening it.
class LogoSheet extends ConsumerStatefulWidget {
  const LogoSheet(this.name, this.look, {super.key});
  final String name;
  final (String, Color) look;

  @override
  ConsumerState<LogoSheet> createState() => _LogoSheetState();
}

class _LogoSheetState extends ConsumerState<LogoSheet> {
  late final _words = TextEditingController(text: widget.name);
  List<FoundLogo>? _found;
  bool _busy = false;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _search() => guarded(context, () async {
        final words = _words.text.trim();
        if (words.isEmpty || _busy) return;
        FocusScope.of(context).unfocus();
        setState(() => (_busy = true, _found = null));
        try {
          final found = await ref.read(logoServiceProvider).find(words);
          if (mounted) setState(() => _found = found);
        } finally {
          if (mounted) setState(() => _busy = false);
        }
      });

  /// For "Toyota" found while adding "Toyota Corolla", every Toyota gets it. Only the first
  /// words count: "bill" in "Water bill" is in the names of others too.
  Future<void> _keep(FoundLogo? logo) => guarded(context, () async {
        final words = _words.text.trim(), name = widget.name;
        final shared = '${foldName(name)} '.startsWith('${foldName(words)} ') || foldName(name).isEmpty;
        await ref.read(logoServiceProvider).keep(shared && logo != null ? words : name, logo?.image);
        if (mounted) Navigator.pop(context);
      });

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return FormSheet(title: 'Find a logo'.tr(), children: [
      Row(spacing: 8, children: [
        Expanded(
          child: TextField(
              controller: _words,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(labelText: 'Name of the company'.tr())),
        ),
        IconButton.filled(
            tooltip: 'Search'.tr(), onPressed: _busy ? null : _search, icon: const Icon(Icons.search)),
      ]),
      Text('Only these words are sent, to Wikipedia\'s picture library and Apple\'s app list. Nothing about your money is.'.tr(),
          style: Theme.of(context).textTheme.bodySmall),
      if (_busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
      if (found != null && found.isEmpty)
        Semantics(liveRegion: true, child: Text('No logo was found. Try the name in English, or a shorter one.'.tr())),
      if (found != null && found.isNotEmpty)
        PictureCard('Tap the right one', [
          for (final f in found)
            (mark: LogoImage(f.image, size: 56), label: f.name, selected: false, onTap: () => _keep(f)),
        ]),
      if (ownLogoKey(widget.name, ownLogos.value) != null)
        TextButton(onPressed: () => _keep(null), child: Text('Remove the logo you chose'.tr())),
    ]);
  }
}
