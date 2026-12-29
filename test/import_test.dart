import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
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
