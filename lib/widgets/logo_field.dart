import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/brands.dart';
import '../providers/providers.dart';
import '../services/logo_service.dart';
import 'common.dart';
import 'fields.dart';
import 'theme.dart';

/// A name with its picture beside it. Mint looks for a logo by itself once a name it does not
/// know is typed, and the picture, or the bubble under it, opens the others.
class LogoField extends ConsumerStatefulWidget {
  const LogoField(this.controller, this.label, this.look, {super.key, this.hint, this.onChanged, this.offer = true});
  final TextEditingController controller;
  final String label;
  final String? hint;
  final (String, Color) look;
  final ValueChanged<String>? onChanged;

  /// Whether this is the name of a company, to search for by itself. Never for what may be a
  /// person or a single payment: those are searched for only when the user taps Search.
  final bool offer;

  @override
  ConsumerState<LogoField> createState() => _LogoFieldState();
}

class _LogoFieldState extends ConsumerState<LogoField> {
  Timer? _pause;
  bool _busy = false;

  /// What was found, and for which name.
  ({String name, List<FoundLogo> logos})? _found;

  /// The name that got a logo here without being asked, to take it back while typing goes on.
  String? _given;

  String get _name => widget.controller.text.trim();
  bool get _auto => widget.offer && ref.read(settingsProvider).findLogos;

  @override
  void dispose() {
    _pause?.cancel();
    super.dispose();
  }

  void _typed(String text) {
    widget.onChanged?.call(text);
    _pause?.cancel();
    final name = _name, given = _given;
    if (given != null && given != name) {
      _given = null;
      unawaited(ref.read(logoServiceProvider).suggest(given, null));
    }
    if (_auto && logoWords(name).length > 2 && brandOf(name) == null && ownLogoKey(name, ownLogos.value) == null && _found?.name != name) {
      _pause = Timer(const Duration(milliseconds: 900), () => _search(name));
    }
  }

  Future<void> _search(String name) async {
    final service = ref.read(logoServiceProvider), words = logoWords(name);
    setState(() => _busy = true);
    List<FoundLogo>? logos;
    try {
      logos = await service.find(words);
    } on Exception {
      // Nobody asked for this search, so nobody is told. The button under the name still searches.
    }
    if (!mounted) return;
    setState(() => _busy = false);
    // Typed on, or chose one, while it searched.
    if (logos == null || name != _name) return;
    setState(() => _found = (name: name, logos: logos!));
    final best = likelyLogo(words, logos);
    if (best == null || ownLogoKey(name, ownLogos.value) != null) return;
    _given = name;
    await service.suggest(name, best.image);
  }

  void _open() {
    FocusScope.of(context).unfocus();
    final name = _name;
    showSheet<void>(context, LogoSheet(name, widget.look, found: _found?.name == name ? _found!.logos : null, auto: _auto));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([widget.controller, ownLogos]),
      builder: (context, _) {
        final name = _name, colors = Theme.of(context).colorScheme;
        final has = brandOf(name) != null || ownLogoKey(name, ownLogos.value) != null;
        final found = _found?.name == name ? _found!.logos.length : 0;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(spacing: 12, children: [
            Semantics(
              button: true,
              label: 'Find a logo'.tr(),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _open,
                child: Stack(clipBehavior: Clip.none, children: [
                  Mark(widget.look, name: name, size: 48),
                  if (_busy || has)
                    PositionedDirectional(
                      end: -6,
                      bottom: -6,
                      child: Container(
                        width: 22,
                        height: 22,
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                            color: colors.primary, shape: BoxShape.circle, border: Border.all(color: colors.surface, width: 2)),
                        child: _busy
                            ? CircularProgressIndicator(strokeWidth: 2, color: colors.onPrimary)
                            : FittedBox(child: Icon(Icons.edit, color: colors.onPrimary)),
                      ),
                    ),
                ]),
              ),
            ),
            Expanded(child: TextInput(widget.controller, widget.label, hint: widget.hint, onChanged: _typed)),
          ]),
          if (found > 0)
            _Bubble(
                has
                    ? 'Not the right logo? Tap to change it.'.tr()
                    : trCount(found, 'Mint found 1 picture. Is it the right one?', 'Mint found {n} pictures. Tap to choose.'),
                _open)
          else if (widget.offer && !_busy && name.length > 1 && !has)
            TextButton.icon(
                onPressed: _open, icon: const Icon(Icons.image_search_outlined), label: Text('Find its logo on the internet'.tr())),
        ]);
      });
}

/// A few words that point up at the picture.
class _Bubble extends StatelessWidget {
  const _Bubble(this.text, this.onTap);
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      button: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, top: 8),
          child: ClipPath(
              clipper: const _Tip(), child: Container(width: 16, height: 8, color: colors.primaryContainer)),
        ),
        Material(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                Flexible(child: Text(text, style: TextStyle(color: colors.onPrimaryContainer))),
                Icon(Icons.chevron_right, size: 20, color: colors.onPrimaryContainer),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _Tip extends CustomClipper<Path> {
  const _Tip();
  @override
  Path getClip(Size size) => Path()
    ..moveTo(0, size.height)
    ..lineTo(size.width / 2, 0)
    ..lineTo(size.width, size.height)
    ..close();
  @override
  bool shouldReclip(_Tip old) => false;
}

/// Every logo found for a name. With [auto] it searches as it opens, unless [found] is known already.
class LogoSheet extends ConsumerStatefulWidget {
  const LogoSheet(this.name, this.look, {super.key, this.found, this.auto = false});
  final String name;
  final List<FoundLogo>? found;
  final bool auto;
  final (String, Color) look;

  @override
  ConsumerState<LogoSheet> createState() => _LogoSheetState();
}

class _LogoSheetState extends ConsumerState<LogoSheet> {
  late final _words = TextEditingController(text: widget.auto ? logoWords(widget.name) : widget.name);
  late List<FoundLogo>? _found = widget.found;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.auto && widget.found == null) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _search() : null);
  }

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
        // What Mint chose by itself gives way.
        if (logo != null) await ref.read(logoServiceProvider).suggest(name, null);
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
