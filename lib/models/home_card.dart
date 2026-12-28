import '../l10n/tr.dart';

/// The cards of Home. Stored by name in Settings and in backups: renaming one hides it.
enum HomeCard {
  accounts('Accounts'),
  recent('Recent transactions'),
  upcoming('Coming up'),
  spending('Spending this month'),
  budgets('Budgets'),
  goals('Goals'),
  subscriptions('Subscriptions'),
  month('This month at a glance'),
  income('Next income'),
  owned('What you own'),
  shortcuts('Shortcuts');

  const HomeCard(this._label);
  final String _label;
  String get label => _label.tr();

  /// What Home shows until the user changes it.
  static const usual = [accounts, recent, upcoming, spending];
}
