import 'dart:io';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/engine.dart';

Future<void> main(List<String> args) async {
  if (Platform.isWindows) throw UnsupportedError('Requires POSIX signals');
  if (args.isNotEmpty) {
    final db = Engine(
      args.first,
      fault: (at) {
        if (at != args.last) return;
        // Signal delivery can be delayed. Never return into the storage
        // operation while the parent is checking the exact kill boundary.
        File('${args.first}/paused').createSync(exclusive: true);
        stdin.readByteSync();
        exit(2);
      },
    );
    db.commit({
      'a': null,
      'b': Uint8List.fromList([2]),
    });
    await db.compact();
    exit(1);
  }
  for (final point in ['write', 'flush', 'sorted', 'manifest', 'installed']) {
    final root = Directory.systemTemp.createTempSync();
    try {
      final initial = Engine(root.path);
      initial.commit({
        'a': Uint8List.fromList([1]),
      });
      await initial.compact();
      initial.close();
      final child = await Process.start(Platform.resolvedExecutable, [
        Platform.script.toFilePath(),
        root.path,
        point,
      ]);
      final errors = child.stderr.transform(systemEncoding.decoder).join();
      final done = child.exitCode;
      var stopped = false;
      try {
        final paused = File('${root.path}/paused');
        final timer = Stopwatch()..start();
        while (!paused.existsSync()) {
          if (timer.elapsed > const Duration(seconds: 30)) {
            throw StateError('No checkpoint at $point');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        final log = File('${root.path}/1.wal');
        if ((point == 'write') != (log.lengthSync() == 0)) {
          throw StateError('Unexpected log position at $point');
        }
        stopped = child.kill(ProcessSignal.sigkill);
        if (!stopped) {
          throw StateError('Could not stop child');
        }
        final code = await done;
        if (code != -9) {
          throw StateError('Expected SIGKILL at $point: $code ${await errors}');
        }
      } finally {
        if (!stopped) child.kill(ProcessSignal.sigkill);
        await done;
      }
      int? recoveredSequence;
      for (var pass = 0; pass < 2; pass++) {
        final db = Engine(root.path);
        try {
          db.verify();
          recoveredSequence ??= db.sequence;
          if (recoveredSequence != db.sequence) {
            throw StateError('Recovery changed after reopen at $point');
          }
          final before =
              db.read('a')?.single == 1 &&
              db.read('b') == null &&
              db.sequence == 1;
          final after =
              db.read('a') == null &&
              db.read('b')?.single == 2 &&
              db.sequence == 2;
          // A crash during the unacknowledged flush may expose either whole state.
          if (!(point == 'write'
              ? before
              : point == 'flush'
              ? before || after
              : after)) {
            throw StateError(
              'Broken atomicity at $point, pass $pass, revision ${db.sequence}, before=$before, after=$after',
            );
          }
          if (pass == 0) await db.compact();
        } finally {
          db.close();
        }
      }
      stdout.writeln('Verified SIGKILL at $point');
    } finally {
      root.deleteSync(recursive: true);
    }
  }
}
