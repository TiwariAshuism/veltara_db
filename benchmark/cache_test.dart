import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('warm cache reads and disk growth', () async {
    final root = await Directory.systemTemp.createTemp();
    final db = await Veltara.open(name: 'cache', root: root);
    try {
      await db.cache.put('entry', 'x' * 4096);
      final before = (await db.stats())['walBytes'] as int;
      final time = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        final entry = await db.cache.get('entry') as String;
        if (entry.length != 4096) fail('cache mismatch');
      }
      time.stop();
      final bytes = (await db.stats())['walBytes'] as int;
      // ignore: avoid_print
      print(
        'cacheUs=${time.elapsedMicroseconds} additionalLogBytes=${bytes - before}',
      );
    } finally {
      await db.close();
      await root.delete(recursive: true);
    }
  });
}
