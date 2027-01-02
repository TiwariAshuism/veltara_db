import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test(
    'scan and index implementations satisfy the same query contract',
    () async {
      final root = Directory.systemTemp.createTempSync();
      addTearDown(() => root.deleteSync(recursive: true));
      final db = await Veltara.open(
        name: 'query_contract',
        root: root,
        adapters: [
          Adapter<Document>('items', (d) => d['id'], (d) => d, (d) => d),
        ],
      );
      addTearDown(db.close);
      final items = db.collection<Document>();
      final rows = <Document>[
        {'id': 'd', 'price': 2, 'group': 'blue', 'title': 'v2.1'},
        {'id': 'b', 'price': 1.0, 'group': 'red', 'title': 'V2.2'},
        {'id': 'a', 'price': null, 'group': 'red', 'title': 'v2X2'},
        {'id': 'c', 'price': 2, 'group': 'red', 'title': 'test'},
        {'id': 'e', 'group': 'blue', 'title': 'last'},
      ];
      await db.transaction((b) {
        for (final row in rows) {
          items.stage(b, row);
        }
      });
      Future<String> ids(Query<Document> q) async =>
          (await q.find()).map((d) => d['id']).join();
      Future<void> check() async {
        for (final (op, v, want) in <(String, Object?, String)>[
          ('=', 1, 'b'),
          ('=', 2.0, 'cd'),
          ('IS', null, 'ae'),
          ('!=', null, 'bcd'),
          ('>', 1, 'cd'),
          ('>=', 1, 'bcd'),
          ('<', 2, 'b'),
          ('<=', 2, 'bcd'),
          ('<', null, ''),
          ('>', 3, ''),
        ]) {
          expect(
            await ids(items.query().where('price', op, v)),
            want,
            reason: '$op $v',
          );
        }
        expect(
          await ids(
            items.query().where('price', '>=', 2).where('price', '<', 2),
          ),
          '',
        );
        expect(await ids(items.query().where('title', 'LIKE', 'v%._')), 'bd');
        expect(
          await ids(
            items
                .query()
                .where('title', 'LIKE', 'V%')
                .where('title', 'LIKE', '%.1'),
          ),
          'd',
        );
        expect(await ids(items.query().where('title', 'LIKE', '%.2')), 'b');
        expect(
          await ids(
            items.query().where('group', '=', 'red').where('price', '=', 2),
          ),
          'c',
        );
        expect(
          await ids(
            items
                .query()
                .where('group', '>=', 'blue')
                .where('group', '<', 'red'),
          ),
          'de',
        );
        expect(
          (await items
                  .query()
                  .where('price', '>=', 1)
                  .find(orderBy: 'price', descending: true, limit: 2))
              .map((d) => d['id']),
          ['c', 'd'],
        );
        expect(await items.query().find(limit: 0), isEmpty);
        for (final (op, value) in [
          ('min', 1),
          ('max', 2),
          ('sum', 5),
          ('avg', 5 / 3),
          ('count', 3),
        ]) {
          expect(await items.query().aggregate(op, 'price'), value);
        }
        expect(
          await items.query().where('price', '>', 10).aggregate('min', 'price'),
          isNull,
        );
      }

      await check();
      await items.index(['price']);
      await items.index(['group']);
      await items.index(['group', 'price']);
      await check();
      await db.compact();
      await check();
    },
  );
}
