part of '../veltara_db.dart';

/// Validate the serialized field before it enters a transaction.
class FieldRule {
  /// Reject missing values and empty strings after applying the default.
  final bool required;

  /// Replacement for absent or null fields, if supplied.
  final Object? defaultValue;

  /// Inclusive bounds on numbers or the length of strings, lists and maps.
  final num? min, max;

  /// Pattern that must match a string field.
  final RegExp? pattern;

  /// Return a validation error message, or null to accept the value.
  final String? Function(Object?)? error;

  /// Declare checks for a serialized field.
  const FieldRule({
    this.required = false,
    this.defaultValue,
    this.min,
    this.max,
    this.pattern,
    this.error,
  });

  /// Fill defaults and throw an argument error if the value fails validation.
  void apply(String name, Document doc) {
    if (doc[name] == null && defaultValue != null) doc[name] = defaultValue;
    final value = doc[name];
    if (required && (value == null || value is String && value.isEmpty)) {
      throw ArgumentError('Missing $name');
    }
    if (value == null) return;
    if (pattern != null && (value is! String || !pattern!.hasMatch(value))) {
      throw ArgumentError('Invalid $name');
    }
    final length = switch (value) {
      num n => n,
      String text => text.length,
      List items => items.length,
      Map entries => entries.length,
      _ => null,
    };
    if (min != null && (length == null || length < min!) ||
        max != null && (length == null || length > max!)) {
      throw ArgumentError('Out of range: $name');
    }
    final message = error?.call(value);
    if (message != null) throw ArgumentError(message);
  }
}

/// Maps models to stable string keys and JSON. Use the same field policy across launches.
class Adapter<T> {
  /// Stable on-disk collection identifier.
  final String name;

  /// Return the primary key of a model.
  final String Function(T) key;

  /// Encode a model into JSON fields.
  final Document Function(T) encode;

  /// Rebuild a model after decryption.
  final T Function(Document) decode;

  /// Optional model-level validation before encoding.
  final void Function(T)? validate;

  /// Display roles for visible projections. These do not provide access control.
  final Map<String, Set<String>> visibleTo;

  /// Per-field defaults and validation.
  final Map<String, FieldRule> rules;

  /// Fields removed before persistence.
  final Set<String> ignored;

  /// Fields sealed with device-backed keys. These cannot be indexed.
  final Set<String> encrypted;

  /// Provide a stable name, key selector and two conversion functions.
  const Adapter(
    this.name,
    this.key,
    this.encode,
    this.decode, {
    this.validate,
    this.rules = const {},
    this.ignored = const {},
    this.encrypted = const {},
    this.visibleTo = const {},
  });
}

/// Typed operations for one registered adapter.
class Collection<T> {
  final Veltara _db;

  /// Model mapping selected at open time.
  final Adapter<T> adapter;
  Collection._(this._db, this.adapter);

  /// Storage namespace used by this collection.
  String get name => 'c:${adapter.name}';
  Store get _store => Store._(_db, name);

  /// Decode the model at this ID, or return null if absent.
  Future<T?> get(String key) async {
    final value = await _store.get(key);
    return value == null
        ? null
        : adapter.decode(await _decrypt(key, value as Document));
  }

  /// Decode one committed model at a time, including null on deletion.
  /// Like store watches this polls latest values and can coalesce updates.
  Stream<T?> watch(
    String id, {
    Duration interval = const Duration(milliseconds: 100),
  }) async* {
    await for (final row in _store.watch(id, interval: interval)) {
      yield row == null
          ? null
          : adapter.decode(await _decrypt(id, row as Document));
    }
  }

  /// Decode all requested IDs from a single database snapshot.
  /// Missing IDs are omitted and repeated IDs are returned once.
  Future<Map<String, T>> getAll(Iterable<String> ids) async {
    final rows = await _store.getAll(ids);
    return {
      for (final entry in rows.entries)
        entry.key: adapter.decode(
          await _decrypt(entry.key, entry.value as Document),
        ),
    };
  }

  String _context(String id, String field) =>
      jsonEncode(['field', name, id, field]);
  Future<Document> _decrypt(String id, Document doc) async {
    for (final field in adapter.encrypted) {
      final envelope = doc[field];
      if (envelope == null) continue;
      if (envelope is! List) {
        throw StateError('Expected encrypted field. Migrate the record first.');
      }
      doc[field] = jsonDecode(
        await _db.vault._unseal(_context(id, field), envelope),
      );
    }
    return doc;
  }

  void _checkPublic(String field) {
    if (adapter.encrypted.contains(field)) {
      throw ArgumentError(
        'Encrypted fields cannot be indexed or used in query expressions',
      );
    }
  }

  Future<T> _decodeRow(_Row row) async {
    return adapter.decode(
      await _decrypt(row['k'] as String, row['v'] as Document),
    );
  }

  /// Project a record for display. Keep untrusted code outside the database.
  Future<Document?> visible(String key, Set<String> roles) async {
    final row = await _store.get(key) as Document?;
    if (row == null) return null;
    for (final field in adapter.visibleTo.entries) {
      if (!field.value.any(roles.contains)) row.remove(field.key);
    }
    return _decrypt(key, row);
  }

  /// Remove the parent and linked children that have no other parent in this relation.
  Future<void> deleteWithChildren<C>(
    String key, {
    required String relation,
    required Collection<C> children,
  }) async {
    if (children._db != _db) throw ArgumentError('Different database');
    await _db.atomic((tx) async {
      final targets = await tx.related(relation, key);
      await tx.collection<T>().delete(key);
      for (final target in targets) {
        await tx.unlink(relation, key, target);
        final others = await tx._read(_Cmd.scan, [tx._edges(relation).name]);
        if (!others.any((r) => (r['v'] as List).last == target)) {
          await tx.collection<C>().delete(target);
        }
      }
    });
  }

  /// Build and persist one model using a fresh prefixed 128-bit identifier.
  /// The factory must use the supplied ID as the adapter key.
  Future<T> insert(T Function(String id) create, {String prefix = ''}) async {
    final random = Random.secure();
    final id =
        prefix +
        base64Url
            .encode(List.generate(16, (_) => random.nextInt(256)))
            .replaceAll('=', '');
    final model = create(id);
    if (adapter.key(model) != id) {
      throw ArgumentError('Factory changed the generated key');
    }
    Future<T> write(Veltara tx) async {
      final target = tx.collection<T>();
      if (await target._store.get(id) != null) {
        throw StateError('Generated key collision');
      }
      await target.put(model);
      return model;
    }

    return _db._transaction == null ? _db.atomic(write) : write(_db);
  }

  /// Validate and replace a model, sealing configured fields before staging it.
  Future<void> put(T value) async {
    final doc = _encode(value);
    final id = adapter.key(value);
    for (final field in adapter.encrypted) {
      if (doc[field] != null) {
        doc[field] = await _db.vault._seal(
          _context(id, field),
          jsonEncode(doc[field]),
        );
      }
    }
    await _store.put(id, doc);
  }

  /// Add a plaintext model to a synchronous batch. Encrypted models require asynchronous put.
  void stage(Batch b, T value) {
    if (adapter.encrypted.isNotEmpty) {
      throw StateError('Use atomic and await put for encrypted fields');
    }
    b.put(_store, adapter.key(value), _encode(value));
  }

  Document _encode(T value) {
    adapter.validate?.call(value);
    final doc = Document.of(adapter.encode(value));
    for (final entry in adapter.rules.entries) {
      entry.value.apply(entry.key, doc);
    }
    for (final field in adapter.ignored) {
      doc.remove(field);
    }
    return doc;
  }

  /// Delete the record and its postings. Use deleteWithChildren for a cascade.
  Future<void> delete(String key) => _store.delete(key);

  /// Build an equality index or single-field range index. A unique constraint skips null combinations.
  Future<void> index(
    List<String> fields, {
    bool unique = false,
    bool excludeNull = false,
  }) {
    if (fields.isEmpty) throw ArgumentError('Empty index');
    fields.forEach(_checkPublic);
    return _db._commit([
      (
        _Cmd.createIndex,
        [
          name,
          <String, dynamic>{
            'fields': fields,
            'unique': unique,
            'partial': excludeNull,
          },
        ],
      ),
    ]);
  }

  /// Observe committed key changes without exposing field values.
  Stream<ChangeSet> changes() => _store.changes();

  /// Start a new query with no filters.
  Query<T> query() => Query._(this);
}

/// Mutable conjunctive query builder. Start a new query for each independent filter set.
class Query<T> {
  /// Collection this builder queries.
  final Collection<T> collection;
  final _filters = <(String, String, Object?)>[];
  Query._(this.collection);

  /// Append an equality, inequality, comparison, IS or LIKE condition and return this builder.
  Query<T> where(String field, String operator, Object? value) {
    if (!['=', '!=', 'IS', '<', '>', '<=', '>=', 'LIKE'].contains(operator)) {
      throw ArgumentError.value(operator);
    }
    collection._checkPublic(field);
    _filters.add((field, operator, value));
    return this;
  }

  Future<_Rows> _run({
    String? orderBy,
    bool descending = false,
    int limit = 100,
    String? after,
    bool explain = false,
    int offset = 0,
    String? aggregate,
    String? field,
    List<String>? projection,
  }) {
    if (offset < 0 ||
        limit < 0 ||
        after != null && (orderBy != null || offset > 0)) {
      throw ArgumentError('Invalid limit or cursor');
    }
    if (orderBy != null) collection._checkPublic(orderBy);
    if (field != null) collection._checkPublic(field);
    projection?.forEach(collection._checkPublic);
    return collection._db._read(_Cmd.query, [
      collection.name,
      <String, dynamic>{
        'filters': _filters,
        'order': orderBy,
        'desc': descending,
        'limit': limit,
        'after': after,
        'explain': explain,
        'offset': offset,
        'aggregate': aggregate,
        'field': field,
        'projection': projection,
      },
    ]);
  }

  /// Describe the chosen access path without fetching matched documents.
  Future<List<Document>> explain() => _run(explain: true);

  /// Select only the named public fields in key order.
  Future<List<Document>> project(List<String> fields, {int limit = 100}) =>
      _run(limit: limit, projection: fields);

  /// Estimate distinct non-null scalar values across all matching records.
  /// Uses 4096 HyperLogLog registers. Do not use for exact decisions.
  Future<int> approximateDistinct(String field) async =>
      (await _run(aggregate: 'approxDistinct', field: field)).single['value']
          as int;

  /// Compute count, sum, avg, min or max across non-null field values.
  Future<num?> aggregate(String op, String field) async {
    if (!const ['min', 'max', 'count', 'avg', 'sum'].contains(op)) {
      throw ArgumentError.value(op);
    }
    return (await _run(aggregate: op, field: field)).single['value'] as num?;
  }

  /// Read a page of up to 100 models by default. The exclusive key cursor cannot be combined with an offset or field ordering.
  Future<List<T>> find({
    String? orderBy,
    bool descending = false,
    int limit = 100,
    String? after,
    int offset = 0,
  }) async => [
    for (final r in await _run(
      orderBy: orderBy,
      descending: descending,
      limit: limit,
      after: after,
      offset: offset,
    ))
      collection.adapter.encrypted.isEmpty
          ? collection.adapter.decode(r['v'] as Document)
          : await collection._decodeRow(r),
  ];

  /// Evaluate application predicates, multi-field sorts or reductions locally.
  /// Materializes every match in one snapshot. Prefer owner-side operations
  /// for large datasets. Callbacks may capture state and see decrypted models.
  Future<R> evaluate<R>(R Function(List<T> rows) transform) async =>
      transform(await find(limit: 0x7fffffffffffffff));

  /// Poll the selected page. Intermediate states can coalesce between polls.
  Stream<List<T>> watch({
    int limit = 100,
    int offset = 0,
    String? orderBy,
    bool descending = false,
  }) async* {
    String? last;
    while (true) {
      final rows = await _run(
        limit: limit,
        offset: offset,
        orderBy: orderBy,
        descending: descending,
      );
      final snapshot = jsonEncode(rows);
      if (snapshot != last) {
        last = snapshot;
        yield [
          for (final r in rows)
            collection.adapter.encrypted.isEmpty
                ? collection.adapter.decode(r['v'] as Document)
                : await collection._decodeRow(r),
        ];
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
