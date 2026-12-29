import 'package:flutter/widgets.dart';
import 'package:veltara_db/veltara_db.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await Veltara.open(name: 'example');
  try {
    await db.transaction((batch) {
      batch.put(db.kv, 'theme', 'dark');
      batch.put(db.json, 'profile', {'name': 'Ada'});
    });
    final theme = await db.kv.get('theme');
    runApp(Text('Theme: $theme', textDirection: TextDirection.ltr));
  } finally {
    await db.close();
  }
}
