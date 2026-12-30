/// Emit a part for a model with a string key, toJson and fromJson.
/// Optional field types generate checked predicates and single-field watches.
String generateAdapter({
  required String model,
  required String partOf,
  required String id,
  List<String> fields = const [],
  Map<String, String> fieldTypes = const {},
}) {
  final names = {id, ...fields, ...fieldTypes.keys}.toList()..sort();
  String suffix(String name) => name[0].toUpperCase() + name.substring(1);
  if (!RegExp(r'^[a-zA-Z0-9_]+\.dart$').hasMatch(partOf) ||
      [
        model,
        ...names,
      ].any((s) => !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(s))) {
    throw ArgumentError('Invalid identifier');
  }
  if (names.map(suffix).toSet().length != names.length) {
    throw ArgumentError('Generated method name collision');
  }
  if (fieldTypes.values.any(
        (type) => !RegExp(r'^(String|bool|int|double|num)\??$').hasMatch(type),
      ) ||
      fieldTypes.containsKey(id) && fieldTypes[id] != 'String') {
    throw ArgumentError('Use scalar Dart types and a non-nullable String ID');
  }
  return [
    "part of '$partOf';",
    "final adapter$model = create${model}Adapter();",
    "Adapter<$model> create${model}Adapter({",
    "Map<String,FieldRule> rules=const {},",
    "Set<String> ignored=const {},",
    "Set<String> encrypted=const {},",
    "Map<String,Set<String>> visibleTo=const {},",
    "void Function($model)? validate,",
    "}) => Adapter<$model>('$model', (v) => v.$id, (v) => v.toJson(), $model.fromJson, rules:rules, ignored:ignored, encrypted:encrypted, visibleTo:visibleTo, validate:validate);",
    "extension ${model}Filters on Query<$model> {",
    for (final n in names)
      "  Query<$model> where${suffix(n)}(${fieldTypes[n] ?? 'Object?'} value) => where('$n', '=', value);",
    "}",
    if (fieldTypes.isNotEmpty) ...[
      "extension ${model}Watches on Collection<$model> {",
      for (final n in names.where(fieldTypes.containsKey))
        "Stream<${fieldTypes[n]!.replaceAll('?', '')}?> watch${suffix(n)}(String id) => watch(id).map((v)=>v?.$n).distinct();",
      "}",
    ],
    '',
  ].join('\n');
}
