import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';
import 'user.dart';

void main() {
  test('generated configuration validates and watches typed fields', () async {
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() => root.deleteSync(recursive: true));
    final db = await Veltara.open(
      name: 'models',
      root: root,
      adapters: [
        createUserAdapter(
          rules: {'age': const FieldRule(required: true, min: 0)},
          visibleTo: {
            'age': {'staff'},
          },
        ),
      ],
    );
    addTearDown(db.close);
    final users = db.collection<User>();
    await expectLater(users.put(const User('bad', -1)), throwsArgumentError);
    await users.put(const User('alice', 23));
    expect(await users.watchAge('alice').first, 23);
    expect(await users.watchAge('unknown').first, isNull);
    expect(await users.visible('alice', {}), {'id': 'alice'});
    expect((await users.query().whereId('alice').find()).single.age, 23);
  });

  test('generated and manual adapter share the same records', () async {
    final dir = await Directory.systemTemp.createTemp();
    final manual = Adapter<User>(
      'User',
      (v) => v.id,
      (v) => v.toJson(),
      User.fromJson,
    );
    var db = await Veltara.open(
      name: 'app',
      root: dir,
      adapters: [adapterUser],
    );
    try {
      await db.collection<User>().put(const User('a', 3));
      await db.close();
      db = await Veltara.open(name: 'app', root: dir, adapters: [manual]);
      expect((await db.collection<User>().get('a'))?.age, 3);
      await db.collection<User>().put(const User('b', 7));
      await db.close();
      db = await Veltara.open(name: 'app', root: dir, adapters: [adapterUser]);
      expect(
        (await db.collection<User>().query().whereAge(7).find()).single.id,
        'b',
      );
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
