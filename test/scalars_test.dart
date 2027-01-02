import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/src/engine/scalars.dart';

void main() {
  test('short string path preserves legacy JSON payload bytes', () {
    for (final value in <Object?>[
      for (int i = 0; i < 128; i++) String.fromCharCode(i) * 128,
      '',
      'x' * 129,
      'a' * 127 + 'Ω',
      '😀',
      '\ud800',
      '\udfff',
      null,
      42,
      true,
      {'emoji': '😀'},
    ]) {
      expect(encodeJsonValue(value), utf8.encode(jsonEncode(value)));
    }
  });
}
