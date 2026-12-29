import 'dart:convert';
import 'dart:io';

/// Build a clean host instead of shipping generated native runner scaffolding.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    throw ArgumentError('Pass a Flutter device ID or ios-build');
  }
  final root = Directory.current;
  final scratch = await Directory.systemTemp.createTemp('velt-host-');
  final app = Directory('${scratch.path}/smoke');
  Future<void> flutter(List<String> command, Directory cwd) async {
    final process = await Process.start(
      'flutter',
      command,
      workingDirectory: cwd.path,
      mode: ProcessStartMode.inheritStdio,
      runInShell: Platform.isWindows,
    );
    final code = await process.exitCode;
    if (code != 0) {
      throw ProcessException('flutter', command, 'Device check failed', code);
    }
  }

  try {
    await flutter([
      'create',
      '--no-pub',
      '--platforms=ios,android,windows,linux,macos',
      'smoke',
    ], scratch);
    final config = File('${app.path}/pubspec.yaml');
    final text = await config.readAsString();
    await config.writeAsString(
      text
          .replaceFirst(
            '\ndependencies:',
            '\ndependencies:\n  veltara_db:\n    path: ${jsonEncode(root.path)}',
          )
          .replaceFirst(
            '\ndev_dependencies:',
            '\ndev_dependencies:\n  vm_service: ^15.0.0\n  integration_test:\n    sdk: flutter',
          ),
    );
    await File(
      'example/veltara_db_example.dart',
    ).copy('${app.path}/lib/main.dart');
    final tests = await Directory('${app.path}/integration_test').create();
    final test = args.contains('--frames')
        ? 'frame_test.dart'
        : 'device_test.dart';
    await File('tool/native/$test.template').copy('${tests.path}/$test');
    await flutter(['pub', 'get'], app);
    if (args.first == 'macos-release') {
      await File(
        'tool/native/release.dart.template',
      ).copy('${app.path}/lib/main.dart');
      await flutter(['build', 'macos', '--release', '--no-pub'], app);
      final exe =
          '${app.path}/build/macos/Build/Products/Release/smoke.app/Contents/MacOS/smoke';
      final runner = await Process.start(exe, []);
      final output = runner.stdout.transform(utf8.decoder).join();
      final errors = runner.stderr.transform(utf8.decoder).join();
      final status = await runner.exitCode.timeout(
        const Duration(minutes: 3),
        onTimeout: () {
          runner.kill();
          return 1;
        },
      );
      final log = await output;
      stdout.write(log);
      stderr.write(await errors);
      if (status != 0 || 'VELTARA_RESULT'.allMatches(log).length != 2) {
        throw StateError('Release probe failed');
      }
    } else if (args.first == 'ios-build') {
      await flutter([
        'build',
        'ios',
        '--simulator',
        '--debug',
        '--no-pub',
      ], app);
    } else {
      await flutter([
        'test',
        'integration_test/$test',
        '--no-pub',
        '-d',
        args.first,
        '-r',
        'expanded',
      ], app);
    }
  } finally {
    await scratch.delete(recursive: true);
  }
}
