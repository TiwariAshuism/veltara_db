part of '../veltara_db.dart';

/// Native snapshot directory. A caller-supplied 32-byte key protects each chunk.
extension Snapshots on Veltara {
  /// Create a new snapshot directory. Staging uses plaintext. Supply a 32-byte key to encrypt the archive.
  Future<void> saveSnapshot(
    Directory target, {
    Uint8List? encryptionKey,
  }) async {
    if (await target.exists()) {
      throw StateError('Use a fresh snapshot directory');
    }
    final parent = target.parent;
    await parent.create(recursive: true);
    final staging = await parent.createTemp('snapshot-');
    try {
      final raw = await staging.createTemp('raw-');
      final packed = await staging.createTemp('packed-');
      await _send([], action: 'backup:${p.join(raw.path, 'records.vlt')}');
      await _pack(raw, packed, encryptionKey);
      await packed.rename(target.path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  /// Export preferences, JSON and collections to a new plaintext file. This is a partial export.
  Future<void> exportJson(File target) async {
    final rows = await _read(_Cmd.export);
    final records = [
      for (final row in rows)
        {
          'namespace': row['ns'],
          'key': row['k'],
          'value': row['v'] is! Uint8List
              ? row['v']
              : {'bytes': base64Encode(row['v'] as Uint8List)},
        },
    ];
    await target.create(exclusive: true);
    await target.writeAsString(jsonEncode(records), flush: true);
  }
}

Future<Uint8List> _transform(
  List<int> data,
  Uint8List? key,
  String context, {
  bool decrypt = false,
}) async {
  if (key == null) return Uint8List.fromList(data);
  if (key.length != 32) throw ArgumentError('A 32-byte key is required');
  final cipher = AesGcm.with256bits();
  final secret = SecretKey(key);
  final aad = utf8.encode(context);
  if (decrypt) {
    return Uint8List.fromList(
      await cipher.decrypt(
        SecretBox.fromConcatenation(data, nonceLength: 12, macLength: 16),
        secretKey: secret,
        aad: aad,
      ),
    );
  }
  return (await cipher.encrypt(
    data,
    secretKey: secret,
    aad: aad,
  )).concatenation();
}

Future<void> _pack(Directory raw, Directory packed, Uint8List? key) async {
  final manifest = <String, Object>{};
  await for (final entity in raw.list()) {
    final name = p.basename(entity.path);
    final input = File(entity.path);
    final reader = await input.open();
    var count = 0;
    try {
      while (true) {
        final bytes = await reader.read(1024 * 1024);
        if (bytes.isEmpty) break;
        final label = '$name.${count++}';
        await File(
          p.join(packed.path, label),
        ).writeAsBytes(await _transform(bytes, key, label), flush: true);
      }
    } finally {
      await reader.close();
    }
    final digest = (await sha256.bind(input.openRead()).first).toString();
    if (name != 'records.vlt' && digest != name) {
      throw StateError('Damaged attachment $name');
    }
    manifest[name] = [count, digest];
  }
  await File(p.join(packed.path, 'manifest')).writeAsBytes(
    await _transform(utf8.encode(jsonEncode(manifest)), key, 'manifest'),
    flush: true,
  );
}

/// Restore to a fresh database name. The original store is never overwritten.
Future<void> restoreSnapshot(
  Directory source, {
  required Directory root,
  required String name,
  Uint8List? encryptionKey,
}) async {
  if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(name)) {
    throw ArgumentError.value(name);
  }
  final target = Directory(p.join(root.path, '$name.velt'));
  if (await target.exists()) throw StateError('Target already exists');
  Future<Uint8List> unpack(String label) async => _transform(
    await File(p.join(source.path, label)).readAsBytes(),
    encryptionKey,
    label,
    decrypt: true,
  );
  final manifest =
      jsonDecode(utf8.decode(await unpack('manifest'))) as Document;
  if (!manifest.containsKey('records.vlt')) {
    throw FormatException('Missing database');
  }
  await root.create(recursive: true);
  final stage = await root.createTemp('restore-');
  try {
    for (final entry in manifest.entries) {
      final file = entry.key == 'records.vlt'
          ? File(p.join(stage.path, 'records.vlt'))
          : _blob(stage.path, entry.key);
      final out = await file.open(mode: FileMode.write);
      try {
        final count = entry.value[0] as int;
        for (int i = 0; i < count; i++) {
          await out.writeFrom(await unpack('${entry.key}.$i'));
        }
        await out.flush();
      } finally {
        await out.close();
      }
      if ((await sha256.bind(file.openRead()).first).toString() !=
          entry.value[1]) {
        throw StateError('Checksum mismatch');
      }
    }
    final restored = await stage.createTemp('verified-');
    final engine = Engine(restored.path);
    try {
      final input = File(p.join(stage.path, 'records.vlt')).openSync();
      try {
        var seq = 0;
        while (true) {
          final item = readFrame(input);
          if (item == null || item.$1 != ++seq) {
            throw const FormatException('Incomplete snapshot');
          }
          if (item.$2.isEmpty) break;
          engine.commit(item.$2);
          if (engine.needsCompaction) await engine.compact();
        }
        if (input.positionSync() != input.lengthSync()) {
          throw const FormatException('Trailing snapshot content');
        }
      } finally {
        input.closeSync();
      }
      engine.verify();
      final view = _View(engine);
      for (final id in view.keys('files')) {
        final ref = view.value('files', id);
        if (ref is Uint8List) continue;
        final hash = ref['digest'] as String;
        if (manifest[hash]?[1] != hash) throw StateError('Bad attachment');
        final blob = _blob(restored.path, hash);
        if (!blob.existsSync()) await _blob(stage.path, hash).rename(blob.path);
        if (await blob.length() != ref['size']) {
          throw StateError('Bad attachment size');
        }
      }
    } finally {
      engine.close();
    }
    if (await target.exists()) throw StateError('Target exists');
    await restored.rename(target.path);
  } finally {
    await stage.delete(recursive: true);
  }
}

void _snapshot(Engine engine, String dest) {
  engine.verify();
  final file = File(dest).openSync(mode: FileMode.write);
  try {
    var n = 0;
    for (final key in engine.keys) {
      file.writeFromSync(frame(++n, {key: engine.read(key)}));
    }
    file.writeFromSync(frame(++n, {}));
    file.flushSync();
  } finally {
    file.closeSync();
  }
  final view = _View(engine);
  for (final id in view.keys('files')) {
    final ref = view.value('files', id);
    if (ref is Uint8List) continue;
    final hash = ref['digest'] as String;
    final source = _blob(engine.path, hash);
    final out = File(p.join(p.dirname(dest), hash));
    if (!out.existsSync()) source.copySync(out.path);
    if (out.lengthSync() != ref['size']) {
      throw StateError('Bad attachment size');
    }
  }
}
