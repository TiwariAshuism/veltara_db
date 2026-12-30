import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test(
    'negative probes respect short pages, writes, rollback and reset',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final db = await Veltara.open(
        root: root,
        name: 'test',
        adapters: [
          Adapter<Document>('items', (v) => v['id'], (v) => v, (v) => v),
        ],
      );
      addTearDown(db.close);
      final items = db.collection<Document>();
      for (final id in ['a', 'b', 'c']) {
        await items.put({'id': id, 'name': id});
      }
      Future<List<Document>> search(
        Veltara client,
        String name, {
        int limit = 10,
      }) => client
          .collection<Document>()
          .query()
          .where('name', '=', name)
          .find(limit: limit);
      expect(await search(db, 'a', limit: 1), hasLength(1));
      expect(await search(db, 'c'), hasLength(1));
      expect(await search(db, 'd'), isEmpty);
      await expectLater(
        db.atomic<void>((tx) async {
          await tx.collection<Document>().put({'id': 'd', 'name': 'd'});
          expect(await search(tx, 'd'), hasLength(1));
          throw StateError('abort');
        }),
        throwsStateError,
      );
      expect(await search(db, 'd'), isEmpty);
      await items.put({'id': 'd', 'name': 'd'});
      expect(await search(db, 'd'), hasLength(1));
      await db.compact();
      expect(await search(db, 'd'), hasLength(1));
      await items.delete('d');
      expect(await search(db, 'd'), isEmpty);
      await db.reset();
      expect(await search(db, 'a'), isEmpty);
      await items.put({'id': 'a', 'name': 'a'});
      expect(await search(db, 'a'), hasLength(1));
    },
  );
}
