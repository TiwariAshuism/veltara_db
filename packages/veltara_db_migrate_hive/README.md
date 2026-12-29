# Veltara DB import from hive

Pause writes during capture. Use a new private snapshot path and JSON-compatible values. Save the returned file path and digest. Call `await snapshot.restore(db)` before reading `snapshot.store(db)`. After interruption reconstruct `ImportSnapshot(file, digest)` and resume. Do not edit the snapshot. The snapshot is plaintext. Delete it after verification when no longer needed.

Use `captureBox(box, file, convert: (value) => value)` for JSON-compatible values. String keys use the s: prefix and integer keys use i:.
