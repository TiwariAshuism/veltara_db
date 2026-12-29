import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('seeded reference model, binary codec and schema upgrade', () async {
    final root = await Directory.systemTemp.createTemp();
    final db = await Veltara.open(name: 'model', root: root);
    try {
      final random = Random(300);
      final model = <String, int>{};
      for (var i = 0; i < 500; i++) {
        final key = random.nextInt(50).toString();
        switch (random.nextInt(3)) {
          case 0:
            await db.kv.delete(key);
            model.remove(key);
          case 1:
            await db.kv.put(key, i);
            model[key] = i;
          case 2:
            expect(await db.kv.get(key), model[key]);
        }
      }
      for (var i = 0; i < 50; i++) {
        expect(await db.kv.get('$i'), model['$i']);
      }
      final bytes = Uint8List.fromList(
        List.generate(2000, (_) => random.nextInt(256)),
      );
      await db.blobs.putCompressed('bytes', bytes);
      expect(await db.blobs.get('bytes'), bytes);
      await db.migrate(1, {1: (tx) => tx.json.put('version', 1)});
      await expectLater(db.migrate(0, {}), throwsStateError);
      await db.flush();
      await db.compact();
      await db.verifyIntegrity();
    } finally {
      await db.close();
      await root.delete(recursive: true);
    }
  });
  test('stream, deduplicate and range read', () async {
    final root = await Directory.systemTemp.createTemp();
    final db = await Veltara.open(name: 'media', root: root);
    try {
      const count = int.fromEnvironment('MEDIA_MIB', defaultValue: 2);
      final chunk = Uint8List(1024 * 1024)..last = 42;
      Stream<List<int>> source() async* {
        for (var n = 0; n < count; n++) {
          yield chunk;
        }
      }

      await db.files.put('movie', source());
      final end = chunk.length * count;
      expect(await db.files.read('movie', start: end - 1).first, [42]);
      if (count <= 4) {
        await db.files.put('copy', source());
        expect(
          Directory(
            db.directory,
          ).listSync().where((e) => e.path.endsWith('.blob')),
          hasLength(1),
        );
      }
    } finally {
      await db.close();
      await root.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
