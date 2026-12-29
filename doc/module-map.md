# Module map

| Task | Start here |
|---|---|
| Open, share or close a handle | lib/veltara_db.dart and src/owner.dart |
| Change a frame or replay policy | src/engine/codec.dart and engine.dart |
| Merge a sorted run | src/engine/table.dart |
| Change record types, TTL or cache budgets | src/records.dart and src/cache.dart |
| Add a query operator or field rule | src/query.dart and src/indexes.dart |
| Investigate event ordering | src/changes.dart and src/owner.dart |
| Stream attachments or rotate secrets | src/files.dart or src/vault.dart |
| Restore or verify a snapshot | src/backup.dart and src/import.dart |

Paths starting with src are relative to lib. The generator and source readers live under packages in the source checkout. They are separate packages.
