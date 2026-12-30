import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test(
    'distinct estimates skip nulls, use predicates and leave count exact',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final db = await Veltara.open(
        root: root,
        name: 'test',
        memTable: MemTableMode.hash,
        adapters: [
          Adapter<Document>('items', (v) => v['id'], (v) => v, (v) => v),
        ],
      );
      addTearDown(db.close);
      final c = db.collection<Document>();
      expect(await c.query().approximateDistinct('tag'), 0);
      await db.transaction((b) {
        for (int i = 0; i < 20000; i++) {
          c.stage(b, {
            'id': '$i',
            'tag': 'name-${i % 16000}',
            'small': i % 2 == 0 ? 1 : 1.0,
            'group': i % 100,
          });
        }
        c.stage(b, {
          'id': 'missing',
          'tag': null,
          'nested': [1],
        });
      });
      final estimate = await c.query().approximateDistinct('tag');
      expect(estimate, closeTo(16000, 800));
      expect(await c.query().aggregate('count', 'tag'), 20000);
      expect(await c.query().approximateDistinct('small'), 1);
      await expectLater(
        c.query().approximateDistinct('nested'),
        throwsStateError,
      );
      final q = c.query().where('group', '=', 2);
      expect(await q.approximateDistinct('tag'), closeTo(160, 8));
      await c.index(['group']);
      await db.compact();
      expect(await c.query().approximateDistinct('tag'), estimate);
      expect(await q.approximateDistinct('tag'), closeTo(160, 8));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
