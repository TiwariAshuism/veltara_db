import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  late Directory root;
  late Veltara db;
  Future<Veltara> open() => Veltara.open(
    name: 'access',
    root: root,
    cacheBytes: 6,
    adapters: [Adapter<Document>('docs', (d) => d['id'], (d) => d, (d) => d)],
  );
  test(
    'custom typed evaluation and watches cover more than the default page',
    () async {
      final c = db.collection<Document>();
      await db.transaction((batch) {
        for (var i = 0; i < 150; i++) {
          c.stage(batch, {'id': '$i', 'score': i});
        }
      });
      final sum = await c.query().where('score', '>=', 10).evaluate((rows) {
        rows.removeWhere((r) => (r['score'] as int).isOdd);
        rows.sort((a, b) => (b['score'] as int).compareTo(a['score']));
        return rows.take(3).fold<int>(0, (sum, r) => sum + (r['score'] as int));
      });
      expect(sum, 438);
      expect(
        (await c
                .query()
                .watch(
                  orderBy: 'score',
                  descending: true,
                  offset: 110,
                  limit: 2,
                )
                .first)
            .first['score'],
        39,
      );
      final added = await c.insert(
        (id) => {'id': id, 'score': 300},
        prefix: 'rec-',
      );
      expect(added['id'], startsWith('rec-'));
      expect(await c.get(added['id']), added);
      await expectLater(c.insert((id) => {'id': '0'}), throwsArgumentError);
      await expectLater(
        db.atomic((tx) async {
          await tx.collection<Document>().insert((id) => {'id': id});
          throw StateError('rollback');
        }),
        throwsStateError,
      );
      expect(await c.query().evaluate((rows) => rows.length), 151);
    },
  );
  setUp(() async {
    root = Directory.systemTemp.createTempSync();
    db = await open();
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });
  test(
    'ordered windows and indexed bounds agree with scans through delete, rollback and reopen',
    () async {
      final docs = db.collection<Document>();
      await db.transaction((batch) {
        for (int i = 0; i < 200; i++) {
          docs.stage(batch, {'id': '$i', 'n': i % 13 == 0 ? null : i % 33});
        }
      });
      Future<List<Document>> page() => db
          .collection<Document>()
          .query()
          .where('n', '>', 9.0)
          .where('n', '<=', 15)
          .find(orderBy: 'n', descending: true, offset: 4, limit: 20);
      final expected = await page();
      expect(expected, hasLength(20));
      await docs.index(['n'], excludeNull: true);
      expect(await page(), expected);
      expect(
        (await docs.query().where('n', '<', 10).explain()).single['detail'],
        'range n',
      );
      Future<List<Document>> high(Veltara handle) => handle
          .collection<Document>()
          .query()
          .where('n', '>=', 99)
          .where('n', '<', 100)
          .find();
      expect(await high(db), isEmpty);
      await docs.put({'id': 'extra', 'n': 99});
      expect(await high(db), hasLength(1));
      await expectLater(
        db.atomic((tx) async {
          await tx.collection<Document>().delete('extra');
          expect(await high(tx), isEmpty);
          throw StateError('abort');
        }),
        throwsStateError,
      );
      expect(await high(db), hasLength(1));
      await docs.delete('extra');
      expect(await high(db), isEmpty);
      await db.compact();
      await db.close();
      db = await open();
      expect(await page(), expected);
    },
  );
  test(
    'cache eviction respects failed transaction, expiry, reset and reopen',
    () async {
      await db.cache.putAll({'a': 'a', 'b': 'b'});
      await db.cache.get('a');
      await expectLater(
        db.atomic((tx) async {
          await tx.cache.put('c', 'c');
          throw StateError('abort');
        }),
        throwsStateError,
      );
      await db.cache.put('d', 'd');
      expect(await db.cache.get('b'), isNull);
      expect(await db.cache.get('a'), 'a');
      await db.close();
      db = await open();
      await db.cache.put('a', 'x', ttl: Duration.zero);
      await db.cache.put('z', 'z');
      expect(await db.cache.get('d'), 'd');
      await db.reset();
      await db.cache.putAll({'a': 'a', 'b': 'b'});
      expect(await db.cache.get('a'), 'a');
    },
  );
}
