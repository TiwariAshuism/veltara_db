# Veltara DB

Veltara DB is an embedded Flutter database with an independent Dart storage engine. Use one database handle for typed records, JSON, preferences, attachments, expiring cache entries and encrypted strings. Commit changes across these stores together.

**Development preview.** Native smoke tests have run on an Android emulator, macOS, Linux ARM64 and a [Windows CI runner](https://github.com/TiwariAshuism/veltara_db/actions/runs/52584490229). iOS has a simulator build check only. The storage format and public API may change. Keep an independent backup of important data.

Use a new database name. The previous preview format is incompatible. Keep the original available for export.

## Try it locally

Point your Flutter app at this checkout and run `flutter pub get`.

~~~yaml
dependencies:
  veltara_db:
    path: ../veltara_db
~~~

Initialize Flutter before opening a database. The default location is the application support directory. Supply a private Directory as `root` to select another location.

~~~dart
import 'package:flutter/widgets.dart';
import 'package:veltara_db/veltara_db.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await Veltara.open(name: 'example');
  try {
    await db.transaction((batch) {
      batch.put(db.kv, 'theme', 'dark');
      batch.put(db.json, 'profile', {'name': 'Ada'});
    });
    final theme = await db.kv.get('theme');
    runApp(Text('Theme: $theme', textDirection: TextDirection.ltr));
  } finally {
    await db.close();
  }
}
~~~

For a long-lived app, keep the handle open while screens use it. Share the handle with worker isolates using sendable adapters. Open a database only once and close it from its owner.

## Collections and indexes

Register a key function, encoder and decoder. A real model can replace Document with its own Dart type. Use the same registered adapter when reopening.

~~~dart
final users = Adapter<Document>(
  'users', (row) => row['id'] as String, (row) => row, (row) => row,
);
final db = await Veltara.open(name: 'people', adapters: [users]);
final people = db.collection<Document>();
await people.index(['age']);
await people.put({'id': 'a', 'age': 24, 'bio': 'Flutter developer'});
final query = people.query().where('age', '>', 18);
final results = await query.find(orderBy: 'age', limit: 20);
final plan = await query.explain();
await db.close();
~~~

Use equality predicates to select a matching index. Single-field indexes also support range filters. The first range query builds a sorted directory. Writes to indexed fields invalidate it. Check the chosen strategy with `explain()`. Full-text search is deferred.

Use generated keys and page watches when the application does not supply its own ID.

~~~dart
final created = await people.insert(
  (id) => {'id': id, 'age': 31, 'bio': 'Local author'},
  prefix: 'user-',
);
final page = await people.query().watch(orderBy: 'age', limit: 20).first;
~~~

Use `query.evaluate((rows) => ...)` for a custom Dart filter, sort or aggregate. This loads all matching models into the caller. Use an indexed filter first for large collections.

## Transactions and durability

Use `transaction` for synchronous staging. Use `atomic` for asynchronous reads and writes. Inside the callback use only the supplied handle and await every operation. Other clients wait until commit or rollback. Keep transactions under 15 seconds.

~~~dart
await db.atomic((tx) async {
  final count = await tx.kv.get('count') as int? ?? 0;
  await tx.kv.put('count', count + 1);
  await tx.json.put('lastEvent', {'action': 'open'});
});
~~~

Durable mode flushes the checksummed write-ahead log before acknowledging a transaction. Set `durability: Durability.buffered` only for replaceable data. A crash can lose recent buffered writes. A request timeout can leave the commit outcome uncertain. Inspect state before retrying. Device power-loss behavior has not been verified.

## Files, cache and secrets

~~~dart
await db.files.put('invoice', file.openRead());
final header = await db.files.read('invoice', end: 4).first;
await db.cache.put('feed', ['news'], ttl: const Duration(hours: 2));
await db.vault.put('token', token);
~~~

Use `db.blobs.put` for small byte arrays and `db.blobs.putStream` with `db.blobs.read` for large objects. Use `db.media` or `db.files` for large streams. These share content-addressed files and support exclusive end offsets. Files are plaintext. Deleting a reference does not securely erase bytes. Cache entries expire on read and eviction runs on writes.

The vault encrypts strings using AES-GCM and stores keys through flutter_secure_storage. Configure platform credentials before use. The macOS default needs appropriate signing and Keychain entitlements. To use the login keychain for both the vault and encrypted adapter fields, pass `useMacOsLoginKeychain: true` to `Veltara.open` on macOS only. The per-vault option `db.vault.useMacOsLoginKeychain()` applies only to that vault instance. Use the same choice on every open. Set `Adapter.encrypted` for selected JSON fields. Unselected fields, IDs and attachments are plaintext. Vault keys remain device-local and are excluded from snapshots. Rotation and key cleanup require further testing.

## Backup and diagnostics

Call `await db.saveSnapshot(directory, encryptionKey: key)` with a fresh private directory and a securely stored 32-byte Uint8List. Omit the key only for plaintext snapshots. Snapshot creation stages plaintext in the parent directory. Restore into a new name with `await restoreSnapshot(directory, root: root, name: 'restored', encryptionKey: key)`. Verify with `db.verifyIntegrity()`. Use `db.exportJson(file)` for a limited export of preferences, documents and collections.

Use `db.stats()`, `db.flush()` and `db.compact()` for diagnostics and maintenance. Watches poll and can coalesce changes. The package includes `doc/public-api.md`, `doc/storage-format.md` and `doc/testing.md`.

## Optional packages

The repository includes veltara_db_generator, veltara_db_migrate_sqlite and veltara_db_migrate_hive. Use local path dependencies during preview. Importers copy a stable snapshot into a separate namespace. Restore needs a writable private source directory, space for a temporary plaintext copy and memory for the unique keys. Duplicate keys fail before any batch commits. Verify results before switching application reads.

## Secure-storage upgrades

The vault supports flutter_secure_storage 10.3.4 and compatible 11.x releases. Android hosts using 11.x require API 24 or newer. If the host app used older plugin defaults, follow the [plugin migration instructions](https://pub.dev/packages/flutter_secure_storage/changelog#1100) before updating. Confirm access to existing keys on a test device. Keep a recovery path independent of the device. Android vault operations disable automatic reset on error.

## License

MIT. See the bundled `LICENSE` file.
