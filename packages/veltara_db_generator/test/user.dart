import 'package:veltara_db/veltara_db.dart';
part 'user.g.dart';

class User {
  final String id;
  final int age;
  const User(this.id, this.age);
  factory User.fromJson(Document row) =>
      User(row['id'] as String, row['age'] as int);
  Document toJson() => {'id': id, 'age': age};
}
