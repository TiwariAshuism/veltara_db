import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('failed capture removes only the new file', () async {
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/data');
    await expectLater(
      ImportSnapshot.capture(file, Stream.error(StateError('broken'))),
      throwsStateError,
    );
    expect(file.existsSync(), isFalse);
    file.writeAsStringSync('original');
    await expectLater(
      ImportSnapshot.capture(file, const Stream.empty()),
      throwsA(isA<FileSystemException>()),
    );
    expect(file.readAsStringSync(), 'original');
  });

  test(
    'duplicate keys fail before writes and source replacement cannot alter batches',
    () async {
      final root = Directory.systemTemp.createTempSync();
      addTearDown(() => root.deleteSync(recursive: true));
      final db = await Veltara.open(name: 'target', root: root);
      addTearDown(db.close);
      final invalid = await ImportSnapshot.capture(
        File('${root.path}/bad'),
        Stream.fromIterable([('a', 1), ('a', 2)]),
      );
      await expectLater(invalid.restore(db, batchSize: 1), throwsStateError);
      expect(await invalid.store(db).get('a'), isNull);
      final file = File('${root.path}/good');
      final valid = await ImportSnapshot.capture(
        file,
        Stream.fromIterable([('a', 1), ('b', 2)]),
      );
      expect(
        await valid.restore(
          db,
          batchSize: 1,
          progress: (n) {
            if (n == 1) file.writeAsStringSync('replaced');
          },
        ),
        2,
      );
      expect(await valid.store(db).get('b'), 2);
      expect(
        root.listSync().where((e) => e.path.contains('.velt-import-')),
        isEmpty,
      );
    },
  );
  test('resume after reopen and refuse changed source', () async {
    final root = Directory.systemTemp.createTempSync();
    final file = File('${root.path}/source.jsonl');
    final snapshot = await ImportSnapshot.capture(
      file,
      Stream.fromIterable([
        for (int i = 0; i < 350; i++) ('$i', i.isEven ? null : i),
      ]),
    );
    var db = await Veltara.open(name: 'migration', root: root);
    try {
      await expectLater(
        snapshot.restore(db, progress: (_) => throw StateError('pause')),
        throwsStateError,
      );
      await db.close();
      db = await Veltara.open(name: 'migration', root: root);
      expect(await snapshot.restore(db, batchSize: 9), 350);
      expect(await snapshot.store(db).get('349'), 349);
      file.writeAsStringSync('bad input');
      await expectLater(snapshot.restore(db), throwsStateError);
      expect(await snapshot.store(db).get('349'), 349);
    } finally {
      await db.close();
      root.deleteSync(recursive: true);
    }
  });
}
