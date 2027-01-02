/// Embedded storage for native Flutter apps.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random, log;
import 'dart:typed_data';
import 'dart:ui' show IsolateNameServer;
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'dart:collection';
import 'src/engine/engine.dart';
import 'src/engine/codec.dart';
import 'src/engine/scalars.dart';
part 'src/records.dart';
part 'src/cache.dart';
part 'src/indexes.dart';
part 'src/distinct.dart';
part 'src/owner.dart';
part 'src/changes.dart';
part 'src/backup.dart';
part 'src/import.dart';
part 'src/query.dart';
part 'src/files.dart';
part 'src/vault.dart';

/// A JSON object with string field names.
typedef Document = Map<String, dynamic>;

/// Durable waits for a log flush. Buffered can lose acknowledged writes on a crash.
enum Durability { durable, buffered }

/// Ordered favors scans. Hash defers sorting until a scan or compaction.
enum MemTableMode { ordered, hash }

typedef _Op = (_Cmd, List<Object?>);
typedef _Row = Map<String, Object?>;
typedef _Rows = List<Map<String, Object?>>;

/// A handle to a single database owner. Share this handle across isolates and close it once.
class Veltara {
  final SendPort _port;
  final SendPort _registration;
  final SendPort? _transaction;
  final bool _loginKeychain;
  int _pending = 0;

  /// Resolved path containing the active log, manifest and attachments.
  final String directory;

  /// Limit on live cache payload bytes, excluding keys and metadata.
  final int cacheBytes;
  final List<Adapter> _adapters;
  Veltara._(
    this._port,
    this.directory,
    this.cacheBytes,
    this._adapters,
    this._registration,
    this._loginKeychain, [
    this._transaction,
  ]);

  /// Open a named database below root or the app support directory. Register each model type once. A second open of the same path fails.
  /// Set [useMacOsLoginKeychain] on every open to use the macOS login
  /// keychain for both the vault and encrypted adapter fields.
  static Future<Veltara> open({
    bool useMacOsLoginKeychain = false,
    required String name,
    Directory? root,
    Durability durability = Durability.durable,
    int cacheBytes = 16777216,
    int bufferBytes = 8 << 20,
    MemTableMode memTable = MemTableMode.ordered,
    List<Adapter> adapters = const [],
  }) async {
    if (useMacOsLoginKeychain && !Platform.isMacOS) {
      throw UnsupportedError('The login keychain requires macOS');
    }
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(name) || cacheBytes < 0) {
      throw ArgumentError('Invalid name or cache budget');
    }
    final dir = Directory(
      p.join(
        (root ?? await getApplicationSupportDirectory()).path,
        '$name.velt',
      ),
    );
    await dir.create(recursive: true);
    final path = await dir.resolveSymbolicLinks();
    final ready = ReceivePort();
    final tag = 'velt:$path';
    if (!IsolateNameServer.registerPortWithName(ready.sendPort, tag)) {
      ready.close();
      throw StateError('Already open');
    }
    Isolate? worker;
    try {
      worker = await Isolate.spawn(_owner, (
        ready.sendPort,
        path,
        durability,
        bufferBytes,
        memTable,
      ), onError: ready.sendPort);
      final result = await ready.first.timeout(const Duration(seconds: 20));
      if (result is! SendPort) throw StateError('$result');
      return Veltara._(
        result,
        path,
        cacheBytes,
        adapters,
        ready.sendPort,
        useMacOsLoginKeychain,
      );
    } catch (_) {
      worker?.kill(priority: Isolate.immediate);
      if (IsolateNameServer.lookupPortByName(tag) == ready.sendPort) {
        IsolateNameServer.removePortNameMapping(tag);
      }
      rethrow;
    } finally {
      ready.close();
    }
  }

  Future<List<_Rows>> _send(
    List<_Op> ops, {
    bool write = false,
    String action = '',
  }) async {
    if (IsolateNameServer.lookupPortByName('velt:$directory') !=
        _registration) {
      throw StateError('Database is closed');
    }
    if (_pending >= 256) throw StateError('Too many outstanding operations');
    if (_transaction != null &&
        action.isNotEmpty &&
        !['begin', 'commit', 'abort'].contains(action)) {
      throw StateError('Maintenance inside a transaction');
    }
    _pending++;
    // The port delivers asynchronously, after the awaiter has registered.
    final result = Completer<Object?>.sync();
    final response = RawReceivePort(result.complete);
    try {
      _port.send((response.sendPort, ops, write, action, _transaction));
      final value = await result.future.timeout(const Duration(seconds: 30));
      if (value is String) throw StateError(value);
      return value as List<_Rows>;
    } finally {
      _pending--;
      response.close();
    }
  }

  Future<_Rows> _read(_Cmd command, [List<Object?> args = const []]) async =>
      (await _send([(command, args)])).first;
  Future<void> _commit(List<_Op> ops) async {
    await _send(ops, write: true);
  }

  /// Preferences and small JSON-compatible values.
  Store get kv => Store._(this, 'kv');

  /// JSON documents in a namespace separate from preferences.
  Store get json => Store._(this, 'json');

  /// Persistent cache with optional expiry and least-recently-used eviction.
  Store get cache => Store._(this, 'cache');

  /// Inline byte arrays and streamed objects.
  Blobs get blobs => Blobs._(this);

  /// Content-addressed attachments. Data is stored in plaintext.
  Files get files => Files._(this);

  /// Alias of the file namespace for audio, images and video.
  Files get media => files;

  /// Encrypted strings backed by device-local secure storage.
  Vault get vault =>
      _loginKeychain ? Vault._(this).useMacOsLoginKeychain() : Vault._(this);

  /// Select the registered adapter for T. Missing or ambiguous types throw.
  Collection<T> collection<T>() =>
      Collection<T>._(this, _adapters.whereType<Adapter<T>>().single);

  /// Run reads and writes on an isolated handle. Other clients wait up to 15 seconds.
  Future<T> atomic<T>(Future<T> Function(Veltara txn) body) async {
    if (_transaction != null) throw StateError('Nested transaction');
    final token = ReceivePort();
    final tx = Veltara._(
      _port,
      directory,
      cacheBytes,
      _adapters,
      _registration,
      _loginKeychain,
      token.sendPort,
    );
    try {
      await tx._send([], action: 'begin');
      final result = await body(tx).timeout(const Duration(seconds: 15));
      await tx._send([], action: 'commit');
      return result;
    } catch (_) {
      try {
        await tx._send([], action: 'abort');
      } catch (_) {}
      rethrow;
    } finally {
      token.close();
    }
  }

  /// Stage one atomic batch synchronously. Use atomic for asynchronous reads and writes.
  Future<void> transaction(void Function(Batch) stage) async {
    final batch = Batch._(this);
    final result = (stage as dynamic)(batch);
    if (result is Future) throw ArgumentError('Stage writes synchronously');
    await _commit(batch._ops);
  }

  /// Apply application schema upgrades once, in ascending order.
  Future<void> migrate(
    int version,
    Map<int, Future<void> Function(Veltara)> steps,
  ) => atomic((tx) async {
    final state = Store._(tx, 'schema');
    final current = await state.get('version') as int? ?? 0;
    if (version < current) throw StateError('Schema downgrade refused');
    for (var n = current + 1; n <= version; n++) {
      final apply = steps[n];
      if (apply == null) throw StateError('Missing migration $n');
      await apply(tx);
      await state.put('version', n);
    }
  });

  Store _edges(String relation) =>
      Store._(this, 'edges:${jsonEncode(relation)}');

  /// Remove one directed edge without deleting either endpoint.
  Future<void> unlink(String relation, String from, String to) =>
      _edges(relation).delete(jsonEncode([from, to]));

  /// Add an idempotent directed edge. Endpoint existence is application-managed.
  Future<void> link(String relation, String from, String to) =>
      _edges(relation).put(jsonEncode([from, to]), [from, to]);

  /// Read outgoing destination IDs in ascending key order.
  Future<List<String>> related(String relation, String from) async {
    final rows = await _read(_Cmd.scan, [_edges(relation).name]);
    return [
      for (final r in rows)
        if ((r['v'] as List).first == from) (r['v'] as List).last as String,
    ]..sort();
  }

  /// Remove logical records, indexes, links and schema state. External bytes and device keys can remain.
  Future<void> reset() => _commit([(_Cmd.reset, [])]);

  /// Flush outstanding log writes to the operating system.
  Future<void> flush() async {
    await _send([], action: 'flush');
  }

  /// Merge the active buffer into a verified immutable run. Other requests queue during installation.
  Future<void> compact() async {
    await _send([], action: 'compact');
  }

  /// Release the file lock and invalidate all clients of this owner.
  Future<void> close() async {
    await _send([], action: 'close');
  }

  /// Check committed frames, sorted records and referenced file hashes.
  Future<void> verifyIntegrity() async {
    await _read(_Cmd.verify);
    final verified = <String>{};
    for (final r in await _read(_Cmd.scan, ['files'])) {
      if (r['v'] is Document) {
        final hash = (r['v'] as Document)['digest'] as String;
        if (verified.add(hash)) await files._verify(hash);
      }
    }
  }

  /// Compute storage sizes and owner counters. This scans the database.
  Future<Document> stats() async {
    final result = (await _read(_Cmd.stats)).single;
    int disk = 0, log = 0;
    await for (final entity in Directory(directory).list()) {
      if (entity is File) {
        final len = await entity.length();
        disk += len;
        if (entity.path.endsWith('.wal')) log += len;
      }
    }
    return {
      ...result,
      'databaseBytes': disk,
      'walBytes': log,
      'pending': _pending,
    };
  }
}

/// Synchronous transaction staging area. Use only inside the transaction callback.
class Batch {
  final Veltara _db;
  final List<_Op> _ops = [];
  Batch._(this._db);

  /// Stage a replacement with an optional relative expiry.
  void put(Store store, String key, Object? value, {Duration? ttl}) {
    if (store._db != _db) throw ArgumentError('Different database');
    _ops.addAll(store._put(key, value, ttl));
  }

  /// Stage a tombstone for this key.
  void delete(Store store, String key) {
    if (store._db != _db) throw ArgumentError('Different database');
    _ops.addAll(store._delete(key));
  }
}

/// A named set of key-value records, accessed through a database handle.
class Store {
  final Veltara _db;

  /// Storage namespace.
  final String name;
  Store._(this._db, this.name);

  List<_Op> _delete(String key) => [
    (_Cmd.remove, [name, key]),
  ];
  List<_Op> _put(String key, Object? value, Duration? ttl) {
    late final now = DateTime.now().microsecondsSinceEpoch;
    final data = _Value.encode(
      value,
      expires: ttl == null ? 0 : now + ttl.inMicroseconds,
      touched: name == 'cache' ? now : 0,
    );
    if (name == 'cache' && data.length - 17 > _db.cacheBytes) {
      throw ArgumentError('Cache value exceeds budget');
    }
    return [
      (_Cmd.put, [name, key, data, _db.cacheBytes]),
    ];
  }

  /// Replace a value, optionally expiring it after the specified duration.
  Future<void> put(String key, Object? value, {Duration? ttl}) =>
      _db._commit(_put(key, value, ttl));

  /// Replace all supplied keys in one commit, subject to the 64 MiB frame limit.
  Future<void> putAll(Map<String, Object?> values, {Duration? ttl}) =>
      _db._commit([
        for (final entry in values.entries)
          ..._put(entry.key, entry.value, ttl),
      ]);

  /// Return present, unexpired keys only. Explicit nulls remain in the map.
  Future<Map<String, dynamic>> getAll(Iterable<String> keys) async {
    final rows = await _db._read(_Cmd.get, [name, keys.toSet().toList()]);
    return rows.single;
  }

  /// Write gzip bytes through the binary store.
  Future<void> putCompressed(String key, Uint8List bytes) {
    if (name != 'files') throw StateError('Use the binary store');
    return _db._commit([
      (
        _Cmd.put,
        [
          name,
          key,
          _Value.encode(
            Uint8List.fromList(gzip.encode(bytes)),
            compressed: true,
          ),
        ],
      ),
    ]);
  }

  /// Remove the value if present.
  Future<void> delete(String key) => _db._commit(_delete(key));

  /// Read a value or null for missing, expired or explicitly null records.
  Future<dynamic> get(String key) async {
    final rows = await _db._read(_Cmd.get, [
      name,
      [key],
    ]);
    return rows.single[key];
  }

  /// Poll a single key and emit distinct JSON snapshots. Intermediate changes can coalesce.
  Stream<dynamic> watch(
    String key, {
    Duration interval = const Duration(milliseconds: 100),
  }) async* {
    String? last;
    while (true) {
      final value = await get(key);
      final encoded = jsonEncode(value);
      if (last != encoded) {
        last = encoded;
        yield value;
      }
      await Future<void>.delayed(interval);
    }
  }
}
