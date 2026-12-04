/// Auth-token storage (M-02, Dec 2026).
///
/// The login JWT used to live as a plain-text file
/// (`qalamix_auth_token.txt`, written by [QalamixFlagStore]) in the
/// app documents directory — readable by `adb backup` (backup was
/// allowed by default) or on a rooted device. It now lives in the
/// platform keystore-backed store ([FlutterSecureStorage] — AndroidX
/// EncryptedSharedPreferences), so the token is encrypted at rest
/// and never lands in a backup.
///
/// The abstraction exists so tests can inject an in-memory store:
/// production uses [QalamixSecureTokenStore], tests use
/// [QalamixMemoryTokenStore]. Nothing else in the app changes — the
/// other flag files (theme, caches, user JSON) stay where they are.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Storage key for the JWT inside secure storage.
const String qalamixAuthTokenKey = 'qalamix_auth_token';

/// Minimal token store: read / write / delete. Never throws — every
/// failure is swallowed to null / no-op so a broken store can never
/// crash the app (the session just looks logged out).
abstract class QalamixTokenStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> delete();
}

/// Production implementation: Android Keystore-backed secure storage.
class QalamixSecureTokenStore implements QalamixTokenStore {
  const QalamixSecureTokenStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() async {
    try {
      final value = await _storage.read(key: qalamixAuthTokenKey);
      return value == null || value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String token) async {
    try {
      await _storage.write(key: qalamixAuthTokenKey, value: token);
    } catch (_) {}
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: qalamixAuthTokenKey);
    } catch (_) {}
  }
}

/// In-memory implementation for tests (and nothing else).
class QalamixMemoryTokenStore implements QalamixTokenStore {
  String? _token;

  @override
  Future<String?> read() async => _token;

  @override
  Future<void> write(String token) async {
    _token = token;
  }

  @override
  Future<void> delete() async {
    _token = null;
  }
}
