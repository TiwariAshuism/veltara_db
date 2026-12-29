import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  for (final mode in Durability.values) {
    test('repeat reads ${mode.name}', () async {
      final root = Directory.systemTemp.createTempSync();
      final db = await Veltara.open(name: 'bulk', root: root, durability: mode);
      try {
        final store = db.kv;
        final data = {
          for (int i = 0; i < 1000; i++) '$i': i % 7 == 0 ? null : 'value$i',
        };
        await store.putAll(data);
        final keys = [...data.keys, 'missing', '0'];
        expect(await store.getAll(keys), data);
        final samples = <int>[];
        final clock = Stopwatch()..start();
        for (int i = 0; i < 100; i++) {
          clock.reset();
          final rows = await store.getAll(keys);
          samples.add(clock.elapsedMicroseconds);
          if (rows.length != 1000 ||
              !rows.containsKey('0') ||
              rows['999'] != 'value999') {
            throw StateError('Bad batch');
          }
        }
        samples.sort();
        stdout.writeln(
          jsonEncode({
            'mode': mode.name,
            'p50': samples[49],
            'p95': samples[94],
            'p99': samples[98],
          }),
        );
      } finally {
        await db.close();
        root.deleteSync(recursive: true);
      }
    });
  }
}
