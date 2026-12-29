# Veltara DB import from sqlite

Pause writes during capture. Use a new private snapshot path and JSON-compatible values. Save the returned file path and digest. Call `await snapshot.restore(db)` before reading `snapshot.store(db)`. After interruption reconstruct `ImportSnapshot(file, digest)` and resume. Do not edit the snapshot. The snapshot is plaintext. Delete it after verification when no longer needed.

Use `captureTable(source, file, table: 'users', key: 'id')` with a unique non-null key. Convert binary columns explicitly for portable JSON.
