import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('reference map vs persisted compound and range query pages', () async {
    final random = Random(883897);
    final root = Directory.systemTemp.createTempSync();
    final adapter = Adapter<Document>(
      'items',
      (r) => r['id'],
      (r) => r,
      (r) => r,
    );
    Future<Veltara> open() => Veltara.open(
      name: 'verify',
      root: root,
      bufferBytes: 16384,
      adapters: [adapter],
    );
    var db = await open();
    final rows = <String, Document>{};
    try {
      await db.collection<Document>().index(['age']);
      await db.collection<Document>().index(['group', 'age']);
      for (var round = 0; round < 1000; round++) {
        final c = db.collection<Document>();
        final updates = <String, Document?>{};
        for (var j = 0; j < 60; j++) {
          final id = random.nextInt(400).toString();
          updates[id] = random.nextInt(5) == 0
              ? null
              : {
                  'id': id,
                  'age': random.nextInt(50) - 20,
                  'group': random.nextInt(5),
                };
        }
        final abort = round % 7 == 5;
        final op = db.atomic((tx) async {
          final target = tx.collection<Document>();
          for (final e in updates.entries) {
            if (e.value == null) {
              await target.delete(e.key);
            } else {
              await target.put(e.value!);
            }
          }
          if (abort) throw StateError('test abort');
        });
        if (abort) {
          await expectLater(op, throwsStateError);
        } else {
          await op;
          for (final e in updates.entries) {
            if (e.value == null) {
              rows.remove(e.key);
            } else {
              rows[e.key] = e.value!;
            }
          }
        }
        for (var trial = 0; trial < 10; trial++) {
          final a = random.nextInt(50) - 20,
              b = a + random.nextInt(25),
              g = random.nextInt(5);
          final offset = random.nextInt(6), limit = random.nextInt(12);
          final desc = random.nextBool();
          final exact = trial.isEven;
          final want = rows.values
              .where(
                (r) => exact
                    ? r['age'] == a && r['group'] == g
                    : r['age'] >= a && r['age'] < b,
              )
              .toList();
          want.sort((x, y) {
            final cmp = (x['age'] as int).compareTo(y['age']);
            if (cmp == 0) return (x['id'] as String).compareTo(y['id']);
            return desc ? -cmp : cmp;
          });
          final query = exact
              ? c.query().where('age', '=', a).where('group', '=', g)
              : c.query().where('age', '>=', a).where('age', '<', b);
          final got = await query.find(
            orderBy: 'age',
            descending: desc,
            offset: offset,
            limit: limit,
          );
          expect(
            got,
            want.skip(offset).take(limit).toList(),
            reason: 'round $round trial $trial',
          );
          expect(await query.aggregate('count', 'id'), want.length);
        }
        if (round % 10 == 9) {
          await db.compact();
          await db.verifyIntegrity();
          await db.close();
          db = await open();
          expect(
            await db.collection<Document>().getAll([
              for (var i = 0; i < 400; i++) '$i',
            ]),
            rows,
          );
        }
      }
    } finally {
      await db.close();
      root.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
