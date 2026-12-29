import 'dart:io';
import 'dart:isolate';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

Future<void> writer(Veltara db, int worker) async {
  for (var i = 0; i < 30; i++) {
    await db.transaction((batch) {
      for (var j = 0; j < 16; j++) {
        batch.put(db.kv, '$worker:$j', i);
        if (i.isEven) {
          batch.put(db.json, '$worker:$j', {'rev': i});
        } else {
          batch.delete(db.json, '$worker:$j');
        }
      }
    });
  }
}

void main() {
  test(
    'concurrent batches across forced automatic compactions and repeated reopens',
    () async {
      final root = Directory.systemTemp.createTempSync();
      addTearDown(() => root.deleteSync(recursive: true));
      Future<Veltara> open() =>
          Veltara.open(name: 'stress', root: root, bufferBytes: 1024);
      final handle = await open();
      try {
        await Future.wait([
          for (int i = 0; i < 4; i++) Isolate.run(() => writer(handle, i)),
        ]);
        final stats = await handle.stats();
        expect(stats['sequence'], 120);
        expect(stats['lastCompactionUs'], greaterThan(0));
      } finally {
        await handle.close();
      }
      for (int pass = 0; pass < 3; pass++) {
        final db = await open();
        try {
          final expected = {
            for (var w = 0; w < 4; w++)
              for (var k = 0; k < 16; k++) '$w:$k': 29,
          };
          expect(await db.kv.getAll(expected.keys), expected);
          expect(await db.json.getAll(expected.keys), isEmpty);
          await db.verifyIntegrity();
        } finally {
          await db.close();
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
