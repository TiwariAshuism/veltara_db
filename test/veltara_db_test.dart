import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  late Directory root;
  late Veltara db;
  final adapter = Adapter<Document>(
    'users',
    (d) => d['id'] as String,
    (d) => d,
    (d) => d,
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp();
    db = await Veltara.open(name: 'test', root: root, adapters: [adapter]);
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });
  test('reopen and isolation', () async {
    await db.transaction((batch) {
      for (var i = 0; i < 1000; i++) {
        batch.put(db.kv, '$i', 'value$i');
      }
    });
    await expectLater(Veltara.open(name: 'test', root: root), throwsStateError);
    await db.close();
    db = await Veltara.open(name: 'test', root: root);
    for (var i = 0; i < 1000; i++) {
      expect(await db.kv.get('$i'), 'value$i');
    }
  });
  test('constraint rollback, query and index', () async {
    final users = db.collection<Document>();
    await users.index(['age'], unique: true);
    await users.put({'id': '1', 'age': 21, 'text': 'Hello Flutter'});
    await expectLater(
      db.transaction((b) {
        b.put(db.kv, 'x', 1);
        users.stage(b, {'id': '2', 'age': 21});
      }),
      throwsStateError,
    );
    expect(await db.kv.get('x'), isNull);
    expect(
      (await users.query().where('age', '=', 21).explain()).single['detail'],
      'index age',
    );
    expect(await users.query().where('age', '>', 18).find(), hasLength(1));
    await users.delete('1');
    expect(await users.query().where('age', '=', 21).find(), isEmpty);
  });
  test('files and expiry', () async {
    await db.files.put('x', Stream.value([1, 2, 3]));
    expect(await db.media.read('x', start: 1).first, [2, 3]);
    await db.cache.put('a', 'b', ttl: Duration.zero);
    expect(await db.cache.get('a'), isNull);
    await db.verifyIntegrity();
  });

  test(
    'authenticated snapshot restores records and media; wrong key fails',
    () async {
      final key = Uint8List.fromList(List.generate(32, (i) => i));
      await db.kv.put('id', 7);
      await db.files.put('data', Stream.value([9, 8, 7]));
      final dest = Directory('${root.path}/backup');
      await db.saveSnapshot(dest, encryptionKey: key);
      await expectLater(
        restoreSnapshot(
          dest,
          root: root,
          name: 'bad',
          encryptionKey: Uint8List(32),
        ),
        throwsA(anything),
      );
      expect(Directory('${root.path}/bad.velt').existsSync(), false);
      await restoreSnapshot(dest, root: root, name: 'copy', encryptionKey: key);
      final copy = await Veltara.open(name: 'copy', root: root);
      try {
        expect(await copy.kv.get('id'), 7);
        expect(await copy.files.read('data').first, [9, 8, 7]);
        await copy.verifyIntegrity();
      } finally {
        await copy.close();
      }
    },
  );
  test('read your writes and abort', () async {
    await expectLater(
      db.atomic<void>((tx) async {
        await tx.kv.put('x', 5);
        expect(await tx.kv.get('x'), 5);
        await tx.files.put('temp', Stream.value([1]));
        throw StateError('rollback');
      }),
      throwsStateError,
    );
    expect(await db.kv.get('x'), isNull);
    await expectLater(db.files.read('temp').first, throwsStateError);
    await db.atomic((tx) async {
      await tx.kv.put('x', 6);
    });
    expect(await db.kv.get('x'), 6);
  });
  test('mock vault rotation and missing key', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await db.vault.put('secret', 'original');
    await db.vault.rotate('secret');
    expect(await db.vault.get('secret'), 'original');
    FlutterSecureStorage.setMockInitialValues({});
    await expectLater(db.vault.get('secret'), throwsStateError);
  });
  test('shared child survives until last parent is removed', () async {
    final c = db.collection<Document>();
    for (final id in ['child', 'a', 'b']) {
      await c.put({'id': id});
    }
    for (final id in ['a', 'b']) {
      await db.link('kids', id, 'child');
    }
    await c.deleteWithChildren('a', relation: 'kids', children: c);
    expect(await c.get('child'), isNotNull);
    await c.deleteWithChildren('b', relation: 'kids', children: c);
    expect(await c.get('child'), isNull);
  });
  test('contending transactions serialize increments', () async {
    await Future.wait([
      for (int n = 0; n < 32; n++)
        db.atomic((tx) async {
          final count = await tx.kv.get('counter') as int? ?? 0;
          await tx.kv.put('counter', count + 1);
        }),
    ]);
    expect(await db.kv.get('counter'), 32);
  });
  test('rolled back collection updates and stale handles', () async {
    await expectLater(
      db.atomic<void>((tx) async {
        await tx.collection<Document>().put({'id': 'abc', 'text': 'rollback'});
        throw StateError('abort');
      }),
      throwsStateError,
    );
    expect(
      await db
          .collection<Document>()
          .query()
          .where('text', '=', 'rollback')
          .find(),
      isEmpty,
    );
    final old = db;
    await db.close();
    db = await Veltara.open(name: 'test', root: root);
    await expectLater(old.kv.get('key'), throwsStateError);
  });
  test('concurrent workers', () async {
    await Future.wait([for (var i = 0; i < 4; i++) worker(db, i)]);
    expect((await db.stats())['records'], 400);
  });
  test('unknown format unchanged', () async {
    final dir = Directory('${root.path}/invalid.velt')..createSync();
    final data = File('${dir.path}/store.db')
      ..writeAsStringSync('foreign file');
    await expectLater(
      Veltara.open(name: 'invalid', root: root),
      throwsStateError,
    );
    expect(data.readAsStringSync(), 'foreign file');
  });
}

Future<void> worker(Veltara db, int n) => Isolate.run(() async {
  for (var i = 0; i < 100; i++) {
    await db.kv.put('$n.$i', i);
  }
});
