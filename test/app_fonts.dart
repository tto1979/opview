import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app's fonts, as pubspec.yaml declares them: a test draws squares otherwise. From a setUpAll: in a testWidgets
/// the relayout it asks for would still be pending at its end.
Future<void> loadAppFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final family in json.decode(await rootBundle.loadString('FontManifest.json')) as List) {
    final loader = FontLoader(family['family'] as String);
    for (final font in family['fonts'] as List) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}
