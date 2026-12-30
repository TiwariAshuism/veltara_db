part of '../veltara_db.dart';

enum _Cmd {
  put,
  remove,
  get,
  scan,
  count,
  createIndex,
  query,
  reset,
  stats,
  export,
  verify,
}

String _key(String ns, String key) {
  if (ns.contains('\x00')) throw ArgumentError('Invalid namespace');
  return '$ns\x00$key';
}

class _Value {
  final Uint8List bytes;
  _Value(this.bytes);
  static Uint8List encode(
    Object? value, {
    int expires = 0,
    int touched = 0,
    bool compressed = false,
  }) {
    final payload = value is Uint8List ? value : utf8.encode(jsonEncode(value));
    if (expires == 0 && touched == 0) {
      return Uint8List(payload.length + 1)
        ..[0] = compressed
            ? 5
            : value is Uint8List
            ? 4
            : 3
        ..setAll(1, payload);
    }
    final result = Uint8List(17 + payload.length);
    ByteData.sublistView(result)
      ..setUint8(
        0,
        compressed
            ? 2
            : value is Uint8List
            ? 1
            : 0,
      )
      ..setInt64(1, expires)
      ..setInt64(9, touched);
    result.setAll(17, payload);
    return result;
  }

  int get expires =>
      bytes.first >= 3 ? 0 : ByteData.sublistView(bytes).getInt64(1);
  int get touched =>
      bytes.first >= 3 ? 0 : ByteData.sublistView(bytes).getInt64(9);
  bool expired(int now) => expires != 0 && expires <= now;
  dynamic decode() {
    final data = Uint8List.sublistView(bytes, bytes.first >= 3 ? 1 : 17);
    return switch (bytes.first) {
      0 || 3 => jsonDecode(utf8.decode(data)),
      1 || 4 => data,
      2 || 5 => Uint8List.fromList(gzip.decode(data)),
      _ => throw const FormatException('Unknown record type'),
    };
  }
}

/// A transaction's write set shadows committed state, including tombstones.
class _View {
  final Engine engine;
  final changes = <String, Uint8List?>{};
  final Map<String, int>? recent;
  final _touches = <String, int>{};
  final _RangeDirectory? ranges;
  final _CacheIndex? cache;
  final _StringBloom? bloom;
  _View(this.engine, [this.recent, this.ranges, this.cache, this.bloom]);
  Uint8List? read(String key) =>
      changes.containsKey(key) ? changes[key] : engine.read(key);
  Iterable<String> keys(String ns) sync* {
    final prefix = _key(ns, '');
    for (final key in engine.keys) {
      if (key.startsWith(prefix) &&
          (!changes.containsKey(key) || changes[key] != null)) {
        yield key.substring(prefix.length);
      }
    }
    for (final entry in changes.entries) {
      if (entry.value != null &&
          entry.key.startsWith(prefix) &&
          engine.read(entry.key) == null) {
        yield entry.key.substring(prefix.length);
      }
    }
  }

  dynamic value(String ns, String key) {
    final data = read(_key(ns, key));
    return data == null ? null : _Value(data).decode();
  }

  void commit() {
    engine.commit(changes);
    if (ranges?._namespace != null &&
        changes.keys.any((k) => k.startsWith('idx:'))) {
      ranges!.clear();
    }
    if (recent != null && (recent!.isNotEmpty || _touches.isNotEmpty)) {
      for (final key in changes.keys) {
        if (key.startsWith('cache\x00')) recent!.remove(key);
      }
      recent!.addAll(_touches);
    }
  }

  _Rows run(_Op op) {
    final (cmd, args) = op;
    final ns = args.isEmpty ? '' : args[0] as String;
    late final now = DateTime.now().microsecondsSinceEpoch;
    switch (cmd) {
      case _Cmd.put:
      case _Cmd.remove:
        final key = args[1] as String;
        final raw = cmd == _Cmd.put ? args[2] as Uint8List : null;
        if (ns.startsWith('c:')) updateIndexes(ns, key, raw);
        final id = _key(ns, key);
        changes[id] = raw;
        if (ns == 'cache') {
          _touches.remove(id);
          cache!.update(this, id, raw, raw == null ? 0 : args[3] as int, now);
        }
        return [];
      case _Cmd.get:
        final result = <String, Object?>{};
        for (final k in args[1] as List<String>) {
          final key = _key(ns, k);
          final raw = read(key);
          if (raw == null) continue;
          final record = _Value(raw);
          if (record.expired(now)) continue;
          if (ns == 'cache') {
            _touches[key] = now;
            cache!.touch(key, record, now);
          }
          result[k] = record.decode();
        }
        return [result];
      case _Cmd.count:
        return [
          {'count': keys(ns).length},
        ];
      case _Cmd.scan:
        return [
          for (final k in keys(ns)) {'k': k, 'v': value(ns, k)},
        ];
      case _Cmd.createIndex:
        addIndex(ns, args[1] as Document);
        return [];
      case _Cmd.query:
        return query(ns, args[1] as Document);
      case _Cmd.reset:
        _touches.clear();
        cache?.clear();
        for (final key in {...engine.keys, ...changes.keys}) {
          changes[key] = null;
        }
        return [];
      case _Cmd.stats:
        var count = 0, size = 0, fileBytes = 0, indexBytes = 0;
        for (final key in engine.keys) {
          final raw = read(key);
          if (raw == null) continue;
          if (key.startsWith('idx:')) {
            indexBytes += raw.length;
            continue;
          }
          if (key.startsWith('files\x00')) {
            final entry = _Value(raw).decode();
            fileBytes += entry is Uint8List
                ? entry.length
                : entry['size'] as int;
          }
          count++;
          size += raw.length;
        }
        return [
          {
            'records': count,
            'payloadBytes': size,
            'fileBytes': fileBytes,
            'indexBytes': indexBytes,
            'bufferBytes': engine.memoryBytes,
            'sequence': engine.sequence,
            'processRss': ProcessInfo.currentRss,
          },
        ];
      case _Cmd.export:
        final rows = <_Row>[];
        for (final key in engine.keys) {
          final i = key.indexOf('\x00');
          final name = key.substring(0, i);
          if (name == 'kv' || name == 'json' || name.startsWith('c:')) {
            rows.add({
              'ns': name,
              'k': key.substring(i + 1),
              'v': _Value(read(key)!).decode(),
            });
          }
        }
        return rows;
      case _Cmd.verify:
        engine.verify();
        return [];
    }
  }
}
