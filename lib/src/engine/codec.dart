import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef Changes = Map<String, Uint8List?>;

const _magic = 0x564c5401; // VLT, format 1
const _commit = 0x434d4954;
const maxFrame = 64 * 1024 * 1024;

final _table = Uint32List.fromList(
  List.generate(256, (i) {
    var n = i;
    for (var bit = 0; bit < 8; bit++) {
      n = (n >> 1) ^ ((n & 1) == 0 ? 0 : 0xedb88320);
    }
    return n;
  }),
);

// Each table advances a byte's contribution by another eight bits.
Uint32List _advance(Uint32List previous) =>
    Uint32List.fromList([for (final n in previous) (n >> 8) ^ _table[n & 255]]);
final _one = _advance(_table);
final _two = _advance(_one);
final _three = _advance(_two);

int checksum(Uint8List bytes) {
  var crc = 0xffffffff;
  var i = 0;
  if (bytes.length >= 64) {
    final data = ByteData.sublistView(bytes);
    for (; i + 4 <= bytes.length; i += 4) {
      final n = crc ^ data.getUint32(i, Endian.little);
      crc =
          _three[n & 255] ^
          _two[(n >> 8) & 255] ^
          _one[(n >> 16) & 255] ^
          _table[n >> 24];
    }
  }
  for (; i < bytes.length; i++) {
    crc = (crc >> 8) ^ _table[(crc ^ bytes[i]) & 255];
  }
  return crc ^ 0xffffffff;
}

/// Header checksum protects the length before allocation. A missing trailer
/// marks an incomplete tail only in the active log.
Uint8List frame(
  int sequence,
  Changes changes, {
  Uint8List? scratch,
  int offset = 0,
}) {
  final entries = <(List<int>, Uint8List?)>[];
  var size = 0;
  changes.forEach((key, value) {
    // Dart's UTF-8 encoder substitutes U+FFFD for unmatched surrogates.
    // Reject those keys instead of aliasing a different record after replay.
    for (var i = 0; i < key.length; i++) {
      final unit = key.codeUnitAt(i);
      if (unit < 0xd800 || unit > 0xdfff) continue;
      if (unit > 0xdbff ||
          ++i == key.length ||
          key.codeUnitAt(i) < 0xdc00 ||
          key.codeUnitAt(i) > 0xdfff) {
        throw ArgumentError('Unpaired surrogate in key');
      }
    }
    final bytes = utf8.encode(key);
    size += 8 + bytes.length + (value?.length ?? 0);
    if (size > maxFrame) throw ArgumentError('Transaction exceeds 64 MiB');
    entries.add((bytes, value));
  });
  final length = size + 28;
  final bytes = scratch != null && scratch.length - offset >= length
      ? Uint8List.sublistView(scratch, offset, offset + length)
      : Uint8List(length);
  final view = ByteData.sublistView(bytes);
  view.setUint32(0, _magic);
  view.setUint32(4, size);
  view.setUint64(8, sequence);
  view.setUint32(16, checksum(Uint8List.sublistView(bytes, 0, 16)));
  var pos = 20;
  for (final (key, value) in entries) {
    view.setUint32(pos, key.length);
    view.setInt32(pos + 4, value?.length ?? -1);
    pos += 8;
    bytes.setAll(pos, key);
    pos += key.length;
    if (value != null) {
      bytes.setAll(pos, value);
      pos += value.length;
    }
  }
  view.setUint32(pos, checksum(Uint8List.sublistView(bytes, 20, pos)));
  view.setUint32(pos + 4, _commit);
  return bytes;
}

(int, Changes)? readFrame(RandomAccessFile input, {bool allowTail = false}) {
  return decodeFrame(input.readSync, allowTail: allowTail);
}

/// Amortize small sequential reads during replay without reading an
/// unbounded log into memory. Only large individual frames span chunks.
class ReplayReader {
  final RandomAccessFile file;
  final int blockSize;
  ReplayReader(this.file, {this.blockSize = 256 * 1024});
  bool seekBuffered(int offset) {
    final cursor = _cursor + offset - position;
    if (cursor < 0 || cursor >= _chunk.length) return false;
    _cursor = cursor;
    position = offset;
    return true;
  }

  void reset(int offset, {int prefetch = 0}) {
    _chunk = prefetch == 0 ? Uint8List(0) : file.readSync(prefetch);
    _cursor = 0;
    position = offset;
  }

  int position = 0;
  int _cursor = 0;
  Uint8List _chunk = Uint8List(0);
  Uint8List take(int size) {
    if (_cursor == _chunk.length) {
      _chunk = file.readSync(blockSize);
      _cursor = 0;
    }
    final available = _chunk.length - _cursor;
    if (size <= available) {
      final start = _cursor;
      _cursor += size;
      position += size;
      return Uint8List.sublistView(_chunk, start, _cursor);
    }
    final rest = file.readSync(size - available);
    final bytes = Uint8List(available + rest.length);
    bytes.setRange(0, available, _chunk, _cursor);
    bytes.setAll(available, rest);
    reset(position + bytes.length);
    return bytes;
  }
}

(int, Changes)? decodeFrame(
  Uint8List Function(int) take, {
  bool allowTail = false,
  int? expectedSequence,
}) {
  final header = take(20);
  if (header.isEmpty) return null;
  if (header.length < 20) {
    if (!allowTail) throw const FormatException('Incomplete header');
    // Only truncate a prefix that could belong to the next commit.
    final prefix = Uint8List(20)..setAll(0, header);
    final fields = ByteData.sublistView(prefix);
    if (fields.getUint32(4) > maxFrame) {
      throw const FormatException('Invalid partial frame size');
    }
    fields.setUint32(0, _magic);
    if (expectedSequence != null) fields.setUint64(8, expectedSequence);
    fields.setUint32(16, checksum(Uint8List.sublistView(prefix, 0, 16)));
    for (var i = 0; i < header.length; i++) {
      if (prefix[i] != header[i]) {
        throw const FormatException('Invalid partial frame header');
      }
    }
    return null;
  }
  final h = ByteData.sublistView(header);
  final size = h.getUint32(4);
  if (h.getUint32(0) != _magic ||
      size > maxFrame ||
      h.getUint32(16) != checksum(Uint8List.sublistView(header, 0, 16))) {
    throw const FormatException('Unsupported or corrupt frame header');
  }
  if (expectedSequence != null && h.getUint64(8) != expectedSequence) {
    throw const FormatException('Commit gap');
  }
  final body = take(size + 8);
  if (body.length != size + 8) {
    if (allowTail) return null;
    throw const FormatException('Incomplete record');
  }
  final data = ByteData.sublistView(body);
  if (data.getUint32(size + 4) != _commit ||
      data.getUint32(size) != checksum(Uint8List.sublistView(body, 0, size))) {
    throw const FormatException('Record integrity failure');
  }
  final changes = <String, Uint8List?>{};
  var pos = 0;
  while (pos < size) {
    if (size - pos < 8) throw const FormatException('Short entry');
    final k = data.getUint32(pos), v = data.getInt32(pos + 4);
    pos += 8;
    if (v < -1 || pos + k + (v < 0 ? 0 : v) > size) {
      throw const FormatException('Invalid lengths');
    }
    final rawKey = Uint8List.sublistView(body, pos, pos + k);
    final key =
        (k >= 3 && rawKey[0] == 0xef && rawKey[1] == 0xbb && rawKey[2] == 0xbf
            ? '\ufeff'
            : '') +
        utf8.decode(rawKey);
    pos += k;
    if (changes.containsKey(key)) {
      throw const FormatException('Duplicate entry');
    }
    changes[key] = v < 0 ? null : body.sublist(pos, pos + v);
    if (v > 0) pos += v;
  }
  return (h.getUint64(8), changes);
}
