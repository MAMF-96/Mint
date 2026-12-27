import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mint/services/update_service.dart';

String release(String tag, {String name = 'Mint.apk'}) => jsonEncode({
      'tag_name': tag, 'body': 'New things',
      'assets': [
        {'name': 'notes.txt', 'browser_download_url': 'x', 'size': 1},
        {'name': name, 'browser_download_url': 'https://github.com/a.apk', 'size': 70000000, 'digest': 'sha256:ab12'},
      ], //
    });

void main() {
  test('only a newer release with an APK is offered', () {
    Update? from(String tag, {String name = 'Mint.apk'}) =>
        UpdateService.parse(release(tag, name: name), installed: '1.9.2');
    expect(from('v1.10.0'),
        (version: '1.10.0', url: 'https://github.com/a.apk', size: 70000000, sha256: 'ab12', notes: 'New things'));
    expect(from('2.0.0')?.version, '2.0.0');
    for (final tag in ['v1.9.2', 'v1.9.1', 'v1.8.9', 'v0.10.10', 'nightly', 'v2.0.0-beta']) {
      expect(from(tag), isNull, reason: tag);
    }
    expect(from('v2.0.0', name: 'Mint.zip'), isNull);
    expect(UpdateService.parse('{"message": "Not Found"}'), isNull);
  });

  test('the version in the app is the one in pubspec.yaml', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('\nversion: ${UpdateService.version}+'));
  });
}
