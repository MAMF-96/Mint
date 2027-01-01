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
        await db.settingsDao.put('logos', jsonEncode({for (final e in all.entries) e.key: base64Encode(e.value)}));
      });
}

/// Nothing, rather than an error, for what a damaged backup may hold.
Map<String, Uint8List> readLogos(String? json) {
  try {
    return {for (final e in (jsonDecode(json ?? '{}') as Map).entries) e.key as String: base64Decode(e.value as String)};
  } catch (_) {
    return {};
  }
}
