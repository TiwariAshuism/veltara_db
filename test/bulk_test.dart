import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test(
    'bulk round trip includes null, ignores missing keys and survives reopen',
    () async {
      final root = await Directory.systemTemp.createTemp();
      var db = await Veltara.open(name: 'bulk', root: root);
      try {
        final values = {for (var i = 0; i < 1000; i++) '$i': 'value$i'};
        await db.kv.putAll({'null': null});
        expect(await db.kv.getAll(['missing', 'null']), {'null': null});
        expect(await db.kv.getAll([]), isEmpty);
        await db.cache.putAll({'k': null, 'v': 3});
        expect(await db.cache.getAll(['k', 'k', 'v', 'missing']), {
          'k': null,
          'v': 3,
        });
        final stats = await db.stats();
        expect(stats['cacheHits'], 2);
        expect(stats['cacheMisses'], 1);
        final timer = Stopwatch()..start();
        await db.kv.putAll(values);
        final write = timer.elapsedMicroseconds;
        timer.reset();
        final rows = await db.kv.getAll(values.keys);
        final read = timer.elapsedMicroseconds;
        // ignore: avoid_print
        print('Bulk 1000 writeUs=$write readUs=$read');
        expect(rows, values);
        await db.close();
        db = await Veltara.open(name: 'bulk', root: root);
        expect(await db.kv.getAll(values.keys), values);
      } finally {
        await db.close();
        await root.delete(recursive: true);
      }
    },
  );
}
