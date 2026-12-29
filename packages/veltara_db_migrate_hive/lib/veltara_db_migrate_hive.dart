import 'dart:io';
import 'package:hive/hive.dart';
import 'package:veltara_db/veltara_db.dart';

/// Pause source writes until this call completes.
Future<ImportSnapshot> captureBox<T>(
  Box<T> box,
  File snapshot, {
  required Object? Function(T?) convert,
}) {
  Stream<(String, Object?)> rows() async* {
    for (final key in box.keys) {
      yield ('${key is int ? 'i' : 's'}:$key', convert(box.get(key)));
    }
  }

  return ImportSnapshot.capture(snapshot, rows());
}
