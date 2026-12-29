part of '../veltara_db.dart';

/// A committed key insertion, replacement or removal.
enum ChangeType { insert, update, delete }

/// One committed revision. Secret values never cross the event channel.
typedef ChangeSet = ({int revision, Map<String, ChangeType> keys});

class _Subscription {
  final String namespace;
  int pending = 0;
  _Subscription(this.namespace);
}

class _Notifications {
  final watchers = <SendPort, _Subscription>{};
  void publish(_View view) {
    if (view.changes.isEmpty) {
      view.commit();
      return;
    }
    final events = <String, Map<String, ChangeType>>{};
    if (watchers.isNotEmpty) {
      for (final entry in view.changes.entries) {
        final split = entry.key.indexOf('\x00');
        final ns = entry.key.substring(0, split);
        if (!watchers.values.any((w) => w.namespace == ns)) continue;
        final exists = view.engine.read(entry.key) != null;
        if (entry.value == null && !exists) continue;
        final type = entry.value == null
            ? ChangeType.delete
            : exists
            ? ChangeType.update
            : ChangeType.insert;
        (events[ns] ??= {})[entry.key.substring(split + 1)] = type;
      }
    }
    view.commit();
    watchers.removeWhere((port, watch) {
      final keys = events[watch.namespace];
      if (keys == null) return false;
      if (watch.pending >= 64) {
        port.send('Watch overflow. Read a fresh snapshot.');
        return true;
      }
      watch.pending++;
      port.send((revision: view.engine.sequence, keys: keys));
      return false;
    });
  }

  void close() {
    for (final port in watchers.keys) {
      port.send(null);
    }
  }
}

/// Access committed changes without polling values.
extension StoreEvents on Store {
  /// Subscribe before writing. Paused consumers can buffer 64 commits.
  Stream<ChangeSet> changes() {
    late final ReceivePort port;
    late StreamController<ChangeSet> controller;
    controller = StreamController<ChangeSet>(
      onListen: () {
        port = ReceivePort();
        if (IsolateNameServer.lookupPortByName('velt:${_db.directory}') !=
            _db._registration) {
          controller.addError(StateError('Closed database'));
          controller.close();
          port.close();
          return;
        }
        _db._port.send(('subscribe', port.sendPort, name));
        port.listen((message) {
          if (message == null || message is String) {
            if (message is String) controller.addError(StateError(message));
            controller.close();
            port.close();
            return;
          }
          controller.add(message as ChangeSet);
          if (!controller.isPaused) _db._port.send(('ack', port.sendPort, ''));
        });
      },
      onResume: () => _db._port.send(('resume', port.sendPort, '')),
      onCancel: () {
        _db._port.send(('cancel', port.sendPort, ''));
        port.close();
      },
    );
    return controller.stream;
  }
}
