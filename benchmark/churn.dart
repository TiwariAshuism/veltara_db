import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:veltara_db/src/engine/engine.dart';

/// Sustained replacement traffic, repeated automatic rollover and restarts.
Future<void> main(List<String> args) async {
  final rounds = args.isEmpty ? 5000 : int.parse(args.first);
  final mib = args.length < 2 ? 8 : int.parse(args[1]);
  if (mib < 1 || mib > 128) throw ArgumentError('Buffer must be 1 to 128 MiB');
  if (rounds < 100) throw ArgumentError('At least 100 batches required');
  const width = 100, slots = 10000, size = 128;
  for (final durable in [true, false]) {
    final dir = Directory.systemTemp.createTempSync();
    Engine open() => Engine(dir.path, durable: durable, bufferBytes: mib << 20);
    var db = open();
    final pauses = <int>[];
    final batches = <int>[];
    int generation = 0,
        bytesWritten = File('${dir.path}/MANIFEST').lengthSync();
    final clock = Stopwatch()..start();
    try {
      for (var i = 0; i < rounds; i++) {
        final start = clock.elapsedMicroseconds;
        final value = Uint8List(size);
        ByteData.sublistView(value).setUint32(0, i);
        db.commit({
          for (var j = 0; j < width; j++) '${(i * width + j) % slots}': value,
        });
        if (db.needsCompaction) {
          final before = clock.elapsedMicroseconds;
          final wal = File('${dir.path}/$generation.wal');
          final length = wal.lengthSync();
          await db.compact();
          pauses.add(clock.elapsedMicroseconds - before);
          generation = db.sequence;
          bytesWritten +=
              length +
              File('${dir.path}/$generation.sst').lengthSync() +
              File('${dir.path}/MANIFEST').lengthSync();
        }
        batches.add(clock.elapsedMicroseconds - start);
        if (i % 500 == 499) {
          db.flush();
          db.close();
          db = open();
        }
      }
      db.flush();
      clock.stop();
      bytesWritten += File('${dir.path}/$generation.wal').lengthSync();
      db.close();
      db = open();
      db.verify();
      if (db.keys.length != slots || db.sequence != rounds) {
        throw StateError('Recovery mismatch');
      }
      for (var i = 0; i < slots; i++) {
        final expected =
            rounds - 1 - ((rounds - 1 - i ~/ width) % (slots ~/ width));
        if (ByteData.sublistView(db.read('$i')!).getUint32(0) != expected) {
          throw StateError('Stale key $i');
        }
      }
      batches.sort();
      pauses.sort();
      stdout.writeln(
        jsonEncode({
          'durable': durable,
          'bufferMiB': mib,
          'records': width * rounds,
          'live': slots,
          'seconds': clock.elapsedMicroseconds / 1e6,
          'compactions': pauses.length,
          'batchP50Us': batches[rounds ~/ 2],
          'batchP99Us': batches[(rounds * .99).ceil() - 1],
          'maxPauseUs': pauses.isEmpty ? 0 : pauses.last,
          'writtenBytes': bytesWritten,
          'logicalAmplification': bytesWritten / (rounds * width * size),
          'peakRSS': ProcessInfo.maxRss,
        }),
      );
    } finally {
      db.close();
      dir.deleteSync(recursive: true);
    }
  }
}
