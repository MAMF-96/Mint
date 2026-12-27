import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/dates.dart';
import '../repositories/ledger_repository.dart';

const gap = SizedBox(height: 12, width: 12);
const pagePadding = EdgeInsets.fromLTRB(16, 8, 16, 96);

String shortDate(DateTime d) =>
    d.year == DateTime.now().year ? DateFormat('d MMM').format(d) : DateFormat('d MMM yyyy').format(d);

String relativeDay(DateTime d, DateTime today) => switch (daysBetween(today, d)) {
      0 => 'Today',
      1 => 'Tomorrow',
      -1 => 'Yesterday',
      < 0 && final n => '${-n} days late',
      < 7 && final n => 'In $n days',
      _ => shortDate(d),
    };

class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.action, this.onAction, required this.children});
  final String title;
  final String? action;
  final VoidCallback? onAction;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 48,
            child: Row(children: [
              const SizedBox(width: 4),
              Expanded(
                  child: Semantics(
                      header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium))),
              if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
            ]),
          ),
          Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
        ]),
      );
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
          text: '${currencies.join(', ')} not included in totals. Set the exchange rate.',
          onTap: onTap);
}

/// Money that keeps one line and shrinks instead of overflowing.
class BigMoney extends StatelessWidget {
  const BigMoney(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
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
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.42),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(text,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(color: color ?? Theme.of(context).colorScheme.onSurface)),
        ),
      );
}

Future<T?> showSheet<T>(BuildContext context, Widget child) => showModalBottomSheet<T>(
    context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => child);

/// A form in a bottom sheet. [onSave] closes it on success; a [RuleException]
/// is shown above the button instead.
class FormSheet extends StatefulWidget {
  const FormSheet({super.key, required this.title, required this.children, required this.onSave, this.saveLabel = 'Save', this.onDelete});
  final String title, saveLabel;
  final List<Widget> children;
  final Future<void> Function() onSave;

  /// Returns false to keep the sheet open.
  final Future<bool> Function()? onDelete;

  @override
  State<FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<FormSheet> {
  String? _error;
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action) async {
    setState(() => (_busy = true, _error = null));
    try {
      if (await action() && mounted) return Navigator.of(context).pop();
    } on RuleException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Could not save: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.titleLarge)),
            if (widget.onDelete != null)
              IconButton(
                  tooltip: 'Delete',
                  onPressed: _busy ? null : () => _run(widget.onDelete!),
                  icon: const Icon(Icons.delete_outline)),
          ]),
          gap,
          Flexible(
            child: SingleChildScrollView(
              // Room for the first field's floating label.
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: widget.children),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            ),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _busy
                ? null
                : () => _run(() async {
                      await widget.onSave();
                      return true;
                    }),
            child: Text(widget.saveLabel),
          ),
        ]),
      );
}

Future<bool> confirm(BuildContext context, String title, String body, {String action = 'Delete'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

void toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

/// Runs an action outside a form and reports a failure in a dialog.
Future<void> guarded(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('That did not work'),
        content: Text('$e'),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }
}
