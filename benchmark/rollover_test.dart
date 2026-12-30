import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test('first read after automatic rollover', () async {
    final dir = Directory.systemTemp.createTempSync();
    final db = await Veltara.open(
      name: 'read',
      root: dir,
      bufferBytes: 1 << 20,
    );
    final reads = <int>[];
    final waits = <int>[];
    try {
      for (int rev = 0; rev < 15; rev++) {
        final bytes = Uint8List(256)..[0] = rev;
        await db.kv.putAll({for (int i = 0; i < 4000; i++) '$i': bytes});
        final watch = Stopwatch()..start();
        final row = await db.kv.get('35');
        reads.add(watch.elapsedMicroseconds);
        expect(row[0], rev);
        await db.flush();
        waits.add(watch.elapsedMicroseconds);
      }
      await db.verifyIntegrity();
      reads.sort();
      waits.sort();
      stdout.writeln('firstReadUs=$reads throughFlushUs=$waits');
    } finally {
      await db.close();
      dir.deleteSync(recursive: true);
    }
  });
}
