/// Qalamix online session: auth state, server lists, on-device cache.
///
/// One singleton ([QalamixSession.instance]) owned by the app. It
/// mirrors the existing app conventions on purpose:
///
/// * The JWT lives in Keystore-backed secure storage
///   ([QalamixTokenStore], `qalamix_auth_token`) — NOT in a plain
///   file. (M-02, Dec 2026: the token used to be
///   `qalamix_auth_token.txt` in the documents directory, readable
///   via `adb backup`; the first launch after this change migrates
///   that file into secure storage and deletes it.) The cached user
///   JSON and the server lists still live in the app-private
///   documents directory as plain flag files, exactly like
///   `qalamix_theme_mode.txt` / `qalamix_true_black.txt` in main.dart.
///   No new dependency for those (flutter_secure_storage is only
///   for the token); the files live in app-private storage no other
///   app can read, and backups are now disabled (see
///   AndroidManifest `allowBackup="false"`).
/// * Server lists (announcements / templates / stickers) are cached
///   as JSON in the same place, so the app keeps showing the last
///   known lists offline and falls back to the bundled templates and
///   stickers when the server list is empty.
/// * Downloaded template / sticker files are cached under
///   `<docs>/qalamix_online/` — app-private storage, never the
///   gallery or Downloads, and never shared out of the app. Template
///   files are additionally stored XOR-obfuscated (see
///   [qalamixObfuscateBytes]) under non-obvious names with no
///   extension, and de-obfuscated only in memory when used. This is
///   the template-protection rule (3 Dec): a premium template reaches
///   only a logged-in premium user, over a short-lived signed link,
///   and stays inside private storage, obfuscated. (No protection is
///   absolute — a screenshot is always possible — but extraction of
///   the files themselves is made as hard as reasonably possible.)
///   On logout the downloaded files are deleted; they re-download
///   after the next login.
///
/// Offline / logged-out behaviour is deliberately unchanged: if the
/// token cannot be validated (no network, or no login at all) the
/// session simply reports "not premium" and the app behaves exactly
/// as it does today — nothing the user had is locked away.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../ui/flag_store.dart';
import 'qalamix_api.dart';
import 'qalamix_token_store.dart';

/// Legacy plain-text token file (pre-M-02). Kept only for the
/// one-time migration in [QalamixSession.restore]: if it exists, its
/// value is moved into secure storage and the file is deleted.
const String _tokenFile = 'qalamix_auth_token.txt';
const String _userFile = 'qalamix_auth_user.json';
const String _announcementsCacheFile = 'qalamix_online_announcements.json';
const String _templatesCacheFile = 'qalamix_online_templates.json';
const String _stickersCacheFile = 'qalamix_online_stickers.json';

/// File-name safe version of a server id (cache file names).
String qalamixSafeId(String id) =>
    id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

/// Obfuscation for downloaded template files (premium-template
/// protection, 3 Dec).
///
/// Template files are stored XOR-obfuscated with a per-template key
/// (a fixed salt + the template id), under a non-obvious name with no
/// extension, in app-private storage. De-obfuscation happens only in
/// memory when the file is used ([QalamixSession.readTemplateBytes]).
/// This is obfuscation, not encryption: it stops casual copying and
/// extraction of the catalog files, not a determined reverse-engineer
/// holding the app binary — and nothing stops a screenshot. The
/// signed download link itself is never stored, logged or shared,
/// only the downloaded bytes. See the PR description for the honest
/// caveat in full.
const String _qalamixObfuscationSalt = 'qalamix-online-v1';

List<int> _qalamixXor(List<int> bytes, String templateId) {
  final key = utf8.encode('$_qalamixObfuscationSalt:$templateId');
  final out = List<int>.filled(bytes.length, 0);
  for (var i = 0; i < bytes.length; i++) {
    out[i] = bytes[i] ^ key[i % key.length];
  }
  return out;
}

/// Obfuscates template bytes before writing them to disk.
List<int> qalamixObfuscateBytes(List<int> bytes, String templateId) =>
    _qalamixXor(bytes, templateId);

/// Reverses [qalamixObfuscateBytes] in memory (XOR is symmetric).
List<int> qalamixDeobfuscateBytes(List<int> bytes, String templateId) =>
    _qalamixXor(bytes, templateId);

class QalamixSession {
  QalamixSession._({QalamixApi? api, QalamixTokenStore? tokenStore})
      : _api = api ?? QalamixApi(),
        _tokenStore = tokenStore ?? const QalamixSecureTokenStore();

  static final QalamixSession instance = QalamixSession._();

  /// Test seam: replace the API client (and its transport) — and,
  /// optionally, the token store (an in-memory store keeps tests
  /// off the platform secure-storage channel).
  @visibleForTesting
  static QalamixSession testInstance(
    QalamixApi api, {
    QalamixTokenStore? tokenStore,
  }) =>
      QalamixSession._(api: api, tokenStore: tokenStore);

  final QalamixApi _api;

  /// Where the JWT lives (secure storage in production).
  final QalamixTokenStore _tokenStore;

  /// Current user, or null when logged out. Listen to this (like
  /// `appThemeMode`) and rebuild the bits that show account state.
  final ValueNotifier<QalamixUser?> user = ValueNotifier<QalamixUser?>(null);

  /// Bumped after every online-data refresh (lists fetched or cache
  /// loaded), so the Home / Templates views can rebuild.
  final ValueNotifier<int> onlineDataVersion = ValueNotifier<int>(0);

  String? _token;

  /// Raw stored token (null when logged out). Only the download calls
  /// need it; UI code should use [user] / [isPremium].
  String? get token => _token;

  bool get isLoggedIn => user.value != null;

  /// True only when a logged-in user's server premium flag is active
  /// (and not expired). Offline or logged out → false, which is
  /// exactly the app's current behaviour (paywall preview, no locks
  /// added anywhere).
  bool get isPremium => user.value?.isPremiumActive ?? false;

  /// Last known announcements (cached on disk, empty when never
  /// fetched). Newest first when the server sends them that way.
  List<QalamixAnnouncement> announcements = <QalamixAnnouncement>[];

  /// Last known server templates (cached on disk).
  List<QalamixRemoteTemplate> remoteTemplates = <QalamixRemoteTemplate>[];

  /// Last known server stickers (cached on disk).
  List<QalamixRemoteSticker> remoteStickers = <QalamixRemoteSticker>[];

  /// Restores the session on app start: reads the stored token and
  /// cached lists, validates the token with /me when online, then
  /// refreshes the lists in the background. Never throws.
  ///
  /// One-time migration (M-02): if no token is in secure storage
  /// yet but the legacy plain-text file still exists, its value is
  /// moved into secure storage and the file is deleted.
  Future<void> restore() async {
    await _loadCachedLists();
    var storedToken = await _tokenStore.read();
    if (storedToken == null || storedToken.isEmpty) {
      final legacy = await QalamixFlagStore.read(_tokenFile);
      if (legacy != null && legacy.isNotEmpty) {
        storedToken = legacy;
        await _tokenStore.write(legacy);
        await QalamixFlagStore.delete(_tokenFile);
      }
    }
    if (storedToken == null || storedToken.isEmpty) {
      return;
    }
    _token = storedToken;
    final cachedUser = await QalamixFlagStore.read(_userFile);
    if (cachedUser != null && cachedUser.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedUser);
        if (decoded is Map<String, dynamic>) {
          user.value = QalamixUser.fromJson(decoded);
        }
      } catch (_) {}
    }
    try {
      final fresh = await _api.me(storedToken);
      user.value = fresh;
      await QalamixFlagStore.write(_userFile, jsonEncode(fresh.toJson()));
    } on QalamixApiException catch (e) {
      // 401/403 means the token is dead — log out quietly. Any other
      // failure is just "offline": keep the cached user so nothing
      // the user had disappears while the network is gone.
      if (e.statusCode == 401 || e.statusCode == 403) {
        await logout();
      }
    } catch (_) {}
    unawaited(refreshOnlineData());
  }

  /// Fetches announcements / templates / stickers from the server and
  /// caches them. Each list is independent — one failing does not
  /// wipe the others. Never throws; returns true if anything changed.
  Future<bool> refreshOnlineData() async {
    var changed = false;
    try {
      final fresh = await _api.announcements();
      announcements = fresh;
      await QalamixFlagStore.write(
        _announcementsCacheFile,
        jsonEncode(fresh.map((a) => a.toJson()).toList()),
      );
      changed = true;
    } catch (_) {}
    try {
      final fresh = await _api.templates();
      remoteTemplates = fresh;
      await QalamixFlagStore.write(
        _templatesCacheFile,
        jsonEncode(fresh.map((t) => t.toJson()).toList()),
      );
      changed = true;
    } catch (_) {}
    try {
      final fresh = await _api.stickers();
      remoteStickers = fresh;
      await QalamixFlagStore.write(
        _stickersCacheFile,
        jsonEncode(fresh.map((s) => s.toJson()).toList()),
      );
      changed = true;
    } catch (_) {}
    if (changed) onlineDataVersion.value++;
    return changed;
  }

  Future<void> _loadCachedLists() async {
    final rawAnnouncements =
        await QalamixFlagStore.read(_announcementsCacheFile);
    if (rawAnnouncements != null && rawAnnouncements.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAnnouncements);
        if (decoded is List) {
          announcements = decoded
              .whereType<Map<String, dynamic>>()
              .map(QalamixAnnouncement.fromJson)
              .toList();
        }
      } catch (_) {}
    }
    final rawTemplates = await QalamixFlagStore.read(_templatesCacheFile);
    if (rawTemplates != null && rawTemplates.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTemplates);
        if (decoded is List) {
          remoteTemplates = decoded
              .whereType<Map<String, dynamic>>()
              .map(QalamixRemoteTemplate.fromJson)
              .where((t) => t.enabled)
              .toList();
        }
      } catch (_) {}
    }
    final rawStickers = await QalamixFlagStore.read(_stickersCacheFile);
    if (rawStickers != null && rawStickers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawStickers);
        if (decoded is List) {
          remoteStickers = decoded
              .whereType<Map<String, dynamic>>()
              .map(QalamixRemoteSticker.fromJson)
              .where((s) => s.enabled)
              .toList();
        }
      } catch (_) {}
    }
  }

  /// Registers a new account and stores the session.
  Future<void> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final result = await _api.register(
      name: name,
      email: email,
      password: password,
    );
    await _storeSession(result);
  }

  /// Logs in and stores the session.
  Future<void> login({
    required String email,
    required String password,
  }) async {
    final result = await _api.login(email: email, password: password);
    await _storeSession(result);
  }

  Future<void> _storeSession(QalamixAuthResult result) async {
    _token = result.token;
    user.value = result.user;
    await _tokenStore.write(result.token);
    await QalamixFlagStore.write(
      _userFile,
      jsonEncode(result.user.toJson()),
    );
    unawaited(refreshOnlineData());
  }

  /// Logs out: clears the token and user, and deletes downloaded
  /// template / sticker files so a premium file never lingers on the
  /// device after the account that unlocked it is gone. Cached lists
  /// (metadata only) stay — premium entries in them are still gated
  /// by [isPremium] at tap time.
  Future<void> logout() async {
    _token = null;
    user.value = null;
    await _tokenStore.delete();
    // Belt and braces: a legacy plain-text token file (pre-M-02)
    // must not survive a logout either.
    await QalamixFlagStore.delete(_tokenFile);
    await QalamixFlagStore.write(_userFile, '');
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docsDir.path, 'qalamix_online'));
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  /// Private cache dir for downloaded online files.
  Future<Directory> _onlineDir(String kind) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docsDir.path, 'qalamix_online', kind));
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  /// File a downloaded template is cached under, if present.
  Future<File?> cachedTemplateFile(QalamixRemoteTemplate template) async {
    final dir = await _onlineDir('templates');
    final file = File(p.join(dir.path, qalamixSafeId(template.id)));
    return file.existsSync() ? file : null;
  }

  /// Downloads a template file on demand (or returns the cached copy).
  /// Free templates download straight from `fileUrl`; premium ones
  /// go through the signed-URL flow (GET `fileUrl` with the user's
  /// Bearer token, then GET the signed link with no auth). The file
  /// lands in app-private storage, XOR-obfuscated (see
  /// [qalamixObfuscateBytes]) under a non-obvious name with no
  /// extension — the bytes on disk are never the plain template file
  /// — and is never shared, exported or saved to the gallery.
  ///
  /// Premium gate, enforced in the download flow itself (not just
  /// the UI): a premium template is never served — from cache or
  /// network — to a non-premium session, not even a copy downloaded
  /// while premium was active. The API enforces the same check
  /// server-side (403 without a premium token).
  Future<File> downloadTemplateFile(QalamixRemoteTemplate template) async {
    if (template.isPremium && !isPremium) {
      throw const QalamixApiException(
        'This template needs Qalamix PRO.',
      );
    }
    final cached = await cachedTemplateFile(template);
    if (cached != null) return cached;
    final bytes = await _api.downloadTemplate(template, token: _token);
    final dir = await _onlineDir('templates');
    final file = File(p.join(dir.path, qalamixSafeId(template.id)));
    await file.writeAsBytes(qalamixObfuscateBytes(bytes, template.id));
    return file;
  }

  /// Reads a downloaded template's bytes, de-obfuscated in memory.
  /// Downloads first when not cached yet (the same premium gate
  /// applies). The plain bytes only ever exist in memory — this
  /// method never writes them back to disk.
  Future<List<int>> readTemplateBytes(QalamixRemoteTemplate template) async {
    final file = await downloadTemplateFile(template);
    final stored = await file.readAsBytes();
    return qalamixDeobfuscateBytes(stored, template.id);
  }

  /// File a cached template design JSON lives under (same
  /// `templates` area as the downloaded file, distinct name).
  /// The JSON is stored XOR-obfuscated like the template file
  /// itself, so a premium design is no easier to lift off disk
  /// than the file it describes; it is de-obfuscated only in
  /// memory when read.
  File _templateDesignFile(Directory dir, QalamixRemoteTemplate template) =>
      File(p.join(dir.path, '${qalamixSafeId(template.id)}.design'));

  /// Fetches a template's layered design JSON (GET
  /// /api/qalamix/templates/:id/design), cached on disk next to the
  /// downloaded template file so a re-open is instant. A cached
  /// copy is used when it parses as a usable design; a stale or
  /// missing cache just refetches from the network.
  ///
  /// Premium gate, enforced exactly like [downloadTemplateFile]
  /// (and before any cache or network use): a premium design is
  /// never served — from cache or network — to a non-premium
  /// session. Any other failure (offline, bad payload, corrupt
  /// cache) returns null instead of throwing, so the caller can
  /// fall back to the flat raster open. Never crashes.
  Future<Map<String, dynamic>?> fetchTemplateDesign(
    QalamixRemoteTemplate template,
  ) async {
    if (template.isPremium && !isPremium) {
      throw const QalamixApiException(
        'This template needs Qalamix PRO.',
      );
    }
    try {
      final dir = await _onlineDir('templates');
      final file = _templateDesignFile(dir, template);
      if (file.existsSync()) {
        try {
          final stored = await file.readAsBytes();
          final text = utf8.decode(qalamixDeobfuscateBytes(
            stored,
            template.id,
          ));
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic> &&
              qalamixIsTemplateDesignJson(decoded)) {
            return decoded;
          }
        } catch (_) {}
        // Stale / corrupt cache: drop it and refetch below.
        try {
          await file.delete();
        } catch (_) {}
      }
      final design = await _api.templateDesign(template, token: _token);
      try {
        final bytes = utf8.encode(jsonEncode(design));
        await file.writeAsBytes(
          qalamixObfuscateBytes(bytes, template.id),
        );
      } catch (_) {}
      return design;
    } catch (_) {
      return null;
    }
  }

  /// File a downloaded sticker is cached under, if present.
  Future<File?> cachedStickerFile(QalamixRemoteSticker sticker) async {
    final dir = await _onlineDir('stickers');
    final file = File(p.join(dir.path, qalamixSafeId(sticker.id)));
    return file.existsSync() ? file : null;
  }

  /// Downloads a sticker file on demand (or returns the cached copy).
  /// Sticker packs are free: the file downloads straight from
  /// `fileUrl` with no auth.
  Future<File> downloadStickerFile(QalamixRemoteSticker sticker) async {
    final cached = await cachedStickerFile(sticker);
    if (cached != null) return cached;
    final bytes = await _api.downloadSticker(sticker, token: _token);
    final dir = await _onlineDir('stickers');
    final file = File(p.join(dir.path, qalamixSafeId(sticker.id)));
    await file.writeAsBytes(bytes);
    return file;
  }
}
