part of '../veltara_db.dart';

File _blob(String path, String hash) {
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
    throw FormatException('Bad digest');
  }
  return File(p.join(path, '$hash.blob'));
}

/// Stream immutable content through logical keys shared with blobs and media.
class Files {
  final Veltara _db;
  Files._(this._db);
  Store get _meta => Store._(_db, 'files');

  /// Stage content, hash it, then commit the reference.
  Future<void> put(String key, Stream<List<int>> stream) async {
    final stage = await Directory(_db.directory).createTemp('stage-');
    try {
      final temp = File(p.join(stage.path, 'payload'));
      final file = await temp.open(mode: FileMode.write);
      try {
        await for (final chunk in stream) {
          await file.writeFrom(chunk);
        }
        await file.flush();
      } finally {
        await file.close();
      }
      final hash = (await sha256.bind(temp.openRead()).first).toString();
      final dest = _blob(_db.directory, hash);
      final size = await temp.length();
      if (!await dest.exists()) {
        await temp.rename(dest.path);
      } else {
        await _verify(hash);
      }
      await _meta.put(key, {'digest': hash, 'size': size});
    } finally {
      await stage.delete(recursive: true);
    }
  }

  Future<void> _verify(String hash) async {
    if ((await sha256.bind(_blob(_db.directory, hash).openRead()).first)
            .toString() !=
        hash) {
      throw StateError('Damaged file $hash');
    }
  }

  /// Stream a byte range with an exclusive end offset.
  Stream<List<int>> read(String key, {int start = 0, int? end}) async* {
    final row = await _meta.get(key);
    if (row is Uint8List) {
      final stop = RangeError.checkValidRange(start, end, row.length);
      yield Uint8List.sublistView(row, start, stop);
      return;
    }
    if (row == null) throw StateError('Missing file');
    RangeError.checkValidRange(start, end, row['size'] as int);
    final file = _blob(_db.directory, row['digest'] as String);
    if (await file.length() != row['size']) {
      throw StateError('Damaged file length');
    }
    yield* file.openRead(start, end);
  }

  /// Remove the reference without erasing shared content.
  Future<void> delete(String key) => _meta.delete(key);
}

/// Small bytes and streamed attachments share keys with files and media.
/// A streamed value must be read through read() to avoid materializing it.
class Blobs {
  final Veltara _db;
  Blobs._(this._db);

  /// Store a small byte array inline.
  Future<void> put(String key, Uint8List bytes) =>
      _db.files._meta.put(key, bytes);

  /// Store a gzip-compressed inline byte array.
  Future<void> putCompressed(String key, Uint8List bytes) =>
      _db.files._meta.putCompressed(key, bytes);

  /// Store large objects externally using a content digest.
  Future<void> putStream(String key, Stream<List<int>> chunks) =>
      _db.files.put(key, chunks);

  /// Read inline bytes. Use read for external content.
  Future<Uint8List?> get(String key) async {
    final raw = await _db.files._meta.get(key);
    if (raw is Document) {
      throw StateError('Streamed attachment requires read()');
    }
    return raw as Uint8List?;
  }

  /// Stream a byte range with an exclusive end offset.
  Stream<List<int>> read(String key, {int start = 0, int? end}) =>
      _db.files.read(key, start: start, end: end);

  /// Remove the reference without erasing shared content.
  Future<void> delete(String key) => _db.files.delete(key);
}
