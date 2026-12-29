import 'dart:io';
import 'package:veltara_db/src/engine/engine.dart';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty) {
    try {
      Engine(args.first).close();
    } on FileSystemException catch (e) {
      stderr.writeln(e);
      exitCode = 7;
    }
    return;
  }
  final root = Directory.systemTemp.createTempSync();
  try {
    Future<ProcessResult> probe() => Process.run(Platform.resolvedExecutable, [
      Platform.script.toFilePath(),
      root.path,
    ]);
    final db = Engine(root.path);
    try {
      final blocked = await probe();
      if (blocked.exitCode != 7) {
        throw StateError('Unexpected second open: ${blocked.exitCode}');
      }
    } finally {
      db.close();
    }
    final allowed = await probe();
    if (allowed.exitCode != 0) {
      throw StateError('Did not release lock: ${allowed.stderr}');
    }
    stdout.writeln('Concurrent process rejected. Lock released after close.');
  } finally {
    root.deleteSync(recursive: true);
  }
}
