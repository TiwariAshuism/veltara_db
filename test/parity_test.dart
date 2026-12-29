import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  late Veltara db;
  late Directory dir;
  final adapter = Adapter<Document>(
    'people',
    (row) => row['id'],
    (row) => row,
    (row) => row,
    rules: {
      'status': const FieldRule(defaultValue: 'new'),
      'id': FieldRule(required: true, pattern: RegExp(r'^[a-z0-9]+$')),
    },
    ignored: {'transient'},
    validate: (row) {
      if (row['age'] < 0) throw ArgumentError('age');
    },
    visibleTo: {
      'age': {'admin'},
    },
  );
  Future<Veltara> open() => Veltara.open(
    name: 'test',
    root: dir,
    adapters: [adapter],
    bufferBytes: 512,
    cacheBytes: 6,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp();
    db = await open();
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  test('validate and project roles before and after indexed updates', () async {
    final people = db.collection<Document>();
    await expectLater(
      people.put({'id': 'bad', 'age': -1}),
      throwsArgumentError,
    );
    for (final id in [3, 1, 2]) {
      await people.put({'id': '$id', 'age': id, 'team': 'a'});
    }
    await people.index(['team', 'age'], unique: true);
    expect(await people.visible('1', {}), {
      'id': '1',
      'team': 'a',
      'status': 'new',
    });
    expect((await people.visible('1', {'admin'}))!['age'], 1);
    expect(
      await people.query().where('age', '>=', 2).aggregate('sum', 'age'),
      5,
    );
    expect(await people.query().where('age', '>=', 2).project(['age']), [
      {'age': 2},
      {'age': 3},
    ]);
    expect((await people.query().find(after: '1', limit: 1)).single['id'], '2');
    expect(
      (await people.query().find(
        orderBy: 'age',
        descending: true,
      )).first['age'],
      3,
    );
    await people.put({'id': '2', 'age': 4, 'team': 'a'});
    await db.close();
    db = await open();
    Query<Document> byAge(int age) => db
        .collection<Document>()
        .query()
        .where('team', '=', 'a')
        .where('age', '=', age);
    expect(await byAge(2).find(), isEmpty);
    expect((await byAge(4).find()).single['id'], '2');
    expect((await byAge(4).explain()).single['detail'], 'index team,age');
  });
  test(
    'reset clears records, relations, indexes and schema across compaction',
    () async {
      await db.migrate(1, {1: (tx) => tx.json.put('ok', true)});
      await db.link('r', 'one', 'two');
      await db.collection<Document>().put({'id': 'one', 'age': 1});
      await db.reset();
      await db.compact();
      await db.close();
      db = await open();
      expect((await db.stats())['records'], 0);
      expect(await db.related('r', 'one'), isEmpty);
      await db.migrate(0, {});
    },
  );
  test('watch observes committed results and can cancel', () async {
    final c = db.collection<Document>();
    final stream = c.query().watch();
    final delivered = expectLater(
      stream.take(2),
      emitsInOrder([isEmpty, hasLength(1)]),
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await c.put({'id': 'a', 'age': 1});
    await delivered;
  });
  test('LRU protects recently touched entries', () async {
    await db.cache.put('x', 'a');
    await db.cache.put('y', 'b');
    await db.cache.get('x');
    await db.cache.put('z', 'c');
    expect(await db.cache.get('x'), 'a');
    expect(await db.cache.get('y'), null);
  });

  test('ordered changes exclude aborted transactions', () async {
    final events = db.kv.changes().take(3).toList();
    await db.kv.put('key', 1);
    await expectLater(
      db.atomic<void>((tx) async {
        await tx.kv.delete('key');
        throw StateError('abort');
      }),
      throwsStateError,
    );
    await db.kv.put('key', 2);
    await db.kv.delete('key');
    final result = await events.timeout(const Duration(seconds: 3));
    expect(result.map((change) => change.keys['key']), [
      ChangeType.insert,
      ChangeType.update,
      ChangeType.delete,
    ]);
    expect(result.last.revision, result.first.revision + 2);
    expect((await db.stats())['activeWatchers'], 0);
  });

  test('defaults, pattern, ignored fields, offset and aggregation', () async {
    final c = db.collection<Document>();
    await expectLater(c.put({'id': '!!', 'age': 1}), throwsArgumentError);
    await c.put({'id': 'a', 'age': 1, 'transient': 'ignore'});
    await c.put({'id': 'b', 'age': 3});
    expect(await c.get('a'), {'id': 'a', 'age': 1, 'status': 'new'});
    expect((await c.query().find(offset: 1)).single['id'], 'b');
    expect(await c.query().aggregate('avg', 'age'), 2);
    expect(await c.query().aggregate('count', 'id'), 2);
  });

  test(
    'read-only cache traffic creates no commits or change notifications',
    () async {
      await db.cache.put('x', 'a');
      final before = await db.stats();
      for (var i = 0; i < 100; i++) {
        await db.cache.get('x');
      }
      final after = await db.stats();
      expect(after['sequence'], before['sequence']);
      expect(after['walBytes'], before['walBytes']);
      expect(after['cacheHits'], 100);
    },
  );
}
