import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/engine.dart';

void main(List<String> args) async {
  for (final n
      in args.isEmpty ? [10000, 100000, 1000000] : args.map(int.parse)) {
    final root = Directory.systemTemp.createTempSync();
    Engine open() => Engine(root.path);
    var db = open();
    final timer = Stopwatch()..start();
    final report = <String, int>{'records': n};
    void mark(String phase) {
      report[phase] = timer.elapsedMilliseconds;
      timer.reset();
    }

    try {
      for (var i = 0; i < n; i += 1000) {
        db.commit({
          for (var j = i; j < i + 1000 && j < n; j++)
            '$j': Uint8List.fromList(utf8.encode('value$j')),
        });
      }
      mark('writeMs');
      await db.compact();
      mark('compactMs');
      db.close();
      db = open();
      mark('openMs');
      if (db.keys.length != n) throw StateError('count');
      mark('scanMs');
      for (var i = 0; i < n; i++) {
        if (utf8.decode(db.read('$i')!) != 'value$i') {
          throw StateError('key $i');
        }
      }
      mark('readMs');
      db.commit({
        '0': null,
        'updated': Uint8List.fromList([9]),
      });
      await db.compact();
      mark('mergeMs');
      if (db.read('0') != null ||
          db.read('updated')?.single != 9 ||
          db.keys.length != n) {
        throw StateError('Merge lost update');
      }
      db.verify();
      mark('verifyMs');
      report['peakRSS'] = ProcessInfo.maxRss;
      report['disk'] = root.listSync().whereType<File>().fold(
        0,
        (s, f) => s + f.lengthSync(),
      );
      stdout.writeln(jsonEncode(report));
    } finally {
      db.close();
      root.deleteSync(recursive: true);
    }
  }
}
