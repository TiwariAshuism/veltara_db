part of '../veltara_db.dart';

int _compare(Object? a, Object? b) {
  if (a == b) return 0;
  if (a == null) return -1;
  if (b == null) return 1;
  if (a is num && b is num) return a.compareTo(b);
  if (a is bool && b is bool) return a ? 1 : -1;
  if (a is String && b is String) return a.compareTo(b);
  throw ArgumentError('Incompatible query values');
}

RegExp _like(String b) {
  final pattern = b
      .split('')
      .map(
        (c) => c == '%'
            ? '.*'
            : c == '_'
            ? '.'
            : RegExp.escape(c),
      )
      .join();
  return RegExp('^$pattern\$', caseSensitive: false, dotAll: true);
}

bool _matches(dynamic a, String op, dynamic b) {
  if (op == 'IS' || op == '=') return a == b;
  if (op == '!=') return a != b;
  if (a == null || b == null) return false;
  if (op == 'LIKE') return a is String && (b as RegExp).hasMatch(a);
  final result = _compare(a, b);
  return switch (op) {
    '>' => result > 0,
    '>=' => result >= 0,
    '<' => result < 0,
    '<=' => result <= 0,
    _ => throw ArgumentError(op),
  };
}

// Only a complete scan may publish a filter. A different commit sequence
// or a staged write bypasses it. Positive probes still check actual rows.
class _StringBloom {
  static const _bits = 1 << 17;
  late final _data = Uint8List(_bits ~/ 8);
  (int, String, String)? source;

  void start() {
    source = null;
    _data.fillRange(0, _data.length, 0);
  }

  bool probe(String value, {bool insert = false}) {
    final hash = value.hashCode;
    final step = (hash >>> 13) | 1;
    for (var i = 0; i < 6; i++) {
      final bit = (hash + i * step) & (_bits - 1);
      final mask = 1 << (bit & 7);
      if (insert) {
        _data[bit >>> 3] |= mask;
      } else if ((_data[bit >>> 3] & mask) == 0) {
        return false;
      }
    }
    return true;
  }
}

/// Retain one ordered directory per owner. Values point at the existing
/// posting lists, so the directory never duplicates documents or row IDs.
class _RangeDirectory {
  String? _namespace, _field;
  final _entries = <(Object, String)>[];
  void clear() {
    _namespace = null;
    _entries.clear();
  }

  Iterable<String> lookup(
    _View view,
    String ns,
    String field,
    List<(String, String, Object?)> bounds,
  ) sync* {
    if (ns != _namespace || field != _field) {
      clear();
      for (final key in view.keys('idx:$ns')) {
        final parts = jsonDecode(key) as List;
        final fields = parts.first as List;
        if (fields.length != 1 || fields.single != field) continue;
        final value = (parts.last as List).single;
        if (value != null) _entries.add((value as Object, key));
      }
      _entries.sort((a, b) => _compare(a.$1, b.$1));
      _namespace = ns;
      _field = field;
    }
    var start = 0, end = _entries.length;
    for (final (_, op, v) in bounds) {
      var low = start, high = end;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        final cmp = _compare(_entries[mid].$1, v);
        if (cmp < 0 || cmp == 0 && (op == '>' || op == '<=')) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      if (op.startsWith('>')) {
        start = low;
      } else {
        end = low;
      }
    }
    for (var i = start; i < end; i++) {
      yield* (view.value('idx:$ns', _entries[i].$2) as List).cast<String>();
    }
  }
}

extension _Indexes on _View {
  List<Document> definitions(String ns) =>
      (value('indexes', ns) as List? ?? []).cast<Document>();
  String _bucket(String ns, Document spec, List parts) => _key(
    'idx:$ns',
    jsonEncode([
      spec['fields'],
      parts.map((p) => p is double && p == p.toInt() ? p.toInt() : p).toList(),
    ]),
  );
  void _modify(String ns, Document spec, String id, Document row, bool add) {
    final parts = [for (final f in spec['fields']) row[f]];
    if (spec['partial'] == true && parts.first == null) return;
    final key = _bucket(ns, spec, parts);
    final raw = read(key);
    final ids = raw == null
        ? <String>{}
        : (_Value(raw).decode() as List).cast<String>().toSet();
    if (add) {
      if (spec['unique'] == true &&
          !parts.contains(null) &&
          ids.isNotEmpty &&
          !ids.contains(id)) {
        throw StateError('Unique constraint on ${spec['fields']}');
      }
      ids.add(id);
    } else {
      ids.remove(id);
    }
    changes[key] = ids.isEmpty ? null : _Value.encode(ids.toList());
  }

  void addIndex(String ns, Document spec) {
    final specs = definitions(ns);
    for (final item in specs) {
      if (jsonEncode(item['fields']) == jsonEncode(spec['fields'])) {
        if (jsonEncode(item) != jsonEncode(spec)) {
          throw StateError('Conflicting index definition');
        }
        return;
      }
    }
    for (final id in keys(ns).toList()) {
      _modify(ns, spec, id, value(ns, id) as Document, true);
    }
    changes[_key('indexes', ns)] = _Value.encode([...specs, spec]);
  }

  void updateIndexes(String ns, String id, Uint8List? next) {
    final specs = definitions(ns);
    if (specs.isEmpty) return;
    final before = value(ns, id) as Document?;
    final after = next == null ? null : _Value(next).decode() as Document;
    for (final spec in specs) {
      if (before != null) _modify(ns, spec, id, before, false);
      if (after != null) _modify(ns, spec, id, after, true);
    }
  }

  _Rows query(String ns, Document request) {
    final filters = request['filters'] as List<(String, String, Object?)>;
    final eq = {
      for (final (f, op, v) in filters)
        if (op == '=' || op == 'IS') f: v,
    };
    Iterable<String>? selected;
    String strategy = 'scan';
    final specs = definitions(ns);
    if (specs.length > 1) {
      specs.sort(
        (a, b) => (b['fields'] as List).length.compareTo(
          (a['fields'] as List).length,
        ),
      );
    }
    for (final spec in specs) {
      final fields = spec['fields'] as List;
      if (!fields.every(eq.containsKey) ||
          spec['partial'] == true && eq[fields.first] == null) {
        continue;
      }
      if (request['explain'] == true) {
        return [
          {'detail': 'index ${fields.join(",")}'},
        ];
      }
      final data = read(_bucket(ns, spec, [for (final f in fields) eq[f]]));
      selected = data == null
          ? <String>[]
          : (_Value(data).decode() as List).cast<String>();
      break;
    }
    if (selected == null && ranges != null && changes.isEmpty) {
      for (final spec in specs) {
        final fields = spec['fields'] as List;
        if (fields.length != 1) continue;
        final field = fields.single as String;
        final bounds = filters
            .where(
              (f) =>
                  f.$1 == field &&
                  f.$3 != null &&
                  const ['<', '>', '<=', '>='].contains(f.$2),
            )
            .toList();
        if (bounds.isEmpty) continue;
        strategy = 'range $field';
        selected = ranges!.lookup(this, ns, field, bounds);
        break;
      }
    }
    if (request['explain'] == true) {
      return [
        {'detail': strategy},
      ];
    }
    final after = request['after'] as String?;
    final order = request['order'] as String?;
    int compare(_Row a, _Row b) {
      if (order != null) {
        final cmp = _compare(
          (a['v'] as Document)[order],
          (b['v'] as Document)[order],
        );
        if (cmp != 0) return request['desc'] == true ? -cmp : cmp;
      }
      return (a['k'] as String).compareTo(b['k'] as String);
    }

    final capacity = (request['offset'] as int) + (request['limit'] as int);
    final ordered =
        selected is List<String> && selected.length <= 1 ||
        selected == null && changes.isEmpty && order == null;
    final matches = <_Row>[];
    (int, String, String)? building;
    final filter = bloom;
    if (selected == null &&
        filter != null &&
        changes.isEmpty &&
        after == null &&
        request['aggregate'] == null &&
        filters.length == 1 &&
        eq.length == 1 &&
        eq.values.single is String) {
      final source = (engine.sequence, ns, eq.keys.single);
      if (filter.source == source) {
        if (!filter.probe(eq.values.single as String)) return [];
      } else {
        filter.start();
        building = source;
      }
    }
    late final best = SplayTreeSet<_Row>(compare);

    final agg = request['aggregate'] as String?;
    final distinct = agg == 'approxDistinct' ? _Distinct() : null;
    int count = 0;
    num? total;
    // Compile wildcard expressions once per scan, outside the row loop.
    final predicates = filters.any((f) => f.$2 == 'LIKE')
        ? [
            for (final (field, op, value) in filters)
              (
                field,
                op,
                op == 'LIKE' && value is String ? _like(value) : value,
              ),
          ]
        : filters;
    for (final id in selected ?? keys(ns)) {
      if (after != null && id.compareTo(after) <= 0) continue;
      final row = value(ns, id) as Document;
      if (building != null) {
        final token = row[building.$3];
        if (token is String) filter!.probe(token, insert: true);
      }
      if (predicates.every(
        (test) => _matches(row[test.$1], test.$2, test.$3),
      )) {
        if (agg != null) {
          final v = row[request['field']];
          if (v == null) continue;
          if (distinct != null) {
            distinct.add(v);
            continue;
          }
          count++;
          if (agg == 'count') continue;
          if (v is! num) throw ArgumentError('Numeric field required');
          total = switch (agg) {
            'min' => total == null || v < total ? v : total,
            'max' => total == null || v > total ? v : total,
            _ => (total ?? 0) + v,
          };
        } else {
          final item = <String, dynamic>{'k': id, 'v': row};
          if (ordered) {
            matches.add(item);
            if (matches.length >= capacity) {
              building = null;
              break;
            }
          } else if (capacity > 0 &&
              (best.length < capacity || compare(item, best.last) < 0)) {
            best.add(item);
            if (best.length > capacity) best.remove(best.last);
          }
        }
      }
    }
    if (distinct != null) {
      return [
        {'value': distinct.estimate()},
      ];
    }
    if (agg != null) {
      return [
        {
          'value': agg == 'count'
              ? count
              : agg == 'avg' && count > 0
              ? total! / count
              : total,
        },
      ];
    }
    if (building != null) filter!.source = building;
    final page = (ordered ? matches : best)
        .skip(request['offset'] as int)
        .take(request['limit'] as int);
    final projection = request['projection'] as List<String>?;
    if (projection == null) return page.toList();
    return [
      for (final row in page)
        {for (final field in projection) field: (row['v'] as Document)[field]},
    ];
  }
}
