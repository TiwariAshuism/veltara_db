import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('documented batch and typed collection example', () async {
    final dir = await Directory.systemTemp.createTemp();
    final users = Adapter<Document>(
      'users',
      (row) => row['id'] as String,
      (row) => row,
      (row) => row,
    );
    final db = await Veltara.open(name: 'people', root: dir, adapters: [users]);
    try {
      await db.transaction((batch) {
        batch.put(db.kv, 'theme', 'dark');
        batch.put(db.json, 'profile', {'name': 'Ada'});
      });
      expect(await db.kv.get('theme'), 'dark');
      final people = db.collection<Document>();
      await people.index(['age']);
      await people.put({'id': 'a', 'age': 24, 'bio': 'Flutter developer'});
      final query = people.query().where('age', '>', 18);
      final results = await query.find(orderBy: 'age', limit: 20);
      expect(results.single['id'], 'a');
      expect((await query.explain()).single['detail'], 'range age');
      final created = await people.insert(
        (id) => {'id': id, 'age': 31, 'bio': 'Local author'},
        prefix: 'user-',
      );
      final page = await people.query().watch(orderBy: 'age', limit: 20).first;
      expect(page.last, created);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
