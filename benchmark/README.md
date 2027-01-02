# Benchmark protocol

Run flutter test --no-pub benchmark/profile_test.dart -r expanded after dependency resolution. Use the same SDK and machine, alternating the two checkouts. The workload opens a new directory, writes and reads 1,000 small keys, repeats five batches, maintains an age index, performs 100 equality queries, then closes and reopens. Batch throughput counts batches per second. Timing arrays are median, p95 and p99 microseconds. The serialization loop covers JSON only. Read and miss timings include isolate communication. Peak RSS includes the runner.

- control.jsonl comes from the reference/sqlite-preview branch at 2c16263 using the same benchmark file.
- candidate.jsonl comes from 2d32ef2 before the separate cache read fix and field encryption opt-in.
- preview.jsonl, first-engine.jsonl and buffered-replay.jsonl record earlier development runs. The last file tests read-ahead during replay in both durability modes.
- cache_test.dart isolates read amplification by looking up a 4 KiB cached item 1,000 times. Run it separately.

Use the median of three runs per mode. The previous backend used a different synchronization primitive. Even the two durable settings do not establish equivalent behavior during power loss. Do not compare buffered and durable workloads as speedups. Run release-mode tests on target hardware before making product performance claims.

## Current results

See [seven paired client runs](release/final.md) for reads, writes, latency and batch behavior after the client change. The [engine scale report](release/README.md) covers up to one million keys. Its earlier profile section records the intermediate batch-read regression. Retain both results when evaluating a change.

## Repeated overwrites

Compile with `dart compile exe benchmark/churn.dart -o build/churn`. Run `build/churn 20000 1` and `build/churn 20000 8` to compare 1 MiB and 8 MiB write buffers. Each mode replaces 10,000 keys through 20,000 batches of 100 values, flushes and reopens every 500 batches and checks the final revision of every key. The harness invokes compaction at the same thresholds as the owner.

The M3 Pro AOT sample in release/churn.jsonl measured 377 merges and 3.56 logical bytes written per payload byte at 1 MiB. At the default 8 MiB it measured 8 merges and 1.15 bytes per payload byte. Durable batch p99 went from 35.8 ms to 0.39 ms, but the longest merge went from 42 ms to 191 ms. The p99 excludes these rare stalls at the default budget. Batch timings include merge time and exclude scheduled reopens. Totals include reopens. Logical bytes count the lengths of manifests, logs and runs written during the test. Filesystem journaling and device write traffic are outside this measure. Peak RSS covers both modes in one process.

## First read during automatic compaction

Run `flutter test --no-pub -r expanded benchmark/rollover_test.dart`. Each of 15 passes writes 4,000 values with a 1 MiB buffer, times a checked point read and waits for flush. On the M3 Pro debug host the median first read measured 23.327 ms before and 0.563 ms with reads enabled during worker execution. Median elapsed time through flush was 23.465 ms and 23.174 ms respectively. Queued writes still wait for installation.

## Sorted-table lookups and Flutter API workloads

[Raw samples](release/reads.json) use microseconds. Run from the repository root after `flutter pub get`.

~~~sh
flutter test --no-pub -r expanded benchmark/workloads_test.dart
mkdir -p build
dart compile exe benchmark/point.dart -o build/point
build/point 64
build/point 4096
~~~

The Flutter debug test alternates modes across five passes. Keys are decimal strings, values are integers. The test writes individually, reads, resets, writes one batch and bulk reads. It then adds 10,000 indexed documents, compacts and checks 1,000 equality lookups. Each mode starts in a fresh directory. The first read phase precedes compaction.

For the AOT comparison, use independent checkouts at c18c55f and 9ac8fef. Copy benchmark/point.dart from the latter into the former before compiling. Build one executable per checkout. For each payload size run 12 pairs, alternating which executable starts first. The JSON identifies the baseline as prepoint and the candidate as postpoint. Each process commits a batch, compacts and checks shuffled hits, sorted hits and absent keys in that order. Batch construction, compaction and final verification are outside lookup timings. No file cache eviction is requested. Use the median per executable and size.

## Memory tables and scan filters

[Raw samples](release/algorithms.json) use microseconds except peak RSS in bytes. Run from the checkout root after dependency resolution.

~~~sh
dart compile exe benchmark/memtable.dart -o build/memtable
build/memtable ordered
build/memtable hash
flutter test --no-pub -r expanded benchmark/misses_test.dart
flutter test --no-pub -r expanded benchmark/like_test.dart
~~~

The AOT fixture at 1fec4d6 alternates modes for 12 pairs in fresh processes. The labels mempre and mempost mean ordered and hash in the same executable. Each query fixture records five pairs of initial and subsequent elapsed times in one process. Each pass commits a write before the first miss. The second timing covers 20 equality searches or four LIKE searches. Compare the equality fixture from 38cb72a against 1fec4d6 and the wildcard fixture against 448927c by copying the matching test into each baseline checkout. Absent probes favor Bloom filtering. Present values, saturated filters and frequent writes can still require scans.

Design references include [RocksDB memory table tradeoffs](https://github.com/facebook/rocksdb/wiki/MemTable), [HyperLogLog in Practice](https://research.google/pubs/hyperloglog-in-practice-algorithmic-engineering-of-a-state-of-the-art-cardinality-estimation-algorithm/) and [ArceKV on changing LSM workloads](https://www.vldb.org/pvldb/vol19/p958-liu.pdf). The estimator uses classical HyperLogLog with linear counting. The single-run engine does not implement multi-level compaction policies.

## Checksums and compaction buffers

Build with `dart compile exe benchmark/blocks.dart -o build/blocks`. Run `build/blocks 64` and `build/blocks 4096`. [Samples](release/blocks.json) use microseconds and process peak RSS in bytes. Each size has eight trials per build in alternating forward and reverse build order. Build 0 is bd74172 with the fixture copied in. Build 1 changes only checksum calculation to slicing by four. Build 2 also reuses the worker output block.

Each process uses a fresh directory and one durable commit per 1,000 keys. The timer covers key generation and commits, explicit compaction, then integrity verification separately. The input payload is shared across keys. RSS covers the entire process, including verification and the final lookup. This direct-engine test bypasses Flutter, automatic compaction scheduling and isolate messaging between the app and the database owner.

## JSON string encoding

Run `dart compile exe benchmark/strings.dart -o build/strings` then `build/strings`. [Each sample](release/strings.jsonl) contains UTF-16 length, iteration count, pass number, whether the candidate path is enabled and elapsed microseconds. Eight passes alternate call order. The timed loop includes payload conversion and copying into a one-byte-prefixed buffer. It excludes database operations. The candidate uses the previous encoder for Unicode and long strings. Tests compare the encoded bytes including control characters and unmatched surrogates.
