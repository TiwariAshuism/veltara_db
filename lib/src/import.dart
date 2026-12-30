part of '../veltara_db.dart';

/// A sealed, ordered set of JSON records. Keep the digest outside the file.
class ImportSnapshot {
  /// Private plaintext snapshot.
  final File file;

  /// SHA-256 digest recorded at capture.
  final String digest;

  /// Resume an earlier import with the original file and digest.
  const ImportSnapshot(this.file, this.digest);

  // JSON otherwise silently converts byte buffers into ordinary lists.
  static void _checkValue(Object? value, Set<Object> parents) {
    if (value is Uint8List) {
      throw ArgumentError('Convert binary values to portable JSON explicitly');
    }
    if (value is! Map && value is! List) return;
    if (!parents.add(value!)) throw ArgumentError('Cyclic snapshot value');
    final children = value is Map ? value.values : value as List;
    for (final child in children) {
      _checkValue(child, parents);
    }
    parents.remove(value);
  }

  /// Capture a stable ordered source into a fresh file. Keep writers paused or use a source transaction.
  static Future<ImportSnapshot> capture(
    File target,
    Stream<(String, Object?)> records,
  ) async {
    await target.create(exclusive: true);
    try {
      final out = await target.open(mode: FileMode.write);
      try {
        final parents = Set<Object>.identity();
        await for (final (key, value) in records) {
          _checkValue(value, parents);
          await out.writeString('${jsonEncode([key, value])}\n');
        }
        await out.flush();
      } finally {
        await out.close();
      }
      return ImportSnapshot(
        target,
        (await sha256.bind(target.openRead()).first).toString(),
      );
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }

  Stream<List<dynamic>> _rows() async* {
    await for (final line
        in file
            .openRead()
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      final row = jsonDecode(line);
      if (row is! List || row.length != 2 || row.first is! String) {
        throw const FormatException('Expected a key/value pair');
      }
      yield row;
    }
  }

  /// Resume verified batches in an isolated namespace and return the number of records.
  Future<int> restore(
    Veltara db, {
    int batchSize = 128,
    void Function(int)? progress,
  }) async {
    if (batchSize < 1) throw ArgumentError.value(batchSize);
    // Never reopen a caller-controlled path between validation and commits.
    final staging = await file.parent.createTemp('.velt-import-');
    try {
      final copy = await file.copy(p.join(staging.path, 'records'));
      if ((await sha256.bind(copy.openRead()).first).toString() != digest) {
        throw StateError('Snapshot changed');
      }
      final snapshot = ImportSnapshot(copy, digest);
      await snapshot._validateKeys();
      return await snapshot._apply(db, batchSize, progress);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<void> _validateKeys() async {
    final keys = <String>{};
    await for (final row in _rows()) {
      if (!keys.add(row.first as String)) {
        throw StateError('Duplicate snapshot key');
      }
    }
  }

  Future<int> _apply(
    Veltara db,
    int batchSize,
    void Function(int)? progress,
  ) async {
    final checkpoint = Store._(db, 'imports');
    final dest = store(db);
    final cursor = (await checkpoint.get(digest) as int?) ?? 0;
    var i = 0;
    final batch = <List<dynamic>>[];
    Future<void> commit() async {
      await db.transaction((b) {
        for (final row in batch) {
          b.put(dest, row.first as String, row.last);
        }
        b.put(checkpoint, digest, i);
      });
      batch.clear();
      progress?.call(i);
    }

    await for (final row in _rows()) {
      if (++i <= cursor) continue;
      batch.add(row);
      if (batch.length == batchSize) await commit();
    }
    if (batch.isNotEmpty) await commit();
    if ((await db._read(_Cmd.count, [dest.name])).single['count'] != i) {
      throw StateError('Record count mismatch or duplicate keys');
    }
    Future<void> verifyBatch() async {
      final results = await dest.getAll(
        batch.map((row) => row.first as String),
      );
      for (final row in batch) {
        if (!results.containsKey(row.first) ||
            jsonEncode(results[row.first]) != jsonEncode(row.last)) {
          throw StateError('Snapshot verification failed');
        }
      }
      batch.clear();
    }

    await for (final row in _rows()) {
      batch.add(row);
      if (batch.length == batchSize) await verifyBatch();
    }
    if (batch.isNotEmpty) await verifyBatch();
    if ((await sha256.bind(file.openRead()).first).toString() != digest) {
      throw StateError('Snapshot changed during import');
    }
    return i;
  }

  /// Read the destination namespace specific to this source digest.
  Store store(Veltara db) => Store._(db, 'import:$digest');
}
