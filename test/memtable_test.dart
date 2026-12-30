import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('hash writes preserve sorted pages and replay in either mode', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final adapter = Adapter<Document>(
      'items',
      (v) => v['id'],
      (v) => v,
      (v) => v,
    );
    Future<Veltara> open(MemTableMode mode) => Veltara.open(
      root: root,
      name: 'test',
      adapters: [adapter],
      memTable: mode,
    );
    var db = await open(MemTableMode.hash);
    addTearDown(() => db.close());
    Future<List<String>> keys() async => [
      for (final row in await db.collection<Document>().query().find())
        row['id'] as String,
    ];
    final items = db.collection<Document>();
    for (final key in ['z', 'a', 'b']) {
      await items.put({'id': key});
    }
    expect(await keys(), ['a', 'b', 'z']);
    await items.delete('b');
    await items.put({'id': 'z', 'n': 1});
    await items.put({'id': 'c'});
    expect(await keys(), ['a', 'c', 'z']);
    await db.compact();
    await items.delete('a');
    await items.put({'id': 'd'});
    for (final mode in MemTableMode.values) {
      await db.close();
      db = await open(mode);
      expect(await keys(), ['c', 'd', 'z']);
      expect((await db.collection<Document>().get('z'))!['n'], 1);
      await db.verifyIntegrity();
    }
  });
}
