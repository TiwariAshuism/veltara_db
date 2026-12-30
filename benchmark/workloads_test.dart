import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('client workloads on 10,000 rows', () async {
    const n = 10000;
    final rows = {for (var i = 0; i < n; i++) '$i': i};
    final adapter = Adapter<Document>(
      'items',
      (d) => d['id'],
      (d) => d,
      (d) => d,
    );
    for (var pass = 0; pass < 5; pass++) {
      final modes = pass.isEven
          ? Durability.values
          : Durability.values.reversed;
      for (final mode in modes) {
        final root = await Directory.systemTemp.createTemp();
        final db = await Veltara.open(
          root: root,
          name: 'bench',
          durability: mode,
          adapters: [adapter],
        );
        final report = <String, Object>{'pass': pass, 'mode': mode.name};
        final clock = Stopwatch();
        void mark(String phase) {
          report[phase] = clock.elapsedMicroseconds;
          clock.reset();
        }

        try {
          clock.start();
          for (final row in rows.entries) {
            await db.kv.put(row.key, row.value);
          }
          mark('write');
          for (final key in rows.keys) {
            if (await db.kv.get(key) != rows[key]) throw StateError(key);
          }
          mark('read');
          await db.reset();
          mark('reset');
          expect(await db.kv.get('0'), isNull);
          clock.reset();
          await db.kv.putAll(rows);
          mark('batch');
          final all = await db.kv.getAll(rows.keys);
          mark('bulkRead');
          expect(all, rows);
          final items = db.collection<Document>();
          await items.index(['rank']);
          await db.transaction((batch) {
            for (final row in rows.entries) {
              items.stage(batch, {'id': row.key, 'rank': row.value});
            }
          });
          await db.compact();
          clock.reset();
          for (var i = 0; i < 1000; i++) {
            final rank = (i * 7919) % n;
            final result = await items.query().where('rank', '=', rank).find();
            if (result.single['id'] != '$rank') throw StateError('rank $rank');
          }
          mark('queries');
          await db.verifyIntegrity();
          stdout.writeln('WORKLOAD ${jsonEncode(report)}');
        } finally {
          await db.close();
          await root.delete(recursive: true);
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
