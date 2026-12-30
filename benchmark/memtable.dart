import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/engine.dart';

Future<void> main(List<String> args) async {
  final root = Directory.systemTemp.createTempSync();
  final db = Engine(root.path, hashMemtable: args.contains("hash"));
  final keys = List.generate(40000, (i) => 'item-$i')..shuffle(Random(42));
  final rows = {for (final k in keys) k: Uint8List(32)};
  final results = <String, int>{};
  final watch = Stopwatch()..start();
  void mark(String name) {
    results[name] = watch.elapsedMicroseconds;
    watch.reset();
  }

  try {
    db.commit(rows);
    mark('write');
    void read() {
      for (final k in keys) {
        if (db.read(k)?.length != 32 || db.read('x$k') != null) {
          throw StateError(k);
        }
      }
    }

    read();
    mark('point');
    if (db.keys.length != keys.length) throw StateError('scan');
    mark('firstScan');
    read();
    mark('afterScan');
    await db.compact();
    mark('compact');
    db.verify();
    results['peakRSS'] = ProcessInfo.maxRss;
    print(jsonEncode(results));
  } finally {
    db.close();
    root.deleteSync(recursive: true);
  }
}
