import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'codec.dart';

part 'table.dart';

/// Single owner. File handles never cross isolate boundaries.
class Engine {
  final String path;
  final bool durable;
  final int bufferBytes;
  final void Function(String)? fault;
  final bool hashMemtable;
  late final Changes _buffer = hashMemtable
      ? <String, Uint8List?>{}
      : SplayTreeMap<String, Uint8List?>();
  // Point reads need no ordering. Reuse ordering across overwrites and deletes.
  List<String>? _sorted;
  List<String> get _orderedKeys =>
      _sorted ??= (_buffer.keys.toList(growable: false)..sort());
  RandomAccessFile? _lock, _log;
  _Table? _table;
  int _sequence = 0, _generation = 0, _bytes = 0;
  bool _poisoned = false;
  int get sequence => _sequence;
  int get memoryBytes => _bytes;
  int _logBytes = 0;
  bool get needsCompaction =>
      !_poisoned && (_bytes >= bufferBytes || _logBytes >= 4 * bufferBytes);
  File _file(String name) => File(p.join(path, name));

  Engine(
    this.path, {
    this.durable = true,
    this.hashMemtable = false,
    this.bufferBytes = 8 << 20,
    this.fault,
  }) {
    if (bufferBytes <= 0) throw ArgumentError.value(bufferBytes);
    final dir = Directory(path)..createSync(recursive: true);
    final manifest = _file('MANIFEST');
    if (!manifest.existsSync()) {
      final names = dir.listSync().map((e) => p.basename(e.path)).toSet();
      if (names.difference({
            'owner.lock',
            '0.wal',
            'MANIFEST.next',
          }).isNotEmpty ||
          (names.contains('0.wal') && _file('0.wal').lengthSync() != 0) ||
          (names.contains('MANIFEST.next') && !names.contains('0.wal'))) {
        throw StateError('Unknown directory or missing manifest');
      }
      if (names.contains('MANIFEST.next')) {
        final initial = frame(0, {'format-1': Uint8List(0)});
        final pending = _file('MANIFEST.next').readAsBytesSync();
        if (pending.length != initial.length ||
            initial.asMap().entries.any(
              (entry) => pending[entry.key] != entry.value,
            )) {
          throw const FormatException('Damaged bootstrap manifest');
        }
      }
    }
    try {
      _lock = _file('owner.lock').openSync(mode: FileMode.append);
      _lock!.lockSync();
      if (!manifest.existsSync()) {
        if (!_file('0.wal').existsSync()) {
          _file('0.wal').createSync(exclusive: true);
        }
        _install(0);
      }
      final handle = manifest.openSync();
      try {
        final m = readFrame(handle);
        if (m == null ||
            m.$2.length != 1 ||
            m.$2['format-1']?.isEmpty != true ||
            handle.positionSync() != handle.lengthSync()) {
          throw const FormatException('Invalid manifest');
        }
        _sequence = _generation = m.$1;
      } finally {
        handle.closeSync();
      }
      if (_generation != 0) {
        _table = _Table(_file('$_generation.sst'), _generation);
      }
      final log = _file('$_generation.wal');
      final reader = log.openSync();
      final replay = ReplayReader(reader);
      var valid = 0;
      try {
        while (true) {
          final record = decodeFrame(
            replay.take,
            allowTail: true,
            expectedSequence: _sequence + 1,
          );
          if (record == null) break;
          _apply(record.$2);
          _sequence = record.$1;
          valid = replay.position;
        }
      } finally {
        reader.closeSync();
      }
      if (valid != log.lengthSync()) {
        // Preserve the original before removing an uncommitted suffix.
        log.copySync(
          '${log.path}.${DateTime.now().microsecondsSinceEpoch}.partial',
        );
        final writer = log.openSync(mode: FileMode.append);
        try {
          writer.truncateSync(valid);
          writer.flushSync();
        } finally {
          writer.closeSync();
        }
      }
      _logBytes = valid;
      _log = log.openSync(mode: FileMode.append);
    } catch (_) {
      close();
      rethrow;
    }
  }
  void _install(int generation) {
    final next = _file('MANIFEST.next');
    next.writeAsBytesSync(
      frame(generation, {'format-1': Uint8List(0)}),
      flush: true,
    );
    fault?.call('manifest');
    next.renameSync(_file('MANIFEST').path);
  }

  Uint8List? read(String key) {
    if (_table != null && _buffer.isEmpty) return _table!.read(key);
    final value = _buffer[key];
    if (value != null || _table == null) return value;
    return _buffer.containsKey(key) ? null : _table!.read(key);
  }

  Iterable<String> get keys => _mergeKeys(
    _table?.offsets.keys ?? const [],
    hashMemtable
        ? _orderedKeys.map((key) => MapEntry(key, _buffer[key]))
        : _buffer.entries,
  );

  void _apply(Changes changes) {
    changes.forEach((key, value) {
      if (_buffer.containsKey(key)) {
        _bytes -= _buffer[key]?.length ?? 0;
      } else {
        _sorted = null;
        _bytes += 64 + key.length * 2;
      }
      _buffer[key] = value;
      _bytes += value?.length ?? 0;
    });
  }

  void commit(Changes changes) {
    if (_poisoned) throw StateError('Reopen after failed commit');
    if (changes.containsKey('')) throw ArgumentError('Reserved footer key');
    if (changes.isEmpty) return;
    // Keep the revision and flush even when a batch repeats buffered values.
    // Never perform disk lookups just to eliminate redundant writes.
    // Probe the first key to avoid a second tree traversal on insert batches.
    Changes? filtered;
    if (changes.length > 1 && _buffer.containsKey(changes.keys.first)) {
      changes.forEach((key, value) {
        if (value != null && _same(_buffer[key], value)) {
          (filtered ??= Changes.of(changes)).remove(key);
        }
      });
    }
    final delta = filtered ?? changes;
    final encoded = frame(_sequence + 1, delta);
    final log = _log!;
    final offset = log.positionSync();
    if (offset != _logBytes || log.lengthSync() != offset) {
      throw StateError('Unexpected WAL length');
    }
    try {
      fault?.call('write');
      log.writeFromSync(encoded);
      if (durable) {
        fault?.call('flush');
        log.flushSync();
      }
    } catch (_) {
      _poisoned = true;
      try {
        log.truncateSync(offset);
        log.flushSync();
      } catch (_) {
        throw StateError('Uncertain commit. Reopen and verify');
      }
      rethrow;
    }
    _logBytes += encoded.length;
    _sequence++;
    _apply(delta);
  }

  bool _building = false;
  Future<void> compact() async {
    if (_building || _poisoned) throw StateError('Compaction unavailable');
    if (_generation == _sequence) return;
    _building = true;
    final frozen = _sequence, old = _generation;
    final next = _file('$frozen.sst');
    final temp = _file('$frozen.run.tmp');
    RandomAccessFile? writer;
    _Table? table;
    try {
      flush();
      _verifyManifest();
      await _build(
        _file('$old.wal').path,
        old == 0 ? null : _file('$old.sst').path,
        temp.path,
        old,
        frozen,
        hashMemtable ? _orderedKeys : _buffer.keys.toList(growable: false),
        hashMemtable
            ? [for (final key in _orderedKeys) _buffer[key]]
            : _buffer.values.toList(growable: false),
      );
      if (_sequence != frozen || _poisoned) {
        throw StateError('Retry compaction after concurrent writes');
      }
      fault?.call('sorted');
      temp.renameSync(next.path);
      table = _Table(next, frozen);
      writer = _file('$frozen.wal').openSync(mode: FileMode.write);
      writer.flushSync();
      _install(frozen);
      final priorLog = _log, priorTable = _table;
      _log = writer;
      writer = null;
      _table = table;
      table = null;
      _generation = frozen;
      _logBytes = 0;
      _buffer.clear();
      _sorted = null;
      _bytes = 0;
      priorLog?.closeSync();
      priorTable?.close();
      fault?.call('installed');
      // Only retire generations after the atomic manifest replacement.
      for (final suffix in ['wal', if (old != 0) 'sst']) {
        try {
          _file('$old.$suffix').deleteSync();
        } on FileSystemException {
          /* Safe stale generation. */
        }
      }
    } on FormatException {
      _poisoned = true;
      rethrow;
    } finally {
      _building = false;
      writer?.closeSync();
      table?.close();
    }
  }

  void _verifyManifest() {
    final manifest = _file('MANIFEST').openSync();
    try {
      final frame = readFrame(manifest);
      if (frame == null ||
          frame.$1 != _generation ||
          frame.$2.length != 1 ||
          frame.$2['format-1']?.isEmpty != true ||
          manifest.positionSync() != manifest.lengthSync()) {
        throw const FormatException('Manifest changed');
      }
    } finally {
      manifest.closeSync();
    }
  }

  void verify() {
    _verifyManifest();
    if (_generation != 0) {
      final run = _file('$_generation.sst').openSync();
      try {
        _scanRun(run, _generation, (_, _, _) {});
      } finally {
        run.closeSync();
      }
    }
    _verifyLog(_file('$_generation.wal').path, _generation, _sequence);
  }

  void flush() => _log!.flushSync();
  void close() {
    try {
      _log?.closeSync();
    } finally {
      try {
        _table?.close();
      } finally {
        _lock?.closeSync();
      }
    }
  }
}

bool _same(Uint8List? a, Uint8List b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < b.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void _verifyLog(String path, int generation, int sequence) {
  final file = File(path).openSync();
  try {
    final reader = ReplayReader(file);
    var seq = generation;
    while (true) {
      final item = decodeFrame(reader.take);
      if (item == null) break;
      if (item.$1 != ++seq) throw const FormatException('Broken log chain');
    }
    if (seq != sequence) throw const FormatException('Unexpected log length');
  } finally {
    file.closeSync();
  }
}
