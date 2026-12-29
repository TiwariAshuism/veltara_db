import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/engine.dart';

/// Pass --small-tmpfs only inside a disposable container with /fault capped at 1 MiB.
void main(List<String> args) {
  if (!Platform.isLinux) {
    throw UnsupportedError('Requires Linux process I/O counters');
  }
  if (args.contains('--small-tmpfs')) {
    final dir = Directory('/fault').createTempSync();
    try {
      final db = Engine(dir.path);
      db.commit({
        'keep': Uint8List.fromList([7]),
      });
      var failed = false;
      try {
        db.commit({'large': Uint8List(2 << 20)});
      } on FileSystemException catch (e) {
        if (e.osError?.errorCode != 28) rethrow;
        failed = true;
      } finally {
        db.close();
      }
      if (!failed) throw StateError('Expected a full tmpfs');
      final recovered = Engine(dir.path);
      try {
        recovered.verify();
        if (recovered.read('keep')?.single != 7 ||
            recovered.read('large') != null) {
          throw StateError('Unexpected recovered data');
        }
      } finally {
        recovered.close();
      }
      stdout.writeln('Verified ENOSPC and reopen');
    } finally {
      dir.deleteSync(recursive: true);
    }
    return;
  }
  Map<String, int> io() => {
    for (final line in File('/proc/self/io').readAsLinesSync())
      line.split(':').first: int.parse(line.split(':').last.trim()),
  };
  for (final durable in [true, false]) {
    final dir = Directory.systemTemp.createTempSync();
    final input = Uint8List(1024);
    final db = Engine(dir.path, durable: durable);
    final before = io();
    for (var i = 0; i < 1000; i++) {
      db.commit({'key$i': input});
    }
    db.flush();
    final after = io();
    db.close();
    final start = Stopwatch()..start();
    final recovered = Engine(dir.path);
    final reopen = start.elapsedMicroseconds;
    for (var i = 0; i < 1000; i++) {
      if (recovered.read('key$i')?.length != 1024) {
        throw StateError('Read mismatch');
      }
    }
    final end = io();
    recovered.close();
    stdout.writeln(
      jsonEncode({
        'durable': durable,
        'payload': 1024000,
        'replayUs': reopen,
        'writeBytes': after['write_bytes']! - before['write_bytes']!,
        'wchar': after['wchar']! - before['wchar']!,
        'readBytes': end['read_bytes']! - after['read_bytes']!,
        'rchar': end['rchar']! - after['rchar']!,
      }),
    );
    dir.deleteSync(recursive: true);
  }
}
