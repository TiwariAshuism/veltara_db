import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:veltara_db/veltara_db.dart';
import 'package:veltara_db_migrate_sqlite/veltara_db_migrate_sqlite.dart';

void main() {
  test('SQLite snapshot resumes from durable checkpoint', () async {
    final root = Directory.systemTemp.createTempSync();
    final file = File('${root.path}/source');
    final sql = sqlite3.open(file.path);
    final db = await Veltara.open(name: 'target', root: root);
    try {
      sql.execute(
        "CREATE TABLE people(id INTEGER PRIMARY KEY,name TEXT);INSERT INTO people VALUES(1,'A'),(2,'B');",
      );
      final snap = await captureTable(
        file,
        File('${root.path}/snap'),
        table: 'people',
        key: 'id',
      );
      sql.execute(
        "CREATE TABLE assets(id INTEGER PRIMARY KEY,data BLOB);INSERT INTO assets VALUES(1,x'00FF');",
      );
      final blobFile = File('${root.path}/assets');
      await expectLater(
        captureTable(file, blobFile, table: 'assets', key: 'id'),
        throwsArgumentError,
      );
      expect(blobFile.existsSync(), isFalse);
      final converted = await captureTable(
        file,
        blobFile,
        table: 'assets',
        key: 'id',
        convert: (row) => {'bytes': List<int>.from(row['data'])},
      );
      expect(await converted.restore(db), 1);
      expect((await converted.store(db).get('1'))['bytes'], [0, 255]);
      sql.execute('DELETE FROM people');
      await expectLater(
        snap.restore(
          db,
          batchSize: 1,
          progress: (_) => throw StateError('stop'),
        ),
        throwsStateError,
      );
      expect(await snap.restore(db), 2);
      expect((await snap.store(db).get('2'))['name'], 'B');
    } finally {
      await db.close();
      sql.dispose();
      await root.delete(recursive: true);
    }
  });
}
