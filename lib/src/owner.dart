part of '../veltara_db.dart';

typedef _Request = (SendPort, List<_Op>, bool, String, SendPort?);

Future<void> _owner(
  (SendPort, String, Durability, int, MemTableMode) args,
) async {
  final (ready, path, mode, budget, memTable) = args;
  final inbox = ReceivePort();
  Engine? handle;
  Future<void>? rollover;
  Object? failure;
  Timer? timer;
  final cache = _CacheIndex();
  final ranges = _RangeDirectory();
  final bloom = _StringBloom();
  final recency = <String, int>{};
  final notifications = _Notifications();
  final waiting = Queue<_Request>();
  SendPort? active;
  _View? transaction;
  void release({bool committed = false}) {
    if (!committed) cache.clear();
    timer?.cancel();
    active = null;
    transaction = null;
  }

  try {
    final engine = handle = Engine(
      path,
      durable: mode == Durability.durable,
      bufferBytes: budget,
      hashMemtable: memTable == MemTableMode.hash,
    );
    ready.send(inbox.sendPort);
    var requests = 0, hits = 0, misses = 0, compaction = 0;
    Future<void> process(_Request msg) async {
      final (reply, ops, write, action, token) = msg;
      if (active != null && token != active) {
        if (waiting.length >= 512) {
          reply.send('Transaction queue full');
          return;
        }
        waiting.addLast(msg);
        return;
      }
      if (token != null && active != token && action != 'begin') {
        reply.send('Expired transaction');
        return;
      }
      try {
        requests++;
        final results = <_Rows>[];
        if (action == 'begin') {
          active = token;
          transaction = _View(engine, recency, ranges, cache, bloom);
          timer = Timer(const Duration(seconds: 15), () {
            inbox.sendPort.send(token);
          });
        } else if (action == 'commit' || action == 'abort') {
          if (action == 'commit') notifications.publish(transaction!);
          release(committed: action == 'commit');
        } else if (action == 'flush') {
          engine.flush();
        } else if (action == 'compact') {
          final clock = Stopwatch()..start();
          await engine.compact();
          compaction = clock.elapsedMicroseconds;
        } else if (action.startsWith('backup:')) {
          _snapshot(engine, action.substring(7));
        } else {
          final view =
              transaction ?? _View(engine, recency, ranges, cache, bloom);
          for (final op in ops) {
            final rows = view.run(op);
            if (op.$1 == _Cmd.get && op.$2.first == 'cache') {
              hits += rows.single.length;
              misses += (op.$2[1] as List).length - rows.single.length;
            }
            if (op.$1 == _Cmd.stats) {
              rows.single.addAll({
                'requests': requests,
                'activeWatchers': notifications.watchers.length,
                'cacheHits': hits,
                'cacheMisses': misses,
                'queued': waiting.length,
                'lastCompactionUs': compaction,
              });
            }
            if (!write || rows.isNotEmpty) {
              results.add(rows);
            }
          }
          if (active == null &&
              (view.changes.isNotEmpty || view._touches.isNotEmpty)) {
            notifications.publish(view);
          }
        }
        reply.send(results);
      } catch (e) {
        cache.clear();
        if (active != null) release();
        reply.send(e.toString());
      }
    }

    Future<void> merge() async {
      final clock = Stopwatch()..start();
      try {
        await engine.compact();
        compaction = clock.elapsedMicroseconds;
      } on FileSystemException {
        // Retry on a later request. The log still owns the committed state.
      } catch (e) {
        failure = e;
      } finally {
        rollover = null;
      }
    }

    await for (final message in inbox) {
      if (message is (String, SendPort, String)) {
        final (op, port, ns) = message;
        final watch = notifications.watchers[port];
        if (op == 'subscribe') notifications.watchers[port] = _Subscription(ns);
        if (op == 'ack' && watch != null && watch.pending > 0) watch.pending--;
        if (op == 'cancel') notifications.watchers.remove(port);
        if (op == 'resume' && watch != null) watch.pending = 0;
        continue;
      }
      if (message is SendPort) {
        if (active == message) release();
      } else {
        final msg = message as _Request;
        // A point read or query completes synchronously on the owner. The
        // worker only reads frozen inputs. Never cross a queued write barrier.
        final pending = rollover;
        if (pending != null &&
            (msg.$3 ||
                msg.$4.isNotEmpty ||
                msg.$5 != null ||
                !msg.$2.every(
                  (op) => op.$1 == _Cmd.get || op.$1 == _Cmd.query,
                ))) {
          await pending;
        }
        if (failure != null && msg.$4 != 'close') {
          msg.$1.send(
            'Automatic compaction failed. Reopen and verify. $failure',
          );
          continue;
        }
        if (msg.$4 == 'close' && active == null) {
          handle = null;
          engine.close();
          inbox.close();
          IsolateNameServer.removePortNameMapping('velt:$path');
          msg.$1.send(<_Rows>[]);
          break;
        }
        if (msg.$4 == 'close') {
          msg.$1.send('Transaction still active');
          continue;
        }
        await process(msg);
      }
      while (active == null && waiting.isNotEmpty) {
        await process(waiting.removeFirst());
      }
      if (active == null &&
          rollover == null &&
          failure == null &&
          engine.needsCompaction) {
        rollover = merge();
      }
    }
  } catch (e) {
    ready.send(e.toString());
  } finally {
    notifications.close();
    timer?.cancel();
    inbox.close();
    if (IsolateNameServer.lookupPortByName('velt:$path') == ready) {
      IsolateNameServer.removePortNameMapping('velt:$path');
    }
    await rollover;
    handle?.close();
  }
}
