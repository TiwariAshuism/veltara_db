import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:veltara_db/veltara_db.dart';
import 'package:veltara_db_migrate_hive/veltara_db_migrate_hive.dart';

void main() {
  test('Hive capture survives later edits', () async {
    final root = Directory.systemTemp.createTempSync();
    Hive.init(root.path);
    final box = await Hive.openBox<String>('sample');
    final db = await Veltara.open(name: 'target', root: root);
    try {
      await box.put('a', 'before');
      final snap = await captureBox(
        box,
        File('${root.path}/snap'),
        convert: (v) => v,
      );
      await box.put('a', 'after');
      expect(await snap.restore(db), 1);
      expect(await snap.store(db).get('s:a'), 'before');
    } finally {
      await db.close();
      await box.close();
      await root.delete(recursive: true);
    }
  });
}
