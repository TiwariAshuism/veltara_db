part of '../veltara_db.dart';

typedef _Stamp = (int, String);
int _byTime(_Stamp a, _Stamp b) =>
    a.$1 == b.$1 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1);

/// Single-owner scratch state. Drop on abort or fault, then rebuild lazily
/// from committed values and successful read timestamps.
class _CacheIndex {
  final _oldest = SplayTreeSet<_Stamp>(_byTime);
  final _expiry = SplayTreeSet<_Stamp>(_byTime);
  final _entries = <String, ({int size, int touched, int expires})>{};
  int _bytes = 0;
  bool _ready = false;
  void clear() {
    _ready = false;
    _oldest.clear();
    _expiry.clear();
    _entries.clear();
    _bytes = 0;
  }

  void _remove(String id) {
    final old = _entries.remove(id);
    if (old == null) return;
    _bytes -= old.size;
    _oldest.remove((old.touched, id));
    if (old.expires != 0) _expiry.remove((old.expires, id));
  }

  void _add(String id, _Value entry, int time) {
    final size = entry.bytes.length - 17;
    _entries[id] = (size: size, touched: time, expires: entry.expires);
    _bytes += size;
    _oldest.add((time, id));
    if (entry.expires != 0) _expiry.add((entry.expires, id));
  }

  void touch(String id, _Value entry, int now) {
    if (!_ready) return;
    _remove(id);
    _add(id, entry, now);
  }

  void update(_View view, String id, Uint8List? raw, int budget, int now) {
    if (!_ready) {
      for (final key in view.keys('cache')) {
        final k = _key('cache', key);
        final record = _Value(view.read(k)!);
        _add(k, record, view._touches[k] ?? view.recent?[k] ?? record.touched);
      }
      _ready = true;
    }
    _remove(id);
    if (raw == null) return;
    final value = _Value(raw);
    _add(id, value, value.touched);
    void evict(String key) {
      _remove(key);
      view._touches.remove(key);
      view.changes[key] = null;
    }

    while (_expiry.isNotEmpty && _expiry.first.$1 <= now) {
      evict(_expiry.first.$2);
    }
    while (_bytes > budget) {
      evict(_oldest.first.$2);
    }
  }
}
