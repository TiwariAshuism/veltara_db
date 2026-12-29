import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('hot range, ordered page, cache insert', () async {
    final dir = Directory.systemTemp.createTempSync();
    final db = await Veltara.open(
      name: 'bench',
      root: dir,
      durability: Durability.buffered,
      adapters: [Adapter<Document>('rows', (d) => d['id'], (d) => d, (d) => d)],
    );
    try {
      final c = db.collection<Document>();
      await c.index(['rank']);
      await db.transaction((b) {
        for (var i = 0; i < 10000; i++) {
          c.stage(b, {'id': '$i', 'rank': i});
        }
      });
      Future<void> measure(
        String label,
        int n,
        Future<void> Function(int) f,
      ) async {
        final clock = Stopwatch()..start();
        for (var i = 0; i < n; i++) {
          await f(i);
        }
        stdout.writeln('$label ${clock.elapsedMicroseconds} us');
      }

      await measure('cold', 1, (i) async {
        expect(await c.query().where('rank', '>=', 9990).find(), hasLength(10));
      });
      await measure('range', 50, (i) async {
        expect(
          await c.query().where('rank', '>=', 9990 - i).find(),
          hasLength(10 + i),
        );
      });
      await measure('sort', 10, (i) async {
        expect(
          (await c.query().find(
            orderBy: 'rank',
            limit: 10,
            descending: true,
          )).first['rank'],
          9999,
        );
      });
      await measure('cache', 500, (i) => db.cache.put('$i', i));
    } finally {
      await db.close();
      dir.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
