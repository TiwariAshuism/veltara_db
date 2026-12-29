# Benchmark protocol

Run flutter test --no-pub benchmark/profile_test.dart -r expanded after dependency resolution. Use the same SDK and machine, alternating the two checkouts. The workload opens a new directory, writes and reads 1,000 small keys, repeats five batches, maintains an age index, performs 100 equality queries, then closes and reopens. Batch throughput counts batches per second. Timing arrays are median, p95 and p99 microseconds. The serialization loop covers JSON only. Read and miss timings include isolate communication. Peak RSS includes the runner.

- control.jsonl comes from the reference/sqlite-preview branch at 2c16263 using the same benchmark file.
- candidate.jsonl comes from 2d32ef2 before the separate cache read fix and field encryption opt-in.
- preview.jsonl, first-engine.jsonl and buffered-replay.jsonl record earlier development runs. The last file tests read-ahead during replay in both durability modes.
- cache_test.dart isolates read amplification by looking up a 4 KiB cached item 1,000 times. Run it separately.

Use the median of three runs per mode. The previous backend used a different synchronization primitive. Even the two durable settings do not establish equivalent behavior during power loss. Do not compare buffered and durable workloads as speedups. Run release-mode tests on target hardware before making product performance claims.

## Current results

See [seven paired client runs](release/final.md) for reads, writes, latency and batch behavior after the client change. The [engine scale report](release/README.md) covers up to one million keys. Its earlier profile section records the intermediate batch-read regression. Retain both results when evaluating a change.
