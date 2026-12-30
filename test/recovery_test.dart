import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/src/engine/codec.dart';
import 'package:veltara_db/src/engine/engine.dart';

void main() {
  late Directory d;
  setUp(() {
    d = Directory.systemTemp.createTempSync();
  });
  tearDown(() {
    d.deleteSync(recursive: true);
  });

  test('mixed frame lengths across sparse seeks, deletes and reopen', () async {
    final rows = <String, Uint8List>{
      for (var i = 0; i < 1024; i++)
        'k${i.toString().padLeft(4, '0')}': Uint8List(i == 500 ? 20000 : i % 91)
          ..fillRange(0, i == 500 ? 20000 : i % 91, i % 256),
    };
    var db = Engine(d.path);
    addTearDown(() => db.close());
    db.commit(rows);
    await db.compact();
    void verifyRows() {
      for (final key in [
        'k0000',
        'k0500',
        'k0501',
        'k1023',
        'k0001',
        'k0500',
        'k0499',
      ]) {
        expect(db.read(key), rows[key]);
      }
      expect(db.read('absent'), isNull);
    }

    verifyRows();
    rows.remove('k0500');
    rows['k0501'] = Uint8List(0);
    db.commit({'k0500': null, 'k0501': rows['k0501']});
    verifyRows();
    await db.compact();
    db.close();
    db = Engine(d.path);
    verifyRows();
    db.verify();
  });
  for (final target in ['MANIFEST', '1.wal', '1.sst']) {
    test('compaction preserves damaged $target and refuses writes', () async {
      final db = Engine(d.path, bufferBytes: 1);
      addTearDown(db.close);
      db.commit({'k': Uint8List(2)});
      await db.compact();
      db.commit({'k': Uint8List(3)});
      final file = File('${d.path}/$target');
      final damaged = file.readAsBytesSync();
      damaged[damaged.length - 6] ^= 1;
      file.writeAsBytesSync(damaged, flush: true);
      await expectLater(db.compact(), throwsFormatException);
      expect(file.readAsBytesSync(), damaged);
      expect(db.needsCompaction, isFalse);
      expect(() => db.commit({'k': null}), throwsStateError);
    });
  }
  final data = Uint8List.fromList([10, 11]);
  for (final failure in ['write', 'flush', 'sorted', 'manifest']) {
    test('preserve committed state at $failure failure', () async {
      final first = Engine(d.path)..commit({'a': data});
      first.close();
      final db = Engine(
        d.path,
        fault: (at) {
          if (at == failure) {
            throw const FileSystemException(
              'Injected ENOSPC',
              '',
              OSError('no space', 28),
            );
          }
        },
      );
      if (failure == 'write' || failure == 'flush') {
        expect(
          () => db.commit({'a': null, 'b': data}),
          throwsA(isA<FileSystemException>()),
        );
      } else {
        await expectLater(db.compact(), throwsA(isA<FileSystemException>()));
      }
      db.close();
      for (var i = 0; i < 2; i++) {
        final check = Engine(d.path);
        expect(check.read('a'), data);
        expect(check.read('b'), isNull);
        check.verify();
        check.close();
      }
    });
  }
  test('impossible partial WAL suffixes are preserved without truncation', () {
    final db = Engine(d.path)..commit({'a': data});
    db.close();
    final file = File('${d.path}/0.wal');
    final valid = file.readAsBytesSync();
    final next = frame(2, {'b': data});
    for (final suffix in [
      [0],
      next.sublist(0, 5)..[4] = 255,
      next.sublist(0, 17)..[16] ^= 1,
      frame(3, {'b': data}).sublist(0, 16),
      frame(3, {'b': data}).sublist(0, 21),
    ]) {
      final damaged = [...valid, ...suffix];
      file.writeAsBytesSync(damaged);
      expect(() => Engine(d.path), throwsFormatException);
      expect(file.readAsBytesSync(), damaged);
    }
  });
  test('all partial final frames are uncommitted', () {
    final bytes = frame(2, {'a': null, 'b': data});
    final db = Engine(d.path)..commit({'a': data});
    db.close();
    final file = File('${d.path}/0.wal');
    for (var i = 1; i < bytes.length; i++) {
      file.writeAsBytesSync(bytes.sublist(0, i), mode: FileMode.append);
      final next = Engine(d.path);
      expect(next.read('a'), data);
      expect(next.read('b'), isNull);
      next.close();
    }
  });
  test('corruption blocks open and preserves original', () {
    final db = Engine(d.path)..commit({'a': data});
    db.close();
    final file = File('${d.path}/0.wal');
    final bytes = file.readAsBytesSync();
    bytes[22] ^= 1;
    file.writeAsBytesSync(bytes);
    expect(() => Engine(d.path), throwsFormatException);
    expect(file.readAsBytesSync(), bytes);
  });
  test('compaction never resurrects tombstones', () async {
    final db = Engine(d.path, bufferBytes: 1)..commit({'a': data, 'b': data});
    expect(db.needsCompaction, true);
    await db.compact();
    expect(db.memoryBytes, 0);
    db.commit({'a': null});
    await db.compact();
    db.close();
    final next = Engine(d.path);
    expect(next.read('b'), data);
    expect(next.read('a'), isNull);
    next.verify();
    next.close();
  });

  test(
    'safe interrupted initialization and rollover after repeated overwrite',
    () async {
      expect(
        () => Engine(
          d.path,
          fault: (at) {
            if (at == 'manifest') throw StateError('stop');
          },
        ),
        throwsStateError,
      );
      final db = Engine(d.path, bufferBytes: 128);
      for (int i = 0; i < 20; i++) {
        db.commit({'a': data});
      }
      expect(db.needsCompaction, true);
      await db.compact();
      expect(db.needsCompaction, false);
      db.close();
    },
  );
  test('missing entire sorted frame is detected', () async {
    final db = Engine(d.path)..commit({'a': data, 'b': data});
    await db.compact();
    db.close();
    final file = File('${d.path}/1.sst');
    final bytes = file.readAsBytesSync().sublist(frame(1, {'a': data}).length);
    file.writeAsBytesSync(bytes);
    expect(() => Engine(d.path), throwsFormatException);
    expect(file.readAsBytesSync(), bytes);
  });
  test('replay crosses page boundaries and validates long payloads', () {
    final value = Uint8List(300000)..last = 7;
    final db = Engine(d.path)
      ..commit({'a': value})
      ..commit({'b': data});
    db.close();
    final next = Engine(d.path);
    expect(next.read('a')?.last, 7);
    expect(next.read('b'), data);
    next.close();
  });
}
