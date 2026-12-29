import 'dart:io';

/// Validate the four archives without inheriting the monorepo's exclusions.
Future<void> main() async {
  final scratch = await Directory.systemTemp.createTemp('velt-release-');
  try {
    for (final name in [
      'veltara_db',
      'veltara_db_generator',
      'veltara_db_migrate_hive',
      'veltara_db_migrate_sqlite',
    ]) {
      final core = name == 'veltara_db';
      final source = core ? Directory.current : Directory('packages/$name');
      final dest = await Directory('${scratch.path}/$name').create();
      for (final part in [
        'lib',
        'test',
        'README.md',
        'CHANGELOG.md',
        'LICENSE',
        'pubspec.yaml',
        if (core) ...['example', 'doc'],
      ]) {
        final path = '${source.path}/$part';
        final entries = Directory(path).existsSync()
            ? Directory(path).listSync(recursive: true)
            : [File(path)];
        for (final file in entries.whereType<File>()) {
          if (file.path.endsWith('/.DS_Store') ||
              file.path.endsWith('/veltara_db_base.dart')) {
            continue;
          }
          final output = File(
            dest.path + file.path.substring(source.path.length),
          );
          await output.parent.create(recursive: true);
          await file.copy(output.path);
        }
      }
      if (!core) {
        await File('${dest.path}/pubspec_overrides.yaml').writeAsString(
          'dependency_overrides:\n  veltara_db:\n    path: ../veltara_db\n',
        );
        await File(
          '${dest.path}/.pubignore',
        ).writeAsString('pubspec_overrides.yaml\n.dart_tool/\npubspec.lock\n');
      }
      final result = await Process.run('dart', [
        'pub',
        'publish',
        '--dry-run',
      ], workingDirectory: dest.path);
      stdout.write(result.stdout);
      stderr.write(result.stderr);
      if (result.exitCode != 0) exitCode = result.exitCode;
    }
  } finally {
    await scratch.delete(recursive: true);
  }
}
