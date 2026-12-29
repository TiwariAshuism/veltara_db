# Storage performance review

The baseline is 47d20b4. The candidate is abc9919. Tests ran on an Apple M3 Pro, macOS 27.3.1, Flutter 3.47.4 and Dart 3.13.3. Compare each row within its own workload and durability mode. Figures describe this machine. Small differences may be run-to-run noise. There is no statistical significance claim.

## Flutter debug, 1,000 keys

Five paired runs per mode, alternating checkout order. Values are medians. One batch is 1,000 keys. The fixture repeats identical batches five times, so it favors duplicate suppression. Disk measures retained file lengths after reopen. RSS includes Flutter. Query throughput covers a single equality predicate on an indexed integer.

### Durable

| Metric | Baseline | Candidate | Change |
|---|---:|---:|---:|
| Writes/s | 11,358 | 12,196 | +7.4% |
| Reads/s | 14,728 | 16,124 | +9.5% |
| Indexed writes/s | 12,486 | 13,160 | +5.4% |
| Equality queries/s | 11,041 | 11,302 | +2.4% |
| Batch writes/s | 299 | 378 | +26.4% |
| Batch reads/s | 262 | 322 | +22.9% |
| Reopen ms | 9.831 | 8.431 | -14.2% |
| Retained bytes | 419,434 | 167,518 | -60.1% |
| Peak MiB | 176.422 | 165.203 | -6.4% |

### Buffered

| Metric | Baseline | Candidate | Change |
|---|---:|---:|---:|
| Writes/s | 20,692 | 21,224 | +2.6% |
| Reads/s | 17,942 | 19,253 | +7.3% |
| Indexed writes/s | 16,028 | 17,096 | +6.7% |
| Equality queries/s | 16,453 | 17,337 | +5.4% |
| Batch writes/s | 865 | 1,143 | +32.1% |
| Batch reads/s | 1,631 | 1,550 | -5.0% |
| Reopen ms | 5.516 | 3.621 | -34.4% |
| Retained bytes | 419,434 | 167,518 | -60.1% |
| Peak MiB | 181.688 | 175.516 | -3.4% |

## Direct Dart AOT engine, durable batches

Three runs per size and checkout using the same scale harness. Each size ran as a separate process. These are separate baseline and candidate series. This workload deliberately accumulates the full set before compaction. A real owner schedules automatic compaction according to its budget. Reopen includes full validation of a compacted file. Reads traverse all keys in numeric order and check each value. Merge rewrites a generation with one deletion and one insertion. Peak memory includes both generations and verification.

| Metric | Baseline | Candidate | Change |
|---|---:|---:|---:|
| 10,000 batched writes ms | 9 | 9 | +0.0% |
| 10,000 compaction ms | 53 | 15 | -71.7% |
| 10,000 reopen ms | 21 | 4 | -81.0% |
| 10,000 reads ms | 22 | 5 | -77.3% |
| 10,000 merge ms | 100 | 16 | -84.0% |
| 10,000 verify ms | 21 | 4 | -81.0% |
| 10,000 peak MiB | 58.812 | 54.562 | -7.2% |
| 10,000 disk bytes | 487,869 | 487,869 | +0.0% |
| 100,000 batched writes ms | 82 | 83 | +1.2% |
| 100,000 compaction ms | 539 | 163 | -69.8% |
| 100,000 reopen ms | 230 | 49 | -78.7% |
| 100,000 reads ms | 230 | 52 | -77.4% |
| 100,000 merge ms | 994 | 168 | -83.1% |
| 100,000 verify ms | 234 | 41 | -82.5% |
| 100,000 peak MiB | 89.688 | 82.375 | -8.2% |
| 100,000 disk bytes | 5,077,869 | 5,077,869 | +0.0% |
| 1,000,000 batched writes ms | 848 | 850 | +0.2% |
| 1,000,000 compaction ms | 7,557 | 1,711 | -77.4% |
| 1,000,000 reopen ms | 2,376 | 555 | -76.6% |
| 1,000,000 reads ms | 2,429 | 597 | -75.4% |
| 1,000,000 merge ms | 10,732 | 1,734 | -83.8% |
| 1,000,000 verify ms | 2,443 | 428 | -82.5% |
| 1,000,000 peak MiB | 424.391 | 354.844 | -16.4% |
| 1,000,000 disk bytes | 52,777,869 | 52,777,869 | +0.0% |

## Flutter debug, 10,000 indexed rows

Three buffered runs per checkout, medians of total elapsed milliseconds for each phase. The first range includes directory construction. The query directory is rebuilt after indexed mutations. These access samples were taken during the engine tuning phase at 18da212, before the reply scheduling change. The final scale benchmark uses the same engine.

| Metric | Baseline | Candidate | Change |
|---|---:|---:|---:|
| First range | 26.582 | 24.643 | -7.3% |
| 50 warm ranges | 404.208 | 11.657 | -97.1% |
| 10 descending top-ten pages | 174.131 | 155.436 | -10.7% |
| 500 cache inserts | 1,483.577 | 43.924 | -97.0% |

The single-run design still rewrites the live table during compaction. The offset map grows with the number of keys. The owner queues new requests during installation. The smaller repeated-write log does not establish reduced physical write traffic for arbitrary data.

Reproduce with the commands in doc/testing.md. Copy benchmark/scale.dart and benchmark/access_test.dart into the baseline checkout before running. The adjacent JSON files retain samples, including profile latency arrays in p50, p95 and p99 order.
