import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  for (final mode in Durability.values) {
    test('profile ${mode.name}', () async {
      const n = int.fromEnvironment('N', defaultValue: 1000);
      final dir = await Directory.systemTemp.createTemp();
      final metrics = <String, dynamic>{'mode': mode.name, 'n': n};
      final adapter = Adapter<Document>(
        'people',
        (d) => d['id'],
        (d) => d,
        (d) => d,
      );
      Future<Veltara> open() => Veltara.open(
        name: 'data',
        root: dir,
        durability: mode,
        adapters: [adapter],
      );
      final watch = Stopwatch()..start();
      int us() => watch.elapsedMicroseconds;
      Future<void> measure(
        String label,
        Future<void> Function(int) call,
        int count,
      ) async {
        final samples = <int>[];
        final start = us();
        for (var i = 0; i < count; i++) {
          final a = us();
          await call(i);
          samples.add(us() - a);
        }
        metrics['${label}OpsSec'] = (count * 1e6 / (us() - start)).round();
        samples.sort();
        metrics['${label}Us'] = [
          for (final percentile in [50, 95, 99])
            samples[(count * percentile / 100).ceil() - 1],
        ];
      }

      int disk() => dir
          .listSync(recursive: true)
          .whereType<File>()
          .fold<int>(0, (n, f) => n + f.lengthSync());
      var db = await open();
      metrics['createUs'] = us();
      try {
        final store = db.kv;
        await measure('write', (i) => store.put('$i', 'value$i'), n);
        metrics['diskAfterWrites'] = disk();
        await measure('read', (i) async {
          if (await store.get('$i') != 'value$i') throw StateError('read');
        }, n);
        await measure('missing', (i) async {
          await store.get('missing');
        }, 100);
        final data = {for (int i = 0; i < n; i++) '$i': 'value$i'};
        await measure('batchWrite', (i) => store.putAll(data), 5);
        await measure('batchRead', (i) async {
          expect((await store.getAll(data.keys)).length, n);
        }, 5);
        final c = db.collection<Document>();
        await c.index(['age']);
        await measure('indexedWrite', (i) => c.put({'id': '$i', 'age': i}), n);
        await measure('query', (i) async {
          expect((await c.query().where('age', '=', i).find()).length, 1);
        }, 100);
        var start = us();
        for (final row in data.entries) {
          jsonDecode(jsonEncode([row.key, row.value]));
        }
        metrics['codecUs'] = us() - start;
        await db.close();
        start = us();
        db = await open();
        metrics['reopenUs'] = us() - start;
        expect(await db.kv.get('999'), 'value999');
        metrics['peakRSS'] = ProcessInfo.maxRss;
        metrics['diskBytes'] = disk();
        // ignore: avoid_print
        print(jsonEncode(metrics));
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
