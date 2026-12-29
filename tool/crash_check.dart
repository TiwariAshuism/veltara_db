import 'dart:io';
import 'dart:typed_data';
import 'package:veltara_db/src/engine/engine.dart';

Future<void> main(List<String> args) async {
  if (Platform.isWindows) throw UnsupportedError('Requires POSIX signals');
  if (args.isNotEmpty) {
    final db = Engine(
      args.first,
      fault: (at) {
        if (at == args.last) Process.killPid(pid, ProcessSignal.sigkill);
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
      final child = await Process.run(Platform.resolvedExecutable, [
        Platform.script.toFilePath(),
        root.path,
        point,
      ]);
      if (child.exitCode != -9) {
        throw StateError(
          'Expected SIGKILL at $point: ${child.exitCode} ${child.stderr}',
        );
      }
      for (var pass = 0; pass < 2; pass++) {
        final db = Engine(root.path);
        try {
          db.verify();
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
            throw StateError('Broken atomicity at $point');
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
