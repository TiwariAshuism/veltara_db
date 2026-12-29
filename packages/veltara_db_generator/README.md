# Veltara DB generator

Call `generateAdapter(model: 'User', partOf: 'user.dart', id: 'id', fields: ['age'])` from a Dart build script. Write the result to `user.g.dart`. In user.dart import veltara_db and declare `part 'user.g.dart';`. Supply a String id, toJson and User.fromJson. Register adapterUser when opening the database.
