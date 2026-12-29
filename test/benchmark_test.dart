import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('sequential smoke workload', () async {
    for (final mode in Durability.values) {
      final dir = await Directory.systemTemp.createTemp();
      var db = await Veltara.open(name: 'bench', root: dir, durability: mode);
      try {
        final s = Stopwatch()..start();
        final timings = <int>[];
        for (int i = 0; i < 1000; i++) {
          final start = s.elapsedMicroseconds;
          await db.kv.put('$i', 'value$i');
          timings.add(s.elapsedMicroseconds - start);
        }
        final writes = s.elapsedMicroseconds;
        s.reset();
        for (int i = 0; i < 1000; i++) {
          if (await db.kv.get('$i') != 'value$i') fail('read $i');
        }
        final reads = s.elapsedMicroseconds;
        timings.sort();
        await db.close();
        db = await Veltara.open(name: 'bench', root: dir);
        expect(await db.kv.get('999'), 'value999');
        // ignore: avoid_print
        print(
          '$mode writeUs=$writes readUs=$reads writeP50=${timings[499]} p95=${timings[949]} p99=${timings[989]}',
        );
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
