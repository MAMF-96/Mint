import 'dart:convert';

import 'package:flutter/services.dart';

import '../l10n/tr.dart';
import '../repositories/ledger_repository.dart';

typedef Update = ({String version, String url, int size, String? sha256, String notes});

/// New versions from GitHub Releases. The download and install are in Updater.kt.
abstract final class UpdateService {
  /// The same as in pubspec.yaml.
  static const version = '1.3.0';
  static const _channel = MethodChannel('mint/update');

  /// Null when this is the newest version.
  static Future<Update?> newer() async {
    try {
      final answer = await _channel.invokeMethod<String>('latest');
      return answer == null ? null : parse(answer);
    } on PlatformException {
      throw RuleException('Could not reach GitHub. Check your connection and try again.'.tr());
    }
  }

  /// The release in [answer], from GitHub's API, if it has an APK newer than [installed].
  static Update? parse(String answer, {String installed = version}) {
    if (jsonDecode(answer) case {'tag_name': String tag, 'assets': List assets}) {
      final found = tag.startsWith('v') ? tag.substring(1) : tag;
      if (!_isNewer(found, installed)) return null;
      for (final a in assets) {
        if (a case {'name': String name, 'browser_download_url': String url, 'size': int size}
            when name.endsWith('.apk') && size > 0) {
          final digest = '${a['digest'] ?? ''}';
          final notes = '${(jsonDecode(answer) as Map)['body'] ?? ''}'.trim();
          return (
            version: found,
            url: url,
            size: size,
            sha256: digest.startsWith('sha256:') ? digest.substring(7) : null,
            notes: notes.length > 600 ? '${notes.substring(0, 600)}…' : notes,
          );
        }
      }
    }
    return null;
  }

  static bool _isNewer(String a, String b) {
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(a)) return false;
    final x = a.split('.').map(int.parse).toList(), y = b.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      if (x[i] != y[i]) return x[i] > y[i];
    }
    return false;
  }

  /// Downloads [u] and opens Android's install dialog. Android asks once for the
  /// permission to install, and refuses a file that is not signed with Mint's key.
  static Future<void> install(Update u, void Function(int percent) onProgress) async {
    if (await _channel.invokeMethod<bool>('allowed') != true) {
      await _channel.invokeMethod<void>('allow');
      throw RuleException('Allow Mint to install updates, then tap Update again.'.tr());
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') onProgress(call.arguments as int);
    });
    try {
      await _channel.invokeMethod<void>('install', {'url': u.url, 'size': u.size, 'sha256': u.sha256});
    } on PlatformException {
      throw RuleException('The update could not be downloaded. Try again.'.tr());
    }
  }
}
