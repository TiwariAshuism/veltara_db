import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/engine.dart';

/// Fresh durable store, one batch and 10,000 checked operations per phase.
Future<void> main(List<String> args) async {
  const n = 10000;
  final size = args.isEmpty ? 64 : int.parse(args.single);
  if (size < 4 || size > 4096) throw ArgumentError.value(size);
  final root = Directory.systemTemp.createTempSync();
  final keys = List.generate(n, (i) => i.toString().padLeft(5, '0'));
  final order = List.generate(n, (i) => i)..shuffle(Random(42));
  final rows = {
    for (var i = 0; i < n; i++)
      keys[i]: (ByteData(size)..setUint32(0, i)).buffer.asUint8List(),
  };
  final db = Engine(root.path);
  final results = <String, int>{'bytes': size};
  void measure(String phase, void Function() run) {
    final watch = Stopwatch()..start();
    run();
    results[phase] = watch.elapsedMicroseconds;
  }

  void check(int i) {
    final value = db.read(keys[i])!;
    if (value.length != size || ByteData.sublistView(value).getUint32(0) != i) {
      throw StateError('wrong row $i');
    }
  }

  try {
    measure('batch', () => db.commit(rows));
    await db.compact();
    measure('random', () => order.forEach(check));
    measure('ordered', () {
      for (var i = 0; i < n; i++) {
        check(i);
      }
    });
    measure('missing', () {
      for (final key in keys) {
        if (db.read('x$key') != null) throw StateError('unexpected hit');
      }
    });
    db.verify();
    stdout.writeln(jsonEncode(results));
  } finally {
    db.close();
    root.deleteSync(recursive: true);
  }
}
