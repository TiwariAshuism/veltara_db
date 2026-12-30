import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('unindexed string equality misses', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final db = await Veltara.open(
      name: 'bench',
      root: root,
      adapters: [Adapter<Document>('rows', (v) => v['id'], (v) => v, (v) => v)],
    );
    addTearDown(db.close);
    final c = db.collection<Document>();
    await db.transaction((b) {
      for (int i = 0; i < 10000; i++) {
        c.stage(b, {'id': '$i', 'tag': 'tag-$i'});
      }
    });
    await db.compact();
    for (int pass = 0; pass < 5; pass++) {
      await db.kv.put('pass', pass);
      final timer = Stopwatch()..start();
      Future<void> miss(int i) async {
        if ((await c.query().where('tag', '=', 'absent-$i').find())
            .isNotEmpty) {
          throw StateError('false hit');
        }
      }

      await miss(0);
      final cold = timer.elapsedMicroseconds;
      timer.reset();
      for (int i = 1; i <= 20; i++) {
        await miss(i);
      }
      final warm = timer.elapsedMicroseconds;
      expect(
        (await c.query().where('tag', '=', 'tag-42').find()).single['id'],
        '42',
      );
      stdout.writeln('MISS $cold $warm');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
