# First-release verification matrix

A pass covers only the named scenario. The first-release gate remains open. Source behavior, data-format compatibility and performance require separate evidence.

| Capability | Owner | Evidence | Result |
|---|---|---|---|
| CRUD and bulk nulls | Store | bulk_test, engine_test, duplicate and missing cache keys and 1,000 reopened keys | Pass |
| Format, tombstones and locking | Engine | recovery_test, lock_check and Linux process probes | Pass |
| Durable log and rollback | Codec and engine | Valid interrupted frames, rejected impossible partial headers, corrupted checksums, injected flush failures, real disk exhaustion, five child process kills from log write through installed manifest, damaged live log, run and manifest | Pass for tested faults. Power loss unverified |
| Isolation and concurrent clients | Owner | rollover_test, 120 batches across four isolates and three reopens, serialized increments and rollback | Pass |
| Typed adapters | Generator | generator interoperability fixture, generated keys and rollback in access_test | Pass for tested model |
| Index creation and updates | Index manager | constraint rollback, compound index, deletes, range bounds and reopen in access_test | Pass |
| Query API | Query | query_differential_test compares 10,000 pages and counts against a seeded reference map across 100 compactions and reopens. query_contract_test compares all filter and aggregate operators before indexing, after indexing and after compaction. parity_test and access_test cover pagination, projection and local callbacks over 150 rows | Pass for named operators |
| Relationships and cascade | Collection | shared child survives until last parent removal | Pass for explicit link API |
| Validation and visibility | Adapter | defaults, ignored fields, required values, pattern and display roles | Pass for configured rules. Display filtering is not authorization |
| Reactive access | Store and Query | parity_test and access_test cover cancellation, ordered changes, watched pages past row 100 and rollback exclusion | Pass. Value snapshots can coalesce |
| Vault | Vault | Android emulator, Linux keyring and macOS login keychain round trip and rotation | Pass on listed configurations. Protected macOS keychain needs entitlements |
| Schema and reset | Client | upgrade, downgrade refusal, reset after compaction | Pass |
| Cache | Store | access_test and parity_test exercise expiry, eviction, abort, reset, reopen and read-only traffic | Pass |
| Files and blobs | Files | 500 MiB stream, range, deduplication, inline/external backup and rollback | Pass. Orphan reclamation remains manual |
| Recovery archives | Snapshots | encrypted round trip, damaged shared attachment rejected before backup installation, wrong key rejected, restore only to a fresh target | Pass for tested cases |
| Migration | ImportSnapshot | SQLite table, explicit binary conversion, Hive box, duplicate keys, failed capture, source replacement during restore, resume after reopen | Pass. Source-specific conversion is application code |
| Package integration | check_hosted.dart | Fresh cache and six extension tests using local hosted archives without overrides | Pass on macOS. Public registry unverified |
| Release builds | Flutter host | Android emulator, Linux ARM64 and macOS ran native checks. iOS simulator build only | Windows hosted runner passed native and credential tests in run 52674037923. iOS runtime unverified |

## Compatibility boundary

Use a fresh store and a registered adapter. API-level equivalence here covers the tested operations. The earlier file format, annotations, generated source, storage internals and automatic schema inference are outside the redesigned API. Schema upgrades are explicit. Relationship edges use application-defined relation names. Role projections are display helpers. Typed callbacks execute locally on all matched rows, so budget for the decoded result size. The native integration probes exercise only a subset of the host suite.

## Open gates

- Verify iOS runtime behavior and production signing. Check power interruption and filesystem ordering on actual devices.
- The scale fixture measures two generations up to one million keys. Query page storage is bounded by offset plus limit, and expiry and eviction use ordered trees. Measure sustained write amplification, stalls and memory on target hardware before deployment.
- Local callback evaluation, optional generation and prefixed keys have dedicated fixtures. Arbitrary model and callback equivalence remains unproven. API, storage and annotation compatibility are not implied. The explicit adapter API replaces build-time annotations. Encrypted adapter fields passed mock-key tests and native atomic write, compaction and reopen checks on the Android emulator and macOS login keychain. Verify production signing and protected keychain access.
- Repeat the clean consumer checks against the public core before publishing extensions.

Full-text search, vector search, time-series storage, remote synchronization and persistent queues are deferred.
