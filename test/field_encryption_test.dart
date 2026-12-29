import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veltara_db/veltara_db.dart';

void main() {
  test(
    'encrypted field round trip, role filtering and no plaintext in journal',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync();
      final model = Adapter<Document>(
        'account',
        (d) => d['id'],
        (d) => d,
        (d) => d,
        encrypted: {'private'},
        visibleTo: {
          'private': {'owner'},
        },
      );
      final db = await Veltara.open(
        name: 'example',
        root: dir,
        adapters: [model],
      );
      try {
        const secret = 'sensitive-marker-897b';
        await db.atomic(
          (tx) => tx.collection<Document>().put({'id': 'u', 'private': secret}),
        );
        final c = db.collection<Document>();
        expect((await c.visible('u', {}))!.containsKey('private'), false);
        expect((await c.get('u'))!['private'], secret);
        expect((await c.query().find()).single['private'], secret);
        expect(() => c.index(['private']), throwsArgumentError);
        expect(
          () => c.query().where('private', '=', secret),
          throwsArgumentError,
        );
        final wal = File('${db.directory}/0.wal');
        expect(
          utf8.decode(wal.readAsBytesSync(), allowMalformed: true),
          isNot(contains(secret)),
        );
        await db.compact();
        expect((await c.visible('u', {'owner'}))!['private'], secret);
      } finally {
        await db.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
