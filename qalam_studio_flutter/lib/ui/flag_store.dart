import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Tiny flag-file store shared by the v3 mockup widgets.
///
/// Same mechanism the app already uses in `main.dart`
/// (`qalamix_true_black.txt` / `qalamix_theme_mode.txt`): one plain text
/// file per flag inside the app documents directory. No new packages,
/// no SharedPreferences — the coordinator never has to learn a second
/// persistence style. Every call is best-effort and never throws.
class QalamixFlagStore {
  const QalamixFlagStore._();

  static Future<String?> read(String fileName) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, fileName));
      if (!file.existsSync()) return null;
      return file.readAsStringSync().trim();
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String fileName, String value) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, fileName));
      await file.writeAsString(value);
    } catch (_) {}
  }

  /// Deletes a flag file if it exists. Best-effort, never throws.
  /// Added for the M-02 token migration (Dec 2026): the legacy
  /// plain-text token file is deleted once its value has moved into
  /// secure storage.
  static Future<void> delete(String fileName) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, fileName));
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  static Future<int> readInt(String fileName) async {
    final raw = await read(fileName);
    return int.tryParse(raw ?? '') ?? 0;
  }

  static Future<void> writeInt(String fileName, int value) async {
    await write(fileName, value.toString());
  }

  static Future<bool> readBool(String fileName) async {
    final raw = await read(fileName);
    return raw == 'true';
  }

  static Future<void> writeBool(String fileName, bool value) async {
    await write(fileName, value ? 'true' : 'false');
  }

  /// Reads a comma-separated list flag (favourites, recents, …).
  static Future<List<String>> readList(String fileName) async {
    final raw = await read(fileName);
    if (raw == null || raw.isEmpty) return <String>[];
    return raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static Future<void> writeList(String fileName, List<String> values) async {
    await write(fileName, values.join(','));
  }
}
