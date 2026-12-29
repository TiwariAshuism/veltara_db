# Final client comparison

Seven paired Flutter debug runs compared 47d20b4 with a2a7171 on the same M3 Pro host, Dart 3.13.3 and Flutter 3.47.4. The checkout order alternated. No other builds were scheduled during this run. All timings include isolate messaging. Compare modes separately. Small differences may reflect measurement noise.

The profile fixture measures 1,000 keys with repeated identical batch writes. In the separate bulk fixture, each of 100 calls reads 1,000 distinct stored keys, including stored nulls, plus one repeated key and one missing key. Each cell represents the median across runs. Tail rows summarize within-run percentiles. The full samples are in final.json.

## Durable

| Measure | Baseline | Candidate | Change |
|---|---:|---:|---:|
| Write/s | 11,404 | 12,733 | +11.7% |
| Read/s | 14,725 | 16,154 | +9.7% |
| Indexed writes/s | 12,856 | 12,862 | +0.0% |
| Equality queries/s | 11,060 | 11,319 | +2.3% |
| Batch writes/s | 310 | 353 | +13.9% |
| Batch reads/s | 273 | 387 | +41.8% |
| Reopen ms | 9.779 | 7.243 | -25.9% |
| Peak MiB | 175.562 | 164.453 | -6.3% |
| Retained bytes | 419,434 | 167,518 | -60.1% |
| Bulk read p50 µs | 536 | 333 | -37.9% |
| Bulk read p95 µs | 1,838 | 1,247 | -32.2% |
| Bulk read p99 µs | 2,468 | 1,911 | -22.6% |

## Buffered

| Measure | Baseline | Candidate | Change |
|---|---:|---:|---:|
| Write/s | 20,752 | 21,970 | +5.9% |
| Read/s | 17,899 | 19,088 | +6.6% |
| Indexed writes/s | 16,114 | 17,254 | +7.1% |
| Equality queries/s | 17,138 | 17,867 | +4.3% |
| Batch writes/s | 858 | 1,121 | +30.7% |
| Batch reads/s | 1,659 | 2,277 | +37.3% |
| Reopen ms | 5.555 | 3.603 | -35.1% |
| Peak MiB | 180.516 | 171.344 | -5.1% |
| Retained bytes | 419,434 | 167,518 | -60.1% |
| Bulk read p50 µs | 545 | 320 | -41.3% |
| Bulk read p95 µs | 792 | 416 | -47.5% |
| Bulk read p99 µs | 949 | 519 | -45.3% |

The optimized client returns a single keyed result instead of an intermediate row map per key. The repeated-batch fixture exercises omission of unchanged values from the log. Results do not estimate physical write amplification for unrelated workloads. The earlier comparison in README.md includes the pre-fix batch regression and the independent engine scale results. Run each fixture with `flutter test --no-pub -r expanded` followed by `benchmark/bulk_test.dart` or `benchmark/profile_test.dart`. Copy the new bulk fixture into the baseline checkout first.
