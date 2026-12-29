/// Emit a part for a model with a string key, toJson and fromJson.
String generateAdapter({
  required String model,
  required String partOf,
  required String id,
  List<String> fields = const [],
}) {
  final names = {id, ...fields}.toList()..sort();
  if (!RegExp(r'^[a-zA-Z0-9_]+\.dart$').hasMatch(partOf) ||
      [
        model,
        ...names,
      ].any((s) => !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(s))) {
    throw ArgumentError('Invalid identifier');
  }
  return [
    "part of '$partOf';",
    "final adapter$model = Adapter<$model>('$model', (v) => v.$id, (v) => v.toJson(), $model.fromJson);",
    "extension ${model}Filters on Query<$model> {",
    for (final n in names)
      "  Query<$model> where${n[0].toUpperCase()}${n.substring(1)}(Object? value) => where('$n', '=', value);",
    "}",
    '',
  ].join('\n');
}
