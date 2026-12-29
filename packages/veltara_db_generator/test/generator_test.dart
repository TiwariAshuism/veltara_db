import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db_generator/veltara_db_generator.dart';

void main() {
  test('deterministic fields', () {
    String gen(List<String> fields) => generateAdapter(
      model: 'User',
      partOf: 'user.dart',
      id: 'id',
      fields: fields,
    );
    expect(gen(['age', 'city']), gen(['city', 'age']));
    expect(gen(['age']), contains('whereAge'));
  });
}
