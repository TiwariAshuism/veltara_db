import 'dart:convert';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/scalars.dart';

void main() {
  final values = ['Ada', 'status: "updated"\n' * 4, '🌍' * 64, 'abcΩ' * 500];
  for (final value in values) {
    final count = value.length > 128 ? 2000 : 50000;
    final direct = encodeJsonValue(value);
    final reference = utf8.encode(jsonEncode(value));
    if (direct.length != reference.length ||
        !direct.asMap().entries.every((e) => reference[e.key] == e.value)) {
      throw StateError('bytes');
    }
    for (int pass = 0; pass < 8; pass++) {
      for (final fast in pass.isEven ? [false, true] : [true, false]) {
        var total = 0;
        final clock = Stopwatch()..start();
        for (int i = 0; i < count; i++) {
          final data = fast
              ? encodeJsonValue(value)
              : utf8.encode(jsonEncode(value));
          final record = Uint8List(1 + data.length)..setAll(1, data);
          total += record.last;
        }
        if (total != count * 34) throw StateError('invalid payload');
        print(
          jsonEncode([
            value.length,
            count,
            pass,
            fast,
            clock.elapsedMicroseconds,
          ]),
        );
      }
    }
  }
}
