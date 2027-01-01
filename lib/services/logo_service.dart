import 'dart:convert';

import 'package:flutter/services.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/brands.dart';
import '../repositories/ledger_repository.dart';

typedef FoundLogo = ({String name, Uint8List image});

/// Logos the user found on the internet for companies Mint has none for. The search is
/// in Logos.kt, and only the words typed for it leave the phone.
class LogoService {
  LogoService(this.db);
  final MintDatabase db;
  static const _channel = MethodChannel('mint/logos');

  Future<List<FoundLogo>> find(String words) async {
    try {
      final found = await _channel.invokeListMethod<Map>('find', {'words': words}) ?? const [];
      return [for (final f in found) (name: f['name'] as String, image: f['image'] as Uint8List)];
    } on PlatformException {
      throw RuleException('Could not search. Check your connection and try again.'.tr());
    }
  }

  /// Keeps [image] for every row that mentions [name], or forgets it when null.
  /// shortcut: kept in one setting, move to a table when people keep hundreds.
  Future<void> keep(String name, Uint8List? image) => db.transaction(() async {
        final all = readLogos((await db.settingsDao.readSettings())['logos']);
        final key = foldName(name);
        if (key.isEmpty) return;
        image == null ? all.remove(ownLogoKey(name, all)) : all[key] = image;
        await _save(all);
      });

  /// Keeps the logo Mint found by itself for exactly [name], or forgets it when null.
  /// shortcut: only the last 150 are kept, move to a table when people miss older ones.
  Future<void> suggest(String name, Uint8List? image) => db.transaction(() async {
        final all = readLogos((await db.settingsDao.readSettings())['logos']);
        final key = '=${foldName(name)}';
        image == null ? all.remove(key) : all[key] = image;
        final guesses = all.keys.where((k) => k.startsWith('=')).toList();
        guesses.take(guesses.length > 150 ? guesses.length - 150 : 0).forEach(all.remove);
        await _save(all);
      });

  Future<void> _save(Map<String, Uint8List> all) => db.settingsDao.put('logos', jsonEncode({for (final e in all.entries) e.key: base64Encode(e.value)}));
}

/// The words of [name] to search for by itself: never a long number, which may be an account's or a phone's.
String logoWords(String name) =>
    name.split(RegExp(r'\s+')).where((w) => !RegExp(r'[\d٠-٩][\d٠-٩-]{2,}').hasMatch(w)).join(' ').trim();

/// The one that carries all of [words] in its name, or null when none is a likely match.
FoundLogo? likelyLogo(String words, List<FoundLogo> found) {
  final w = foldName(words);
  if (w.isEmpty) return null;
  String named(FoundLogo f) => ' ${foldName(f.name)} ';
  return found.where((f) => const ['', 'logo'].any((end) => named(f).trim() == '$w $end'.trim())).firstOrNull ??
      found.where((f) => named(f).startsWith(' $w ')).firstOrNull ??
      found.where((f) => named(f).contains(' $w ')).firstOrNull;
}

/// Nothing, rather than an error, for what a damaged backup may hold.
Map<String, Uint8List> readLogos(String? json) {
  try {
    return {for (final e in (jsonDecode(json ?? '{}') as Map).entries) e.key as String: base64Decode(e.value as String)};
  } catch (_) {
    return {};
  }
}
