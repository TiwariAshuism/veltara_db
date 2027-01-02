# Veltara DB

Veltara DB is an embedded Flutter database with an independent Dart storage engine. Use one database handle for typed records, JSON, preferences, attachments, expiring cache entries and encrypted strings. Commit changes across these stores together.

**Development preview.** Native smoke tests have run on an Android emulator, macOS, Linux ARM64 and a [Windows CI runner](https://github.com/TiwariAshuism/veltara_db/actions/runs/52678406299). iOS has a simulator build check only. The storage format and public API may change. Keep an independent backup of important data.

Use a new database name. The previous preview format is incompatible. Keep the original available for export.

[Quick start](#try-it-locally) · [Collections](#collections-and-indexes) · [Architecture](#architecture) · [Performance](#performance)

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

## Architecture

Veltara uses a log-structured merge tree with one mutable memory table and one immutable sorted file per active generation. A dedicated Dart isolate owns each open database. SQLite and Hive are optional import sources.

### High-level architecture

~~~text
Flutter app and client isolates
  │  Stores, typed adapters, queries and change streams
  ▼
Database isolate
  ├── Transaction view and query planner
  ├── Secondary indexes, range lookups and cache expiry
  └── Storage engine
        ├── Memory table and write-ahead log (WAL)
        ├── Sorted table (SST) and exact key offsets
        └── Manifest identifying the active generation
                ▲
        Compaction worker builds the next sorted table
~~~

### Data flow

| Operation | How it works |
|---|---|
| Write | Stage records and index updates together. Append a checksummed transaction to the WAL, flush in durable mode, then update memory and notify watchers. |
| Read | Check staged changes and the memory table first. A deletion marker hides an older value. An exact offset lookup rules out missing keys without reading the sorted file. |
| Query | Use a matching equality or compound index, an eligible range lookup or a scan. Inspect the plan with `await query.explain()`. |
| Compact | A worker merges committed updates with the previous sorted table. The owner validates the new table and replaces the manifest. Eligible reads can continue during the build. Writes wait. |
| Reopen | Validate the sorted file, rebuild offsets and replay the WAL. Preserve a copy before trimming a recoverable incomplete tail. Invalid checksums stop recovery. |

The offset map uses memory proportional to the number of keys. It resolves primary key misses exactly. Large databases also pay for the full sorted-table scan at open and for rewriting live records during compaction.

### Choosing a memory table

The default `MemTableMode.ordered` keeps keys sorted for scans. For workloads dominated by individual key lookups, try `Veltara.open(name: 'events', memTable: MemTableMode.hash)`. Hash mode sorts keys on the first scan or compaction and reuses that order until new keys arrive. Both modes use the same files and recovery rules.

### Filtering and counting

For an unindexed string equality search, one complete scan can populate a 16 KiB Bloom filter. The owner remembers one field and collection at a time. A definite miss skips the next scan. A possible hit still checks the records. Writes invalidate the filter and staged changes bypass it. Short pages never publish incomplete filters. Use a secondary index for frequent positive searches.

Use `await people.query().approximateDistinct('city')` for a single-pass estimate of distinct non-null scalar values. HyperLogLog uses 4,096 one-byte registers per estimate. It still visits matching rows. Use `aggregate('count', 'city')` to count non-null occurrences exactly, including duplicates. Estimates are unsuitable for enforcing uniqueness or validating migrations.

## Performance

### String serialization

Standalone ASCII string values up to 128 characters use a direct JSON-to-UTF-8 encoder. The on-disk bytes stay compatible. Longer strings, Unicode and nested objects keep the general encoder.

In eight alternating Dart AOT passes on an Apple M3 Pro, encoding and copying 50,000 three-character strings took a median 4.15 ms versus 7.34 ms previously. For 72-character strings containing quotes and newlines it took 20.73 ms versus 50.16 ms. The Unicode control workloads changed by less than 1%. These timings exclude database I/O and isolate messaging.

### Durable writes and compaction

The engine computes the same on-disk CRC32 four bytes at a time for larger records. Each compaction worker reuses a 256 KiB output buffer and writes oversized records separately. No database conversion is required for this change.

Median elapsed milliseconds across eight Dart AOT trials per build on an Apple M3 Pro. Each batch contains 1,000 keys. Values in each cell show the baseline at `bd74172`, the checksum change alone and the combined changes, in that order.

| Direct engine workload | Write | Compact | Verify |
|---|---:|---:|---:|
| 100,000 × 64 B | 100.5 → 83.9 → 84.3 | 216.8 → 177.8 → 173.9 | 61.4 → 49.3 → 49.9 |
| 10,000 × 4 KiB | 157.2 → 71.5 → 71.8 | 466.1 → 211.4 → 200.7 | 148.7 → 63.7 → 63.6 |

Median process peak memory changed from 89.2 to 79.2 MiB for small records and from 82.5 to 85.0 MiB for larger records. The benchmark shares input payloads and measures a fresh store. Repeated merges can still stall writes.

### Workload tradeoffs

Median elapsed time on an Apple M3 Pro. The first three rows compare memory table modes over 12 paired Dart AOT runs. The final rows compare Flutter debug queries before and after each change over five passes on 10,000 compacted documents. Query trials target absent values.

| Workload | Baseline | With change |
|---|---:|---:|
| One durable batch of 40,000 keys | Ordered 66.69 ms | Hash 30.21 ms |
| 40,000 hits and 40,000 misses | Ordered 30.46 ms | Hash 2.63 ms |
| First ordered key scan | Ordered 2.19 ms | Hash 15.04 ms |
| Initial unindexed equality miss | 10.37 ms | Bloom build 11.12 ms |
| 20 further equality misses | 199.50 ms | Bloom probes 2.13 ms |
| Four wildcard searches | 56.20 ms | Reused patterns 39.11 ms |


### Flutter API

Earlier baseline at `9ac8fef`. Median elapsed milliseconds across five runs per mode on an Apple M3 Pro, macOS, Flutter 3.47.4 and Dart 3.13.3. Each run starts with a fresh database. These Flutter debug tests include isolate communication. They are useful for comparing API calls on this machine. Profile a release build on your target device before choosing a durability policy.

| Workload | Durable (default) | Buffered |
|---|---:|---:|
| 10,000 individual writes | 440.02 ms | 359.75 ms |
| 10,000 individual reads | 393.88 ms | 396.05 ms |
| One `putAll` of 10,000 values | 8.64 ms | 8.23 ms |
| One `getAll` of 10,000 keys | 3.66 ms | 3.63 ms |
| 1,000 indexed equality queries over 10,000 rows | 42.80 ms | 42.24 ms |
| Reset a store containing 10,000 keys | 4.16 ms | 3.98 ms |

Use `putAll` and `getAll` to reduce isolate round trips. Each write batch shares a commit. Buffered writes can be lost on a crash. Reset visits keys and records deletions, so its cost grows with the database.

### Sorted-table reads

The engine skips the memory table when it is empty. On a scattered lookup in a table averaging at most 256 bytes per frame, it fetches up to 256 bytes together to avoid separate header and payload reads. Larger frames are completed on demand. Nearby reads reuse a 16 KiB window.

Median time for 10,000 direct engine lookups after compaction, across 12 alternating pairs of Dart AOT runs on the same Mac. These tests exclude Flutter and isolate messaging. File caches were not cleared.

| Lookup | Before (`c18c55f`) | After (`9ac8fef`) |
|---|---:|---:|
| Scattered, 64-byte values | 26.539 ms | 19.213 ms |
| Ordered, 64-byte values | 8.120 ms | 7.157 ms |
| Missing keys, 64-byte values | 0.767 ms | 0.413 ms |
| Scattered, 4,096-byte values | 172.983 ms | 172.399 ms |
| Ordered, 4,096-byte values | 156.893 ms | 156.912 ms |
| Missing keys, 4,096-byte values | 0.819 ms | 0.473 ms |

Scattered reads took 27.6% less time for 64-byte values. The difference was under 1% for 4 KiB values. These numbers describe the tested workloads only.

[Benchmark instructions](https://github.com/TiwariAshuism/veltara_db/tree/main/benchmark) · [Source repository](https://github.com/TiwariAshuism/veltara_db)

## Optional packages

The repository includes veltara_db_generator, veltara_db_migrate_sqlite and veltara_db_migrate_hive. Use local path dependencies during preview. Importers copy a stable snapshot into a separate namespace. Restore needs a writable private source directory, space for a temporary plaintext copy and memory for the unique keys. Duplicate keys fail before any batch commits. Verify results before switching application reads.

## Secure-storage upgrades

The vault supports flutter_secure_storage 10.3.4 and compatible 11.x releases. Android hosts using 11.x require API 24 or newer. If the host app used older plugin defaults, follow the [plugin migration instructions](https://pub.dev/packages/flutter_secure_storage/changelog#1100) before updating. Confirm access to existing keys on a test device. Keep a recovery path independent of the device. Android vault operations disable automatic reset on error.

## License

MIT. See the bundled `LICENSE` file.
