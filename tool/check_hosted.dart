import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

// Exercise hosted dependency resolution without uploading packages or using
// path overrides. Only third-party package lookups go to pub.dev.
Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('velt-consumer-');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final url = 'http://127.0.0.1:${server.port}';
  final responses = <String, List<int>>{};
  final dependencies = <String, Object>{
    'flutter': {'sdk': 'flutter'},
  };
  try {
    final tests = await Directory('${root.path}/test').create();
    for (final path in [
      '.',
      'packages/veltara_db_generator',
      'packages/veltara_db_migrate_hive',
      'packages/veltara_db_migrate_sqlite',
    ]) {
      final spec =
          loadYaml(await File('$path/pubspec.yaml').readAsString()) as YamlMap;
      final name = spec['name'] as String;
      final version = spec['version'] as String;
      dependencies[name] = version;
      for (final dep in ['hive', 'sqlite3']) {
        if (spec['dependencies'][dep] != null) {
          dependencies[dep] = spec['dependencies'][dep];
        }
      }
      final tar = await Process.run(
        'tar',
        [
          '-czf',
          '-',
          'lib',
          'pubspec.yaml',
          'LICENSE',
          'README.md',
          'CHANGELOG.md',
        ],
        workingDirectory: path,
        stdoutEncoding: null,
        environment: {'COPYFILE_DISABLE': '1'},
      );
      if (tar.exitCode != 0) throw StateError(tar.stderr.toString());
      final bytes = tar.stdout as List<int>;
      final archive = '/archives/$name.tar.gz';
      responses[archive] = bytes;
      final entry = {
        'version': version,
        'pubspec': spec,
        'archive_url': '$url$archive',
        'archive_sha256': sha256.convert(bytes).toString(),
        'published': DateTime.now().toUtc().toIso8601String(),
      };
      responses['/api/packages/$name'] = utf8.encode(
        jsonEncode({
          'name': name,
          'latest': entry,
          'versions': [entry],
        }),
      );
      if (path != '.') {
        for (final file in Directory(
          '$path/test',
        ).listSync().whereType<File>()) {
          if (file.path.endsWith('.dart')) {
            await file.copy('${tests.path}/${file.uri.pathSegments.last}');
          }
        }
      }
    }
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      final data = responses[path];
      if (request.method != 'GET') {
        response.statusCode = 405;
      } else if (data != null) {
        response.headers.contentType = path.startsWith('/api/')
            ? ContentType.json
            : ContentType.binary;
        response.add(data);
      } else if (RegExp(
            r'^/api/packages/[a-z0-9_]+(/advisories)?$',
          ).hasMatch(path) &&
          !path.startsWith('/api/packages/veltara_db')) {
        await response.redirect(Uri.https('pub.dev', path));
        return;
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    await File('${root.path}/pubspec.yaml').writeAsString(
      jsonEncode({
        'name': 'consumer',
        'environment': {'sdk': '^3.10.0'},
        'dependencies': dependencies,
        'dev_dependencies': {
          'flutter_test': {'sdk': 'flutter'},
        },
      }),
    );
    for (final args in [
      ['pub', 'get'],
      ['test', '--no-pub', '-r', 'expanded'],
    ]) {
      final result = await Process.run(
        'flutter',
        args,
        workingDirectory: root.path,
        environment: {'PUB_HOSTED_URL': url, 'PUB_CACHE': '${root.path}/cache'},
        runInShell: Platform.isWindows,
      );
      stdout.write(result.stdout);
      stderr.write(result.stderr);
      if (result.exitCode != 0) throw StateError('flutter $args failed');
    }
  } finally {
    await server.close(force: true);
    await root.delete(recursive: true);
  }
}
