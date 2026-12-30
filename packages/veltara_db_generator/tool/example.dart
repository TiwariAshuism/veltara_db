import 'dart:io';
import 'package:veltara_db_generator/veltara_db_generator.dart';

void main() {
  File('test/user.g.dart').writeAsStringSync(
    generateAdapter(
      model: 'User',
      partOf: 'user.dart',
      id: 'id',
      fieldTypes: {'age': 'int', 'id': 'String'},
    ),
  );
}
