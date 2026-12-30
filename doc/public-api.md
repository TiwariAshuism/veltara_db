# API and migration

Start with a new database. Register one adapter per Dart type and use a stable key. Use validation callbacks before writes. Query filters accumulate on a query instance. Key pagination uses after with ascending key order. Use link, related and unlink for directed relations. Use explicit deletes for cascade behavior.

Call migrate with an integer version and a map of ordered asynchronous upgrade steps. Use the transaction handle passed to each step. Downgrades fail. This changes application data only.

Store.watch and Query.watch poll every 100 ms by default. They expose latest values, not a durable event history. Stop subscriptions before closing. The transaction queue has a limit of 512 messages and each client allows 256 outstanding calls.

Use Adapter.visibleTo and Collection.visible for display-time field filtering. A caller with the database handle can still access raw records. This is not an authorization boundary. Use deleteWithChildren only for a dedicated relation name shared by one pair of collections. It preserves a child referenced by another parent under that same relation.

Use db.blobs.putCompressed for explicit gzip encoding. db.vault.rotate replaces an active encryption key while retaining earlier device keys for old local snapshots. No automatic disposal of historical keys or orphaned attachment bytes is performed.

Use `putAll({'a': 1, 'b': 2})` for one atomic write and `getAll(['a', 'b'])` for one consistent read. Missing keys are omitted. Stored null values remain present. Use batches sized for available memory. Each call materializes the input and output.

Use db.kv.changes() or collection.changes() to receive committed key changes in revision order. Repeated writes in a transaction coalesce. Readers that fall more than 64 pending notifications behind receive an overflow error and must refresh. Polling watch() is a latest-state convenience. Cancelling a subscription does not roll back a commit.

FieldRule applies required, default, range, pattern and custom checks before serialization. An adapter can omit ignored fields. An offset skips ordered results. Use after for ascending key pagination. Project and aggregate execute inside the owner. Avoid large sorted scans in time-sensitive paths.

Recent cache reads update recency in memory. This avoids rewriting values during lookups. On reopen, the eviction order starts from persisted write times. Values and expiration times remain persistent. Changes to cache recency do not generate commit events.

Set Adapter.encrypted to the field names to protect before serialization. Use await collection.put inside atomic for encrypted writes. Synchronous staging, filters, ordering, projections and index definitions reject protected fields. Model keys and unselected fields remain plaintext. Always register the same adapter and migrate existing plaintext records explicitly. Decryption needs the original device key store. The macOS login-keychain override on a separate vault handle does not reconfigure the collection adapter.

Use `await people.insert((id) => Person(id, name), prefix: 'person-')` to generate an ID and insert atomically. The factory must retain the key. Existing model IDs continue to work with put.

Use `query.evaluate((rows) => rows.where(predicate).toList()..sort(compare))` for custom callbacks. The callback runs locally on all matched, decoded models, including decrypted fields. Filter first and reserve this for bounded collections. A callback may also return an aggregate. Watch accepts orderBy, descending, offset and limit. Use stream map for application-specific transformations. A watch polls a page and may coalesce commits. Use changes for committed keys.

Use `people.getAll(['a', 'b'])` for one keyed model snapshot. Missing IDs are omitted. Use `people.watch('a').map((person) => person?.age).distinct()` for a single field. The watch emits the initial value and emits null when the model disappears. Both paths use the registered adapter and decrypt protected fields on the caller. Do not log sensitive values.
