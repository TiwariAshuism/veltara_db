import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/engine.dart';

Future<void> main(List<String> args) async {
  final size = int.parse(args.single);
  final root = Directory.systemTemp.createTempSync();
  final db = Engine(root.path);
  final count = size > 1024 ? 10000 : 100000;
  final row = Uint8List(size)..last = 42;
  final report = <String, int>{'size': size};
  final watch = Stopwatch()..start();
  void mark(String phase) {
    report[phase] = watch.elapsedMicroseconds;
    watch.reset();
  }

  try {
    for (var i = 0; i < count; i += 1000) {
      db.commit({for (var j = i; j < i + 1000; j++) 'key-$j': row});
    }
    mark('write');
    await db.compact();
    mark('compact');
    db.verify();
    mark('verify');
    if (db.keys.length != count || db.read('key-9999')!.last != 42) {
      throw StateError('bad data');
    }
    report['rss'] = ProcessInfo.maxRss;
    print(jsonEncode(report));
  } finally {
    db.close();
    root.deleteSync(recursive: true);
  }
}
