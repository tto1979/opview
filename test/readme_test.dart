// both READMEs say what's there: the files, and the Android version it takes

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final name in ['README.md', 'README_zh-TW.md']) {
    test(name, () {
      final readme = File(name).readAsStringSync();
      final listed = RegExp(r'── (\w+\.dart) ').allMatches(readme).map((m) => m[1]!).toList()..sort();
      final files = [
        for (final f in Directory('lib').listSync(recursive: true))
          if (f.path.endsWith('.dart')) f.uri.pathSegments.last
      ]..sort();
      expect(listed, files);
      final minSdk = RegExp(r'minSdk = (\d+)').firstMatch(File('android/app/build.gradle').readAsStringSync())![1];
      expect(RegExp(r'minSdk (\d+)').allMatches(readme).map((m) => m[1]).toSet(), {minSdk});
    });
  }

  test('the same parts in both', () {
    // a paragraph added to one of them only
    int parts(String name) => RegExp(r'^- ', multiLine: true).allMatches(File(name).readAsStringSync()).length;
    expect(parts('README.md'), parts('README_zh-TW.md'));
  });
}
