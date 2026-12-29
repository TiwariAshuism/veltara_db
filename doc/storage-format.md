# Development format 1

A .velt directory contains owner.lock, MANIFEST, a numbered .wal and optionally a numbered .sst plus SHA-256 named attachments. This format is provisional. A database created by the earlier preview must stay in its original directory. Use a fresh name for the independent engine.

A frame uses big-endian fields. The 20-byte header contains the four-byte VLT version tag, body length, 64-bit revision and header CRC32. Each entry stores a 32-bit UTF-8 key length, signed value length, key and payload. A value length of -1 means deletion. The trailer contains the body CRC32 and CMIT marker. The body limit is 64 MiB. Checksums detect accidental damage. They do not authenticate hostile input.

The record prefix stores one type byte, expiry and access timestamps in microseconds. JSON, bytes and gzip bytes are distinct. Namespace and key are separated by a zero byte. The manifest identifies the active generation. The sorted run ends in a reserved empty key with a record count. Recovery verifies the run, then replays successive complete transactions. The engine saves a copy before truncating an incomplete final log suffix. Invalid checksums stop opening.

Compaction writes a new run and empty log, flushes them and replaces the manifest before retiring older files. Do not edit or copy active files. A clean reopen test and process termination test cannot establish physical power-loss safety. Directory metadata persistence and sudden power loss still require platform-specific verification.

Records with expiry or access timestamps use tags 0–2 and two signed 64-bit timestamps. Tags 3–5 represent the same types without timestamps. This reader accepts both forms. Earlier development builds cannot read the compact tags. Do not downgrade. Identical buffered values in bulk writes may be omitted from the log. An empty committed frame still advances the revision.
