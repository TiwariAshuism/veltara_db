# Runtime architecture

One background isolate owns each database directory. A process lock prevents a second writer. Callers send an operation and arguments with a reply port. A synchronous batch or an asynchronous transaction stages changes in a private map over the committed view. Reads inside the transaction see staged writes. Other clients wait. A timeout can leave the caller unsure of the outcome.

The engine appends a checksummed transaction and commit marker to a log before updating the sorted buffer. Durable mode flushes first. A read checks that buffer before reading a sorted file by offset. Equality indexes persist posting lists in the same commit. A compound index is eligible when all its fields have equality conditions. Range predicates binary search a lazily sorted single-field directory. The owner keeps one directory and discards it on index changes. Staged writes fall back to scans. Ordered pages retain at most offset plus limit rows. Cache eviction uses separate expiry and recency trees, rebuilt lazily after rollback.

An isolate merges the prior immutable run with a frozen write set. During automatic merges, point reads and queries use the current generation until installation. A queued write, transaction or maintenance request waits for the merge and prevents later reads overtaking it. Installation and explicit compaction still block the owner. A full merge discards tombstones only when it replaces all older records. This is a single-run LSM design. It trades simple recovery for higher rewrite cost on large stores.

See [format](storage-format.md), [invariants](invariants.md) and [module ownership](module-map.md).
