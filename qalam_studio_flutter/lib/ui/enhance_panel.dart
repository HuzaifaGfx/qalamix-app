/// Saved Looks store + Enhance modes (Phase E: the `EnhancePanel`
/// widget was deleted — the Looks sheet (`looks_sheet.dart`) owns the
/// Enhance UI now; this file keeps only what it still uses).
///
/// `EnhanceMode` (Auto / Vivid / Soft) is the Enhance choice the Looks
/// sheet reports; `SavedLook` + `SavedLooksStore` read/list/delete the
/// `qalamix_look_<name>.json` files in the app documents directory —
/// one file per saved Look (the layer's [FilterSettings] as JSON).
/// Every call is best-effort and never throws.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/design_project.dart';

enum EnhanceMode { auto, vivid, soft }

/// One saved Look: a name and the [FilterSettings] grade saved under it.
class SavedLook {
  const SavedLook({required this.name, required this.filters});

  /// Display name — the safe file-name form (`qalamix_look_<name>.json`
  /// with the prefix/suffix stripped). Non-alphanumeric characters were
  /// replaced with `_` when the Look was saved, so this is approximate.
  final String name;

  final FilterSettings filters;
}

/// Reads/writes the saved-Looks files in the app documents directory.
///
/// File layout (shared with the coordinator's save path — the coordinator
/// writes via `QalamixFlagStore.write`, this store only reads/lists):
/// one `qalamix_look_<safe>.json` file per Look, where `<safe>` is the
/// name with `[^A-Za-z0-9_-]` replaced by `_`, containing the
/// [FilterSettings] JSON. Every call is best-effort and never throws.
class SavedLooksStore {
  const SavedLooksStore._();

  static const String _prefix = 'qalamix_look_';
  static const String _suffix = '.json';

  /// The file name for a Look name — the same rule the coordinator uses
  /// when saving, so list/save/delete always agree.
  static String fileNameFor(String name) {
    final safe = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return '$_prefix$safe$_suffix';
  }

  /// All saved Looks, newest file first. Files that fail to decode are
  /// skipped (a half-written Look never breaks the list).
  static Future<List<SavedLook>> list() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final dir = Directory(docsDir.path);
      if (!dir.existsSync()) return <SavedLook>[];
      final files = dir.listSync().whereType<File>().where((f) {
        final base = p.basename(f.path);
        return base.startsWith(_prefix) && base.endsWith(_suffix);
      }).toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      final looks = <SavedLook>[];
      for (final file in files) {
        try {
          final raw = file.readAsStringSync();
          final map = jsonDecode(raw) as Map<String, dynamic>;
          final base = p.basename(file.path);
          final name =
              base.substring(_prefix.length, base.length - _suffix.length);
          if (name.isEmpty) continue;
          looks.add(
            SavedLook(name: name, filters: FilterSettings.fromJson(map)),
          );
        } catch (_) {
          // Skip a single bad file; the rest of the list still shows.
        }
      }
      return looks;
    } catch (_) {
      return <SavedLook>[];
    }
  }

  /// Deletes one saved Look file. Returns true when a file was removed.
  static Future<bool> delete(SavedLook look) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, fileNameFor(look.name)));
      if (!file.existsSync()) return false;
      await file.delete();
      return true;
    } catch (_) {
      return false;
    }
  }
}
