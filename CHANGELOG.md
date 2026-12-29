## 0.1.0-dev.1

- Introduce an independent Dart storage engine with versioned records, a checksummed transaction log and immutable sorted runs.
- Add typed collections, indexes, grouped writes, cross-store transactions and ordered key changes.
- Support inline and streamed data, cache eviction, a secure vault, snapshot backup and restoration.
- Provide separate generator and import packages.
- Add indexed range access, bounded ordered pages, generated IDs and custom model evaluation.
- Reject corrupt compaction sources and malformed UTF-16 keys. Read compact timestamp-free values and older timestamped records.
- Stream generation merges, add a bounded immutable read window and avoid rewriting identical buffered batch values.

This development build requires a new database directory. Keep earlier preview stores separate.
