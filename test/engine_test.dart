import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/src/engine/engine.dart';

void main() {
  test('UTF-8 keys round trip without replacement aliases', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final db = Engine(dir.path);
    expect(() => db.commit({'\ud800': Uint8List(0)}), throwsArgumentError);
    db.commit({'\ufeffx': Uint8List(1), 'x': Uint8List(2), '🐝': Uint8List(3)});
    db.close();
    final next = Engine(dir.path);
    addTearDown(next.close);
    expect(next.read('\ufeffx')!.length, 1);
    expect(next.read('x')!.length, 2);
    expect(next.read('🐝')!.length, 3);
  });

  test(
    'immutable read window handles cross-block, backward and sparse seeks',
    () async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final db = Engine(dir.path);
      addTearDown(db.close);
      final records = {
        for (var i = 0; i < 1200; i++)
          i.toString().padLeft(5, '0'): Uint8List(
            i % 107 == 0 ? 36000 : 65 + i % 173,
          )..fillRange(0, 64, i % 256),
      };
      db.commit(records);
      await db.compact();
      final keys = records.keys.toList();
      for (final key in [
        ...keys,
        ...keys.reversed,
        for (int i = 0; i < 1200; i++) keys[i * 311 % 1200],
      ]) {
        final value = db.read(key)!;
        expect(value.length, records[key]!.length);
        expect(value[63], records[key]![63]);
      }
    },
  );

  test(
    'repeated batch advances revision and partial updates survive replay',
    () async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final db = Engine(dir.path);
      final batch = {
        for (var i = 0; i < 100; i++) 'k$i': Uint8List.fromList([i]),
      };
      db.commit(batch);
      db.commit(batch);
      db.commit({...batch, 'k4': null, 'k8': Uint8List(2)});
      db.close();
      final reopened = Engine(dir.path);
      addTearDown(reopened.close);
      expect(reopened.sequence, 3);
      expect(reopened.read('k4'), isNull);
      expect(reopened.read('k8'), [0, 0]);
      expect(reopened.read('k7'), [7]);
      await reopened.compact();
      reopened.commit({'k4': Uint8List(0), 'k8': null, 'a': Uint8List(0)});
      final expected = reopened.keys.toList();
      expect(expected, orderedEquals(expected.toList()..sort()));
      await reopened.compact();
      expect(reopened.keys, expected);
      reopened.verify();
    },
  );

  test('binary CRUD, empty values, tombstones and replay', () {
    final dir = Directory.systemTemp.createTempSync();
    final db = Engine(dir.path);
    db.commit({
      'a': Uint8List(0),
      '🐝': Uint8List.fromList([0, 255]),
    });
    db.commit({'a': null});
    db.close();
    final next = Engine(dir.path);
    expect(next.read('🐝'), [0, 255]);
    expect(next.read('a'), isNull);
    expect(next.keys, ['🐝']);
    next.close();
    dir.deleteSync(recursive: true);
  });
}
