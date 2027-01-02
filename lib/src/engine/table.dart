part of 'engine.dart';

// Validate every source record, including values shadowed by newer writes.
void _scanRun(
  RandomAccessFile input,
  int generation,
  void Function(String, Uint8List, int) emit,
) {
  int count = 0;
  final reader = ReplayReader(input);
  String? last;
  while (true) {
    final offset = reader.position;
    final record = decodeFrame(reader.take);
    if (record == null) break;
    if (record.$1 != generation || record.$2.length != 1) {
      throw const FormatException('Invalid sorted run');
    }
    final key = record.$2.keys.single;
    if (key == '') {
      final footer = record.$2[key];
      if (footer == null ||
          footer.length != 8 ||
          ByteData.sublistView(footer).getUint64(0) != count) {
        throw const FormatException('Sorted run count mismatch');
      }
      if (reader.position != input.lengthSync()) {
        throw const FormatException('Trailing data');
      }
      return;
    }
    if (last != null && last.compareTo(key) >= 0) {
      throw const FormatException('Unsorted run');
    }
    if (record.$2[key] == null) {
      throw const FormatException('Unexpected tombstone');
    }
    emit(key, record.$2[key]!, offset);
    count++;
    last = key;
  }
  throw const FormatException('Missing table footer');
}

class _Table {
  final RandomAccessFile input;
  late final bool _smallFrames;
  final offsets = <String, int>{};
  _Table(File file, int generation) : input = file.openSync() {
    try {
      _scanRun(input, generation, (key, _, offset) {
        offsets[key] = offset;
      });
      _smallFrames = input.lengthSync() <= 256 * offsets.length;
    } catch (_) {
      input.closeSync();
      rethrow;
    }
  }
  // Fetch a small frame in one read on scattered seeks. Nearby seeks
  // use the larger window. The decoder reads any remainder on demand.
  late final _window = ReplayReader(input, blockSize: 16384);
  int _previous = -16384;
  Uint8List? read(String key) {
    final offset = offsets[key];
    if (offset == null) return null;
    final near = (offset - _previous).abs() < 16384;
    _previous = offset;
    if (!_window.seekBuffered(offset)) {
      input.setPositionSync(offset);
      _window.reset(offset, prefetch: !near && _smallFrames ? 256 : 0);
      if (!near && !_smallFrames) return readFrame(input)!.$2[key]!;
    }
    return decodeFrame(_window.take)!.$2[key]!;
  }

  void close() => input.closeSync();
}

// Both inputs iterate in key order. A frozen map retains insertion order.
Iterable<String> _mergeKeys(
  Iterable<String> base,
  Iterable<MapEntry<String, Uint8List?>> updates,
) sync* {
  final old = base.iterator;
  var more = old.moveNext();
  for (final entry in updates) {
    while (more && old.current.compareTo(entry.key) < 0) {
      yield old.current;
      more = old.moveNext();
    }
    if (more && old.current == entry.key) more = old.moveNext();
    if (entry.value != null) yield entry.key;
  }
  while (more) {
    yield old.current;
    more = old.moveNext();
  }
}

Future<void> _build(
  String log,
  String? base,
  String next,
  int previous,
  int sequence,
  List<String> keys,
  List<Uint8List?> values,
) => Isolate.run(() {
  _verifyLog(log, previous, sequence);
  final output = File(next).openSync(mode: FileMode.write);
  try {
    final block = Uint8List(256 * 1024);
    var used = 0;
    void drain() {
      if (used > 0) output.writeFromSync(block, 0, used);
      used = 0;
    }

    var count = 0;
    void append(String key, Uint8List? value) {
      if (value == null) return;
      // Reserve the worst-case UTF-8 key size before encoding.
      if (block.length - used < 36 + key.length * 3 + value.length) drain();
      final record = frame(
        sequence,
        {key: value},
        scratch: block,
        offset: used,
      );
      if (record.length > block.length) {
        output.writeFromSync(record);
      } else {
        used += record.length;
      }
      count++;
    }

    var cursor = 0;
    void advance() {
      append(keys[cursor], values[cursor]);
      cursor++;
    }

    if (base != null) {
      final source = File(base).openSync();
      try {
        _scanRun(source, previous, (key, value, _) {
          while (cursor < keys.length && keys[cursor].compareTo(key) < 0) {
            advance();
          }
          if (cursor < keys.length && keys[cursor] == key) {
            advance();
          } else {
            append(key, value);
          }
        });
      } finally {
        source.closeSync();
      }
    }
    while (cursor < keys.length) {
      advance();
    }
    drain();
    final footer = Uint8List(8);
    ByteData.sublistView(footer).setUint64(0, count);
    output.writeFromSync(frame(sequence, {'': footer}));
    output.flushSync();
  } finally {
    output.closeSync();
  }
});
