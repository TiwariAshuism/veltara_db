import 'dart:convert';

final _strings = JsonUtf8Encoder();

/// Produce the existing JSON payload without an intermediate JSON string
/// for short ASCII strings. Larger values retain the bulk UTF-8 path.
List<int> encodeJsonValue(Object? value) {
  if (value is String && value.length <= 128) {
    for (var i = 0; i < value.length; i++) {
      if (value.codeUnitAt(i) > 127) return utf8.encode(jsonEncode(value));
    }
    return _strings.convert(value);
  }
  return utf8.encode(jsonEncode(value));
}
