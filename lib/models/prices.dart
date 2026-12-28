import 'dart:convert';

import 'enums.dart';
import 'money.dart';

const goldKarats = [24, 21, 18];

/// The karat in a name like "21k bracelet" or "سلسلة عيار 21".
int? karatIn(String name) {
  final m = RegExp(r'عيار\s*(24|21|18)(?!\d)|(?<!\d)(24|21|18)\s*(?:k|ct|ق)').firstMatch(asciiDigits(name).toLowerCase());
  return m == null ? null : int.parse(m[1] ?? m[2]!);
}

/// What the price of 24 karat gold makes a gram of [karat] worth.
int goldPriceFor(int karat, int price24) => (price24 * karat / 24).round();

/// Whether a price just saved is the user's own. Null when it did not change, so what was known stays.
bool? isTyped(int price, int? old, int? online) => price == online ? false : price == old ? null : true;

/// World prices of one day: how much of each currency, or ounces of a metal, one US dollar buys.
class Prices {
  const Prices._(this.date, this._perUsd, this._doubt);
  final DateTime date;
  final Map<String, double> _perUsd;

  /// Prices far from the day before. One is believed when the next day agrees with it.
  final Map<String, double> _doubt;

  static const _gramsPerOunce = 31.1034768;

  /// The prices in [text], from the internet or from [encode]. Null when it is
  /// not such a file. A price more than 40% away from [last] waits for a second day.
  static Prices? parse(String? text, {Prices? last}) {
    final Object? json;
    try {
      json = jsonDecode(text ?? '');
    } on FormatException {
      return null;
    }
    if (json case {'date': String day, 'usd': Map usd}) {
      final date = DateTime.tryParse(day);
      final perUsd = _numbers(usd), doubt = <String, double>{};
      if (date == null || perUsd['usd'] != 1) return null;
      if (last == null) return Prices._(date, perUsd, _numbers(json['doubt']));
      if (date.isBefore(last.date)) return last;
      // What this file leaves out keeps its last price, or the next one would have nothing to be checked against.
      for (final MapEntry(:key, :value) in last._perUsd.entries) {
        perUsd.putIfAbsent(key, () => value);
      }
      for (final MapEntry(key: code, value: price) in perUsd.entries.toList()) {
        final old = last._perUsd[code], doubted = last._doubt[code];
        if (old == null || _near(price, old)) continue;
        if (doubted != null && _near(price, doubted) && date.isAfter(last.date)) continue;
        perUsd[code] = old;
        doubt[code] = price;
      }
      return Prices._(date, perUsd, doubt);
    }
    return null;
  }

  static bool _near(double a, double b) => a / b < 1.4 && b / a < 1.4;

  /// Three letters leave out most coins and tokens. The limits leave out what no price can be.
  static Map<String, double> _numbers(Object? map) => {
        if (map is Map)
          for (final MapEntry(:key, :value) in map.entries)
            if (key is String && RegExp(r'^[a-z]{3}$').hasMatch(key) && value is num && value > 1e-12 && value < 1e12)
              key: value.toDouble(),
      };

  String encode() => jsonEncode({'date': date.toIso8601String(), 'usd': _perUsd, 'doubt': _doubt});

  /// One unit of [currency] in [base], or null when either has no price.
  double? rate(String currency, String base) =>
      switch ((_perUsd[currency.toLowerCase()], _perUsd[base.toLowerCase()])) {
        (final from?, final to?) => double.parse((to / from).toStringAsPrecision(8)),
        _ => null,
      };

  /// One pure gram, in minor units of [currency].
  int? _gram(String metal, String currency) => switch ((_perUsd[metal], _perUsd[currency.toLowerCase()])) {
        (final ounces?, final money?) => (money / ounces / _gramsPerOunce * minorUnits(currency)).round(),
        _ => null,
      };

  int? gold24(String currency) => _gram('xau', currency);

  /// One gram of something owned. Null for what has no world price, such as gold
  /// of an unknown karat or silver whose name says it is mixed ("925").
  int? gram(AssetKind kind, String currency, {int? karat, String name = ''}) => switch (kind) {
        AssetKind.gold when karat != null => switch (gold24(currency)) { final p? => goldPriceFor(karat, p), null => null },
        AssetKind.silver when !RegExp(r'(?<!\d)(9[0-5]\d|800|600)(?!\d)').hasMatch(asciiDigits(name)) =>
          _gram('xag', currency),
        _ => null,
      };
}
