import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/dates.dart';
import '../repositories/ledger_repository.dart';
import 'outcome.dart';
import 'theme.dart';

const gap = SizedBox(height: 12, width: 12);
const pagePadding = EdgeInsets.fromLTRB(16, 8, 16, 96);

// Loads the Arabic month names, which only MaterialApp would do otherwise. Widgets and reminders can come first.
final _arabic = () {
  GlobalMaterialLocalizations.delegate.load(const Locale('ar'));
  DateFormat.useNativeDigitsByDefaultFor('ar', false);
  return 'ar';
}();

String get dateLocale => useArabic ? _arabic : 'en_US';

/// A date format in the app's language, with digits 0-9 in both. [pattern] can
/// be a skeleton: 'yMMMM' is "March 2027" and "مارس 2027".
DateFormat dateFormat(String pattern) => DateFormat(pattern, dateLocale);

String shortDate(DateTime d) => dateFormat(d.year == DateTime.now().year ? 'd MMM' : 'd MMM yyyy').format(d);

String relativeDay(DateTime d, DateTime today) => switch (daysBetween(today, d)) {
      0 => 'Today'.tr(),
      1 => 'Tomorrow'.tr(),
      -1 => 'Yesterday'.tr(),
      < 0 && final n => trCount(-n, '{n} days late', '{n} days late'),
      < 7 && final n => trCount(n, 'In {n} days', 'In {n} days'),
      _ => shortDate(d),
    };

/// The next due date inside a sentence, like "next in 3 days" or "2 days late".
String nextDay(DateTime d, DateTime today) => d.isBefore(today) ? _inline(d, today) : 'next {day}'.tr({'day': _inline(d, today)});

String _inline(DateTime d, DateTime today) {
  final s = relativeDay(d, today);
  return s[0].toLowerCase() + s.substring(1);
}

/// For things that already happened: nothing is late.
String pastDay(DateTime d, DateTime today) => daysBetween(today, d).abs() > 1 ? shortDate(d) : relativeDay(d, today);

/// Rows in a card under a heading. With a [total] the heading is a quiet
/// caption with the sum beside it.
class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.action, this.onAction, this.total, this.boxed = true, required this.children});
  final String title;
  final String? action, total;
  final VoidCallback? onAction;

  /// False when the children bring their own cards.
  final bool boxed;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            const SizedBox(width: 4),
            Expanded(
                child: Semantics(
                    header: true,
                    child: total == null
                        ? Text(title, style: text.titleMedium)
                        : Text(title.toUpperCase(), semanticsLabel: title, style: text.labelMedium))),
            if (total != null) RowMoney(total!),
            if (action != null)
              TextButton(
                  onPressed: onAction,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(action!, semanticsLabel: '$action, $title'),
                    if (action != 'Add'.tr()) const Icon(Icons.chevron_right, size: 18),
                  ])),
          ]),
        ),
        boxed
            ? Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: divided(children)))
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: children),
      ]),
    );
  }
}

/// Hairlines between rows, clear of the leading mark.
List<Widget> divided(List<Widget> rows) => [
      for (final (i, r) in rows.indexed) ...[if (i > 0) const Divider(indent: 16, endIndent: 16), r],
    ];

/// A page that opens on a full-width coloured header shaped like a leaf tip.
class HeroPage extends StatelessWidget {
  const HeroPage({super.key, required this.header, required this.children});
  final Widget header;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final shade = context.hero.fill;
    return AnnotatedRegion(
      value: barsOn(Theme.of(context).brightness),
      child: Column(children: [
        // Stays put, so the status bar is readable at any scroll position.
        Container(height: MediaQuery.paddingOf(context).top, color: shade),
        Expanded(
          child: ListView(padding: tabPadding(context).copyWith(left: 0, right: 0, top: 0), children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              decoration: BoxDecoration(
                  color: shade, borderRadius: const BorderRadiusDirectional.only(bottomEnd: Radius.circular(72))),
              child: header,
            ),
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
          ]),
        ),
      ]),
    );
  }
}

/// A tab that opens on a large title.
class TitledPage extends StatelessWidget {
  const TitledPage(this.title, {super.key, this.action, required this.children});
  final String title;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
        value: barsOn(Theme.of(context).brightness),
        child: SafeArea(
          bottom: false,
          child: ListView(padding: tabPadding(context), children: [
            Row(children: [
              const SizedBox(width: 4),
              Expanded(
                  child: Semantics(
                      header: true, child: Text(title, style: Theme.of(context).textTheme.headlineMedium))),
              action ?? const SizedBox(height: 48),
            ]),
            gap,
            ...children,
          ]),
        ),
      );
}

/// Inside the shell the body's bottom inset includes the floating tab bar.
EdgeInsets tabPadding(BuildContext context) =>
    EdgeInsets.fromLTRB(16, 8, 16, MediaQuery.paddingOf(context).bottom + 24);

/// One choice out of a few, on a rounded track.
class PillTabs<T> extends StatelessWidget {
  const PillTabs({super.key, required this.items, required this.value, required this.onChanged});
  final Map<T, String> items;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelLarge;
    final thumb = context.isDark ? const Color(0xFF67736F) : Colors.white;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: ShapeDecoration(
          color: scheme.surfaceContainerHighest,
          shape: const StadiumBorder()),
      child: Row(children: [
        for (final e in items.entries)
          Expanded(
            child: Semantics(
              button: true,
              selected: e.key == value,
              child: Material(
                color: e.key == value ? thumb : Colors.transparent,
                shape: StadiumBorder(
                    side: e.key == value ? BorderSide(color: scheme.primary, width: 1.5) : BorderSide.none),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onChanged(e.key),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(e.value,
                            style: style?.copyWith(
                                color: scheme.onSurface))),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// A quiet button on a coloured header: round, or a pill with a [label].
class HeroButton extends StatelessWidget {
  const HeroButton(this.icon, this.tooltip, this.onTap, {super.key, this.dot = false});
  final IconData icon;
  final String tooltip;

  /// Says that something waits behind the button.
  final bool dot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      style: IconButton.styleFrom(
          fixedSize: const Size.square(48), backgroundColor: context.hero.button, foregroundColor: context.hero.ink),
      icon: Badge(isLabelVisible: dot, child: Icon(icon)));
}

/// The rare fields of a form, out of the way until asked for.
class MoreOptions extends StatefulWidget {
  const MoreOptions({super.key, this.open = false, required this.children});

  /// Whether it starts open, as when one of them is already used.
  final bool open;
  final List<Widget> children;
  @override
  State<MoreOptions> createState() => _MoreOptionsState();
}

class _MoreOptionsState extends State<MoreOptions> {
  late bool _open = widget.open;

  @override
  void didUpdateWidget(MoreOptions old) {
    super.didUpdateWidget(old);
    // A photo loads after the form is shown.
    if (widget.open && !old.open) _open = true;
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
        Semantics(
          expanded: _open,
          child: TextButton.icon(
              style: TextButton.styleFrom(alignment: AlignmentDirectional.centerStart, minimumSize: const Size(48, 48)),
              onPressed: () => setState(() => _open = !_open),
              icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
              label: Text('More options'.tr())),
        ),
        if (_open) ...widget.children,
      ]);
}

class EmptyHint extends StatelessWidget {
  const EmptyHint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Text(text,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

class Notice extends StatelessWidget {
  const Notice({super.key, required this.icon, required this.text, this.onTap, this.warning = false});
  final IconData icon;
  final String text;
  final VoidCallback? onTap;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final fg = warning ? c.onErrorContainer : c.onSecondaryContainer;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        color: warning ? c.errorContainer : c.secondaryContainer,
        child: ListTile(
          leading: Icon(icon, color: fg),
          title: Text(text, style: TextStyle(color: fg, fontSize: 14)),
          trailing: onTap == null ? null : Icon(Icons.chevron_right, color: fg),
          onTap: onTap,
        ),
      ),
    );
  }
}

/// Tells the user which currencies are left out of totals.
class MissingRates extends StatelessWidget {
  const MissingRates(this.currencies, {super.key, this.onTap});
  final Set<String> currencies;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => currencies.isEmpty
      ? const SizedBox.shrink()
      : Notice(
          icon: Icons.currency_exchange,
          warning: true,
          text: '{currencies} not included in totals. Set the exchange rate.'.tr({'currencies': currencies.join(', ')}),
          onTap: onTap);
}

/// Money that keeps one line and shrinks instead of overflowing.
class BigMoney extends StatelessWidget {
  const BigMoney(this.text, {super.key, this.style, this.alignment = AlignmentDirectional.centerStart});
  final String text;
  final AlignmentGeometry alignment;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(text, maxLines: 1, style: style ?? Theme.of(context).textTheme.titleLarge));
}

/// An amount at the end of a list row. A long one shrinks: a ListTile cannot
/// lay out a trailing widget as wide as itself.
class RowMoney extends StatelessWidget {
  const RowMoney(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(
            // Large text leaves less room for the row's name.
            maxWidth: MediaQuery.sizeOf(context).width * (MediaQuery.textScalerOf(context).scale(1) > 1.3 ? 0.36 : 0.42)),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerEnd,
          child: Text(text,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(color: color ?? Theme.of(context).colorScheme.onSurface)),
        ),
      );
}

/// Rebuilds every widget and keeps its state. For values read from a global,
/// which nothing listens to.
void rebuildAll() {
  void visit(Element e) {
    e.markNeedsBuild();
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
}

Future<T?> showSheet<T>(BuildContext context, Widget child) => showModalBottomSheet<T>(
    context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => child);

/// A form in a bottom sheet. [onSave] closes it on success; a [RuleException]
/// is shown above the button instead.
class FormSheet extends StatefulWidget {
  const FormSheet({super.key, required this.title, required this.children, this.onSave, this.saveLabel = 'Save', this.onDelete, this.outcome, this.next, this.danger = false, this.lazy = false});
  final String title, saveLabel;

  /// What to open once it is saved, if anything.
  final Widget? Function()? next;

  /// Builds only what is near the screen: for long lists of pictures. A field
  /// that scrolls away loses what it keeps to itself.
  final bool lazy;

  /// The button deletes something for good, so it does not look like Save.
  final bool danger;

  /// Stays in sight above the button while there is room for it.
  final Outcome? outcome;
  final List<Widget> children;
  /// Null when tapping something in the form is all there is to do.
  final Future<void> Function()? onSave;

  /// Returns false to keep the sheet open.
  final Future<bool> Function()? onDelete;

  @override
  State<FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<FormSheet> {
  String? _error;
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action, {Widget? Function()? next}) async {
    setState(() => (_busy = true, _error = null));
    try {
      if (await action() && mounted) {
        final navigator = Navigator.of(context), sheet = next?.call();
        navigator.pop();
        if (sheet != null) showSheet<void>(navigator.context, sheet);
        return;
      }
    } on RuleException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'It was not saved. Your data did not change. Try again.'.tr();
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final outcome = widget.outcome?.isEmpty ?? true ? null : widget.outcome;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final roomy = MediaQuery.sizeOf(context).height - keyboard > 600 && MediaQuery.textScalerOf(context).scale(1) <= 1.3;
    return Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + keyboard),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.headlineSmall)),
            if (widget.onDelete != null)
              IconButton(
                  tooltip: 'Delete'.tr(),
                  onPressed: _busy ? null : () => _run(widget.onDelete!),
                  icon: const Icon(Icons.delete_outline)),
            IconButton.filledTonal(
                tooltip: 'Close'.tr(), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, size: 20)),
          ]),
          gap,
          Flexible(
            child: widget.lazy ? ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: 8),
              itemCount: widget.children.length,
              itemBuilder: (_, i) => widget.children[i],
              separatorBuilder: (_, _) => gap,
            ) : SingleChildScrollView(
              // Room for the first field's floating label.
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [...widget.children, if (!roomy) ?outcome]),
            ),
          ),
          if (roomy && outcome != null) Padding(padding: const EdgeInsets.only(top: 12), child: outcome),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            ),
          if (widget.onSave != null) const SizedBox(height: 16),
          if (widget.onSave case final save?) FilledButton(
            style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                backgroundColor: widget.danger ? Theme.of(context).colorScheme.error : null,
                foregroundColor: widget.danger ? Theme.of(context).colorScheme.onError : null),
            onPressed: _busy
                ? null
                : () => _run(() async {
                      await save();
                      return true;
                    }, next: widget.next),
            child: Text(widget.saveLabel.tr()),
          ),
        ]),
      );
  }
}

Future<bool> confirm(BuildContext context, String title, String body, {String action = 'Delete'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel'.tr())),
          FilledButton(
              // What cannot be undone does not look like Save.
              style: const {'Delete', 'Remove', 'Replace'}.contains(action)
                  ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error, foregroundColor: Theme.of(c).colorScheme.onError)
                  : null,
              onPressed: () => Navigator.pop(c, true),
              child: Text(action.tr())),
        ],
      ),
    ) ??
    false;

void toast(BuildContext context, String text, {VoidCallback? onUndo}) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      persist: false,
      action: onUndo == null ? null : SnackBarAction(label: 'Undo'.tr(), onPressed: onUndo)));

/// Runs an action outside a form and reports a failure in a dialog.
Future<void> guarded(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('That did not work'.tr()),
        content: Text(e is RuleException ? e.message : 'Something went wrong. Try again.'.tr()),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('OK'.tr()))],
      ),
    );
  }
}
