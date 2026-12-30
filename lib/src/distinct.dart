part of '../veltara_db.dart';

// Classic HyperLogLog with linear counting for small cardinalities.
// Registers are local to one query, never persisted or used for exact counts.
class _Distinct {
  static const _p = 12;
  static const _m = 1 << _p;
  final _ranks = Uint8List(_m);

  void add(Object value) {
    // Preserve scalar types and normalize integral doubles, including -0.0.
    if (value is double && value.toInt() == value) value = value.toInt();
    if (value is! num && value is! String && value is! bool) {
      throw ArgumentError('Distinct estimates require scalar fields');
    }
    final input = jsonEncode(value);
    // 64-bit FNV-1a over UTF-16 units, then avalanche the high and low bits.
    var hash = 0xcbf29ce484222325;
    for (var i = 0; i < input.length; i++) {
      hash = (hash ^ input.codeUnitAt(i)) * 0x100000001b3;
    }
    hash = (hash ^ (hash >>> 33)) * 0xff51afd7ed558ccd;
    hash = (hash ^ (hash >>> 33)) * 0xc4ceb9fe1a85ec53;
    hash ^= hash >>> 33;
    final bucket = hash & (_m - 1);
    final rank = 65 - _p - (hash >>> _p).bitLength;
    if (rank > _ranks[bucket]) _ranks[bucket] = rank;
  }

  int estimate() {
    var empty = 0;
    var sum = 0.0;
    for (final rank in _ranks) {
      if (rank == 0) empty++;
      sum += 1 / (1 << rank);
    }
    final estimate = 0.7213 / (1 + 1.079 / _m) * _m * _m / sum;
    if (empty > 0 && estimate <= 2.5 * _m) {
      return (_m * log(_m / empty)).round();
    }
    return estimate.round();
  }
}
