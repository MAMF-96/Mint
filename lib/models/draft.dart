import 'dart:convert';

import 'enums.dart';

/// Something added from the home screen while there is a PIN. It waits for the
/// user to confirm it in the app, and counts nowhere until then.
class Draft {
  const Draft({
    this.key = '', required this.type, required this.amount, required this.currency, required this.date, this.account, //
    this.category, this.title = '', this.note = '', this.repeat, this.subscription = false,
  });

  /// Its name in the settings. Each has one of its own, so two writers never lose one.
  final String key;
  static const prefix = 'draft:';

  final TxType type;
  final int amount;
  final String currency, title, note;
  final DateTime date;
  final int? account, category;
  final Frequency? repeat;
  final bool subscription;

  String toJson() => jsonEncode({
        'type': type.name, 'amount': amount, 'currency': currency, 'date': date.millisecondsSinceEpoch, 'account': account, //
        'category': category, 'title': title, 'note': note, 'repeat': repeat?.name, 'subscription': subscription,
      });

  /// Null for what a damaged backup holds.
  static Draft? read(String key, String json) {
    try {
      final j = jsonDecode(json) as Map;
      final type = TxType.values.byName(j['type'] as String);
      if (!type.isExpense && !type.isIncome) return null;
      return Draft(
        key: key, type: type, amount: j['amount'] as int, currency: j['currency'] as String, //
        date: DateTime.fromMillisecondsSinceEpoch(j['date'] as int), account: j['account'] as int?, category: j['category'] as int?,
        title: j['title'] as String, note: j['note'] as String,
        repeat: j['repeat'] == null ? null : Frequency.values.byName(j['repeat'] as String), subscription: j['subscription'] as bool,
      );
    } catch (_) {
      return null;
    }
  }
}
