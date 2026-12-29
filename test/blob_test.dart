import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('inline and external bytes share snapshot and rollback', () async {
    final root = await Directory.systemTemp.createTemp();
    final db = await Veltara.open(name: 'media', root: root);
    try {
      await db.blobs.put('a', Uint8List.fromList([1, 2, 3]));
      expect(await db.files.read('a', start: 1).first, [2, 3]);
      await db.blobs.putStream('b', Stream.value([4, 5]));
      await expectLater(
        db.atomic<void>((tx) async {
          await tx.blobs.putStream('a', Stream.value([9]));
          throw StateError('abort');
        }),
        throwsStateError,
      );
      expect(await db.blobs.get('a'), [1, 2, 3]);
      await db.verifyIntegrity();
      expect((await db.stats())['fileBytes'], 5);
      final dest = Directory('${root.path}/snapshot');
      await db.saveSnapshot(dest);
      await restoreSnapshot(dest, root: root, name: 'copy');
      final copy = await Veltara.open(name: 'copy', root: root);
      try {
        expect(await copy.blobs.get('a'), [1, 2, 3]);
        expect(await copy.blobs.read('b').first, [4, 5]);
      } finally {
        await copy.close();
      }
    } finally {
      await db.close();
      await root.delete(recursive: true);
    }
  });
}
