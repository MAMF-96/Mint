import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import '../../l10n/tr.dart';
import '../../repositories/ledger_repository.dart';
import '../glance_native.dart';

/// A backup encrypted with a passphrase. Two lines of text:
///
///     MINT-SEALED 1 <iterations> <salt> <nonce>
///     <ciphertext and tag>
///
/// The last three are base64. The first line is authenticated as it stands.
class Sealed {
  Sealed._(this.header, this.iterations, this.salt, this.nonce, this.data);
  final String header;
  final int iterations;
  final Uint8List salt, nonce, data;

  static const _magic = 'MINT-SEALED';
  static const iterationsNow = 600000;
  static const minPassphrase = 8;

  static bool isSealed(String text) => text.startsWith('$_magic ');

  static RuleException wrong() => RuleException('Wrong passphrase or damaged file'.tr());

  static Sealed parse(String text) {
    final lines = const LineSplitter().convert(text);
    final parts = lines.isEmpty ? const <String>[] : lines[0].split(' ');
    if (parts.length < 2 || parts[0] != _magic) throw wrong();
    if ((int.tryParse(parts[1]) ?? 0) > 1) {
      throw RuleException('This backup is from a newer version of Mint. Update the app first.'.tr());
    }
    if (parts[1] != '1' || parts.length != 5 || lines.length < 2) throw wrong();
    try {
      final iterations = int.parse(parts[2]);
      final salt = base64.decode(parts[3]), nonce = base64.decode(parts[4]);
      final data = base64.decode(lines.skip(1).join().trim());
      // A made-up count must not weaken the key or keep the phone busy for hours.
      if (iterations < iterationsNow || iterations > 10000000 || salt.length != 16 || nonce.length != 12 || data.length < 16) {
        throw wrong();
      }
      return Sealed._(lines[0], iterations, salt, nonce, data);
    } on FormatException {
      throw wrong();
    }
  }

  static Future<String> seal(String json, String passphrase) async {
    final random = Random.secure();
    Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (_) => random.nextInt(256)));
    final salt = bytes(16), nonce = bytes(12);
    final header = '$_magic 1 $iterationsNow ${base64.encode(salt)} ${base64.encode(nonce)}';
    final data = await GlanceNative.crypt(
        encrypt: true, passphrase: passphrase, header: utf8.encode(header), salt: salt, iterations: iterationsNow,
        nonce: nonce, data: utf8.encode(json));
    return '$header\n${base64.encode(data)}\n';
  }

  Future<String> open(String passphrase) async {
    if (passphrase.isEmpty) throw wrong();
    try {
      return utf8.decode(await GlanceNative.crypt(
          encrypt: false, passphrase: passphrase, header: utf8.encode(header), salt: salt, iterations: iterations,
          nonce: nonce, data: data));
    } on PlatformException catch (e) {
      if (e.code == 'bad') throw wrong();
      rethrow;
    }
  }
}
