# Veltara DB generator

Call `generateAdapter(model: 'User', partOf: 'user.dart', id: 'id', fields: ['age'])` from a Dart build script. Write the result to `user.g.dart`. In user.dart import veltara_db and declare `part 'user.g.dart';`. Supply a String id, toJson and User.fromJson. Register adapterUser when opening the database.

Supply `fieldTypes: {'age': 'int', 'name': 'String?'}` for scalar fields with matching model getters. This emits typed predicates and field watchers such as `users.watchAge('a')`. Dates and custom values need a JSON conversion in the model. Use `createUserAdapter(rules: {'age': const FieldRule(min: 0)})` for validation. The factory also accepts ignored fields, encrypted fields, display roles and a model validator. Register one configured adapter per model. Encrypted fields remain unavailable to predicates.
