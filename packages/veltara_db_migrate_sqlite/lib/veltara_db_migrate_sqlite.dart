import 'dart:io';
import 'package:sqlite3/sqlite3.dart';
import 'package:veltara_db/veltara_db.dart';

/// Capture a read-only SQLite transaction. Supply a stable unique key.
Future<ImportSnapshot> captureTable(
  File source,
  File snapshot, {
  required String table,
  required String key,
  Document Function(Document)? convert,
}) async {
  final db = sqlite3.open(source.path, mode: OpenMode.readOnly);
  String quote(String id) => '"${id.replaceAll('"', '""')}"';
  try {
    db.execute('BEGIN');
    Stream<(String, Object?)> rows() async* {
      final query = db.prepare(
        'SELECT * FROM ${quote(table)} ORDER BY ${quote(key)}',
      );
      try {
        final cursor = query.selectCursor();
        while (cursor.moveNext()) {
          final doc = Document.from(cursor.current);
          if (doc[key] == null) throw FormatException('Missing key');
          yield (doc[key].toString(), convert?.call(doc) ?? doc);
        }
      } finally {
        query.dispose();
      }
    }

    return await ImportSnapshot.capture(snapshot, rows());
  } finally {
    db.dispose();
  }
}
