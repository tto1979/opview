// the app's font files (assets/fonts, scripts/update_font.py): their weights, and the characters they have

import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';

const _weights = {'Regular': 400, 'Medium': 500, 'SemiBold': 600, 'Bold': 700};

ByteData _font(String name) => ByteData.sublistView(File('assets/fonts/OpFont-$name.otf').readAsBytesSync());

/// where a table of an OpenType font starts
int _table(ByteData font, String tag) {
  for (var i = 0; i < font.getUint16(4); i++) {
    final at = 12 + 16 * i;
    if (String.fromCharCodes([for (var j = 0; j < 4; j++) font.getUint8(at + j)]) == tag) return font.getUint32(at + 8);
  }
  throw StateError('no $tag table');
}

/// the characters a font has, from its cmap (format 12, OpFont's only one)
Set<int> _characters(ByteData font) {
  final at = _table(font, 'cmap');
  final sub = at + font.getUint32(at + 8);
  expect(font.getUint16(sub), 12);
  return {
    for (var g = 0; g < font.getUint32(sub + 12); g++)
      for (var c = font.getUint32(sub + 16 + 12 * g); c <= font.getUint32(sub + 20 + 12 * g); c++) c,
  };
}

/// the characters past ASCII in the app's code, comments aside
Set<int> _appCharacters() {
  final comment = RegExp(r'(^|\s)//.*$', multiLine: true);
  final files = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
  return {
    for (final f in files) ...f.readAsStringSync().replaceAll(comment, '').runes.where((c) => c > 0x7e),
  };
}

void main() {
  test('each file says its own weight: Flutter picks by it, the device\'s files all say 400', () {
    for (final MapEntry(key: name, value: weight) in _weights.entries) {
      final font = _font(name);
      expect(font.getUint16(_table(font, 'OS/2') + 4), weight, reason: name);
    }
  });

  test('every weight has every character of the app\'s texts', () {
    final texts = _appCharacters();
    expect(texts, containsAll('高架平面駕駛'.runes)); // it does read them
    for (final name in _weights.keys) {
      expect(String.fromCharCodes(texts.difference(_characters(_font(name)))), isEmpty, reason: name);
    }
  });

  test('SemiBold has the rarer hanzi of road and place names', () {
    expect(_characters(_font('SemiBold')), containsAll('碇莿廍垵崁埔'.runes));
  });
}
