import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('damaged shared content cannot produce a successful backup', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final db = await Veltara.open(name: 'media', root: root);
    addTearDown(db.close);
    for (final key in ['a', 'b']) {
      await db.files.put(key, Stream.value([1, 2, 3]));
    }
    await db.verifyIntegrity();
    final blob = Directory(
      db.directory,
    ).listSync().whereType<File>().singleWhere((f) => f.path.endsWith('.blob'));
    final target = Directory('${root.path}/backup');
    await blob.writeAsBytes([1, 2, 4]);
    await expectLater(db.verifyIntegrity(), throwsStateError);
    await expectLater(db.saveSnapshot(target), throwsStateError);
    expect(target.existsSync(), isFalse);
    await blob.writeAsBytes([1]);
    await expectLater(db.files.read('b').toList(), throwsStateError);
    await blob.writeAsBytes([1, 2, 3]);
    await db.saveSnapshot(target);
    await restoreSnapshot(target, root: root, name: 'copy');
    final copy = await Veltara.open(name: 'copy', root: root);
    addTearDown(copy.close);
    await copy.verifyIntegrity();
    expect(await copy.files.read('b').first, [1, 2, 3]);
  });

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
