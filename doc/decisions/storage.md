# Storage choice

The independent Dart engine owns persistence. It replaces the first preview backend. Explicit commits, a bounded write buffer and one immutable sorted run keep the recovery algorithm inspectable. The in-memory offset index grows with key count. A buffer budget does not cap total process memory.

Compare equivalent batches separately from individual writes. Measure reopen, memory, space, foreground stalls and rewrite traffic before adopting additional levels, sparse indexes, caching or compression defaults. Keep the source reader dependencies outside the core.
