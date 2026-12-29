# Architecture audit before engine replacement

The reference/sqlite-preview branch at 2c16263 preserves the desktop preview. Do not use that checkout against new data. The earlier direct storage reference lost the last record after reopen and has different durability semantics. Its in-memory timings cannot establish a speed target for durable commits.

| Boundary | Dependency in the preview | Replacement and checks |
|---|---|---|
| pubspec and lock | sqlite3 and sqlite3_flutter_libs, native assets | Remove after independent tests. Only the optional SQLite source reader may depend on the library. |
| Client and owner | SQL command tuples, prepared statements, SQLite lock, PRAGMAs, WAL, DDL, BEGIN, COMMIT, rollback and VACUUM | Keep dedicated isolate, request bounds and deadlines. Replace with typed operations, exclusive file lock, sorted write buffer, framed log, sorted runs and manifest. |
| Item CRUD and expiry | items table, JSON functions, SQL window for LRU, gzip marker, batch selects | Keep namespaces, adapters, bulk methods and TTL. Track value type and expiry in the codec. Check eviction and missing versus null. |
| Documents | expression indexes, unique constraints, predicates, ordered scans, cursor, projection, aggregation, query plans and FTS5 | Replace expressions with field operations and maintained secondary entries. Defer text search. Keep typed adapter contract, validation and projections. |
| Edges and schema | edges table, cascades, schema version record and reset | Store edges and schema under reserved namespaces in the same transaction as data. |
| Files and snapshots | files table, VACUUM INTO, integrity PRAGMAs, SQLite restore | Reuse hashing, streaming, authenticated archive chunks, staging and range reads. Snapshot committed records plus live attachment references. Verify before install. |
| Metrics, importer and tests | page counts, WAL paths, SQL count verification, unknown-store and FTS tests | Derive counters from file sizes and commits. Retain importer checkpoints and manual converter contracts. Replace search fixtures with indexed queries. |
| Vault and generator | No direct database dependency | Keep authenticated encryption, OS keys and optional generation. Exercise rollback, missing key and adapter interoperability again. |

The preview serializes each isolated call through a new reply port. Single writes pay a flush per call. SQL compilation, JSON conversion, cache rescans and polling watches also cost work. Batch results must stay separate. Audit risks include transaction timeout, stale locks, unbounded result sets, orphaned files and plaintext backup staging.

## Evaluation criteria

Start with a versioned sorted run plus append log. This permits ordered iteration and a bounded write buffer. Measure read cost, log growth, replay and compaction before treating the format as stable. Reject incompatible files, verify checksums and preserve bad input. A partial final frame must never become a committed record. Test installation order under injected faults. A process kill is weaker evidence than power loss.

Use benchmark/profile_test.dart identically on the reference and candidate. Report operation percentiles and throughput separately for each commit mode. File size is not physical write traffic. Peak RSS includes the Flutter runner. VM allocations, physical I/O and frame timing need separate instrumentation.
