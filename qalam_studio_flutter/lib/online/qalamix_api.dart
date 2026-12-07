/// Qalamix online API client (Contabo backend).
///
/// Talks to https://api.traceverisys.com/api/qalamix over `dart:io`
/// HttpClient — no new pub dependency, so the APK gains no weight.
/// Every response is parsed defensively with manual `fromJson`
/// factories (same house pattern as the rest of the app); nothing here
/// throws on a malformed payload, it throws [QalamixApiException]
/// with a human-readable message instead.
///
/// Transport security (M-03, Dec 2026): every request uses a
/// certificate-pinned HttpClient ([qalamixNewPinnedHttpClient]) whose
/// trust store holds ONLY the Let's Encrypt CAs that serve the API,
/// plus an SPKI check on presented certificates. See
/// `qalamix_pinning.dart` for the pins and the rotation notes.
///
/// The backend is built in parallel — this client codes against the
/// agreed contract, it does not assume any endpoint is live yet.
/// All calls are best-effort from the caller's side: the app works
/// fully offline and treats the server as an enhancement, never a
/// requirement (see [QalamixSession]).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'qalamix_pinning.dart';

/// Base URL of the Qalamix backend (no trailing slash).
const String qalamixApiBaseUrl = 'https://api.traceverisys.com';

/// Error thrown for API failures: non-2xx status, a timeout, or a
/// payload that does not match the contract. [message] is safe to show
/// to the user; [statusCode] is null for transport errors.
class QalamixApiException implements Exception {
  const QalamixApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'QalamixApiException($statusCode): $message';
}

/// One function call the AI chat model wants the app to run
/// (POST /api/qalamix/ai/chat response field `functionCalls`).
class AiFunctionCall {
  const AiFunctionCall({
    required this.name,
    required this.args,
    this.thoughtSignature,
  });

  factory AiFunctionCall.fromJson(Map<String, dynamic> json) {
    final args = json['args'];
    // The backend forwards the model's thought signature under the
    // snake_case key `thought_signature` (Gemini's own field name);
    // accept the camelCase spelling too, for tolerance.
    final sig = json['thought_signature'] ?? json['thoughtSignature'];
    return AiFunctionCall(
      name: json['name']?.toString() ?? '',
      args: args is Map<String, dynamic>
          ? args
          : <String, dynamic>{},
      thoughtSignature: sig is String && sig.isNotEmpty ? sig : null,
    );
  }

  /// Tool name, e.g. `removeBackground`. Must match a tool in the
  /// app's [AiToolRegistry] (see `lib/engine/ai_tools.dart`); the
  /// backend owns the matching declarations.
  final String name;

  /// Tool arguments as decoded from the model's JSON.
  final Map<String, dynamic> args;

  /// The model's thought signature for this call (Gemini 3): the
  /// backend returns it with the call and the app must send it back
  /// with the matching `functionCall` history entry, or the model
  /// rejects the follow-up. Null when the backend did not send one
  /// (older backend) — the call still works, only the signature is
  /// missing. See F2 in the AI Chat audit report.
  final String? thoughtSignature;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'args': args,
        if (thoughtSignature != null)
          'thought_signature': thoughtSignature,
      };

  /// The history part for this call: `{name, args, thought_signature?}`
  /// — what the backend stores as a `functionCall` entry on a model
  /// turn (see `ai_chat_screen.dart`, F2). The key is snake_case:
  /// that is the field name the backend (and Gemini) use.
  Map<String, dynamic> toHistoryPart() => <String, dynamic>{
        'name': name,
        'args': args,
        if (thoughtSignature != null)
          'thought_signature': thoughtSignature,
      };
}

/// One FAQ entry, served by the backend (GET /api/qalamix/ai/faqs)
/// and managed from the admin panel. Never hardcoded in the app:
/// the list is pulled from the server and cached on disk (see
/// `AiChatScreen`), so it still shows offline.
class AiFaq {
  const AiFaq({required this.id, required this.question, required this.answer});

  factory AiFaq.fromJson(Map<String, dynamic> json) {
    return AiFaq(
      id: json['id']?.toString() ?? '',
      question: json['question']?.toString() ?? '',
      answer: json['answer']?.toString() ?? '',
    );
  }

  final String id;
  final String question;
  final String answer;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'question': question,
        'answer': answer,
      };
}

/// One AI chat reply: the model's text plus any function calls it
/// wants the app to run before answering.
class AiChatReply {
  const AiChatReply({
    required this.reply,
    this.functionCalls = const [],
    this.fromFaq = false,
    this.remainingUses,
    this.dailyLimit,
  });

  factory AiChatReply.fromJson(Map<String, dynamic> json) {
    final reply = json['reply']?.toString() ?? '';
    final calls = json['functionCalls'];
    final parsed = <AiFunctionCall>[];
    if (calls is List) {
      for (final call in calls) {
        if (call is Map<String, dynamic>) {
          final parsedCall = AiFunctionCall.fromJson(call);
          if (parsedCall.name.isNotEmpty) parsed.add(parsedCall);
        }
      }
    }
    int? asInt(dynamic v) => v is num ? v.toInt() : null;
    return AiChatReply(
      reply: reply,
      functionCalls: parsed,
      fromFaq: json['fromFaq'] == true || json['source'] == 'faq',
      remainingUses: asInt(json['remaining']),
      dailyLimit: asInt(json['limit']),
    );
  }

  /// The model's reply text (may be empty when it only calls tools).
  final String reply;

  /// True when the backend says this reply came from the FAQ list
  /// (response flag `fromFaq: true` or `source: 'faq'`) rather than
  /// the model — the chat screen shows an "FAQ" label on it.
  final bool fromFaq;

  /// Tools to run, in order. After running them the app sends the
  /// results back as `function` history entries and asks for the
  /// final reply.
  final List<AiFunctionCall> functionCalls;

  /// AI uses left today (free 10/day, premium 50/day), as reported
  /// by the backend in the chat response (`remaining`). Null when
  /// the backend did not send it (e.g. an FAQ answer). The chat
  /// screen shows it so the user can see the quota draining.
  final int? remainingUses;

  /// The user's daily AI limit, as reported by the backend (`limit`).
  final int? dailyLimit;
}

/// Minimal transport so tests can inject a fake without a socket.
/// The production implementation is [_HttpClientTransport].
abstract class QalamixTransport {
  /// JSON request. Returns (statusCode, decoded body as text).
  ///
  /// [responseTimeout] caps how long to wait for the response after the
  /// request is sent; null means the transport default (20s). AI chat
  /// passes 120s because the backend waits on the model.
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  });

  /// Binary download. Returns (statusCode, bytes).
  Future<(int, List<int>)> download(
    Uri uri, {
    Map<String, String>? headers,
  });

  /// Multipart image upload (one file field). Returns (statusCode,
  /// response bytes). Used by the AI image endpoints, whose response
  /// is image bytes, not JSON.
  ///
  /// [fields] adds plain-text multipart fields before the file part
  /// (the backend reads e.g. `turnId` / `fromChat` for chat-driven
  /// image calls, F9).
  Future<(int, List<int>)> upload(
    Uri uri, {
    Map<String, String>? headers,
    required String fieldName,
    required String fileName,
    required List<int> bytes,
    Map<String, String>? fields,
  });
}

class _HttpClientTransport implements QalamixTransport {
  @override
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  }) async {
    final client = qalamixNewPinnedHttpClient();
    try {
      final req = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 15));
      headers?.forEach(req.headers.set);
      if (body != null) req.write(body);
      final res = await req
          .close()
          .timeout(responseTimeout ?? const Duration(seconds: 20));
      final text = await res.transform(utf8.decoder).join();
      return (res.statusCode, text);
    } finally {
      client.close();
    }
  }

  @override
  Future<(int, List<int>)> download(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    final client = qalamixNewPinnedHttpClient();
    try {
      final req = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      headers?.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 60));
      final bytes = await res.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      return (res.statusCode, bytes);
    } finally {
      client.close();
    }
  }

  @override
  Future<(int, List<int>)> upload(
    Uri uri, {
    Map<String, String>? headers,
    required String fieldName,
    required String fileName,
    required List<int> bytes,
    Map<String, String>? fields,
  }) async {
    // Hand-built multipart body — no new pub dependency, so the APK
    // gains no weight. AI generation is slow: generous timeouts.
    final boundary =
        '----qalamix${DateTime.now().microsecondsSinceEpoch}';
    final parts = <int>[];
    // Plain-text fields first (e.g. turnId / fromChat for chat-driven
    // image calls, F9) — the backend reads them from the multipart
    // body, not from the query string.
    if (fields != null) {
      for (final entry in fields.entries) {
        parts.addAll(utf8.encode(
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="${entry.key}"\r\n\r\n'
          '${entry.value}\r\n',
        ));
      }
    }
    final header = utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="$fieldName"; '
      'filename="$fileName"\r\n'
      'Content-Type: image/png\r\n\r\n',
    );
    final footer = utf8.encode('\r\n--$boundary--\r\n');
    final body = <int>[
      ...parts,
      ...header,
      ...bytes,
      ...footer,
    ];
    final client = qalamixNewPinnedHttpClient();
    try {
      final req = await client
          .postUrl(uri)
          .timeout(const Duration(seconds: 30));
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      );
      req.headers.set(HttpHeaders.contentLengthHeader, body.length);
      headers?.forEach(req.headers.set);
      req.add(body);
      final res = await req.close().timeout(const Duration(seconds: 120));
      final resBytes = await res.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      return (res.statusCode, resBytes);
    } finally {
      client.close();
    }
  }
}

/// Logged-in user, as returned by /auth/* and /me.
class QalamixUser {
  const QalamixUser({
    required this.id,
    required this.name,
    required this.email,
    required this.premium,
    this.premiumUntil,
  });

  factory QalamixUser.fromJson(Map<String, dynamic> json) {
    return QalamixUser(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      premium: json['premium'] == true,
      premiumUntil: json['premiumUntil'] == null
          ? null
          : DateTime.tryParse(json['premiumUntil'].toString()),
    );
  }

  final String id;
  final String name;
  final String email;

  /// Server premium flag.
  final bool premium;

  /// When premium lapses, or null for a non-expiring grant.
  final DateTime? premiumUntil;

  /// True only while the server flag is set AND the grant has not
  /// expired. A premium user whose grant lapsed is a free user.
  bool get isPremiumActive {
    if (!premium) return false;
    final until = premiumUntil;
    if (until == null) return true;
    return until.isAfter(DateTime.now());
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'email': email,
        'premium': premium,
        if (premiumUntil != null)
          'premiumUntil': premiumUntil!.toIso8601String(),
      };

  @override
  String toString() => 'QalamixUser($email, premium=$premium)';
}

/// Result of a successful register / login call.
class QalamixAuthResult {
  const QalamixAuthResult({required this.token, required this.user});

  factory QalamixAuthResult.fromJson(Map<String, dynamic> json) {
    final userJson = json['user'];
    return QalamixAuthResult(
      token: json['token']?.toString() ?? '',
      user: userJson is Map<String, dynamic>
          ? QalamixUser.fromJson(userJson)
          : const QalamixUser(id: '', name: '', email: '', premium: false),
    );
  }

  final String token;
  final QalamixUser user;
}

/// One admin announcement.
class QalamixAnnouncement {
  const QalamixAnnouncement({
    required this.id,
    required this.title,
    required this.body,
    this.createdAt,
  });

  factory QalamixAnnouncement.fromJson(Map<String, dynamic> json) {
    return QalamixAnnouncement(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      createdAt: json['createdAt'] == null
          ? null
          : DateTime.tryParse(json['createdAt'].toString()),
    );
  }

  final String id;
  final String title;
  final String body;
  final DateTime? createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'body': body,
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      };
}

/// Signed download link for a premium template.
///
/// GET the template's `fileUrl` (the signed-url endpoint) with a
/// Bearer token returns this: `{url, expiresAt, expiresIn}`. The
/// `url` carries its signature in the query string, so the follow-up
/// GET needs NO auth header — and it must happen within 5 minutes
/// (`expiresIn` seconds), after which the link is dead and a fresh
/// one has to be requested. Never cache the signed URL itself, only
/// the downloaded file.
class QalamixSignedUrl {
  const QalamixSignedUrl({
    required this.url,
    this.expiresAt,
    this.expiresIn,
  });

  factory QalamixSignedUrl.fromJson(Map<String, dynamic> json) {
    return QalamixSignedUrl(
      url: json['url']?.toString() ?? '',
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.tryParse(json['expiresAt'].toString()),
      expiresIn: json['expiresIn'] is num
          ? (json['expiresIn'] as num).toInt()
          : int.tryParse(json['expiresIn']?.toString() ?? ''),
    );
  }

  /// The signed file URL (signature in the query string).
  final String url;
  final DateTime? expiresAt;

  /// Seconds until the link expires (5 minutes = 300).
  final int? expiresIn;
}

/// One server template. `isPremium` decides the lock in the app:
/// free users see the template with a lock and get the paywall prompt;
/// premium users open it. `enabled == false` hides it everywhere.
///
/// Download shape (verified live 3 Dec 2026):
/// * Free (`isPremium == false`): `fileUrl` is the file itself —
///   GET it directly, no auth. `thumbnailUrl` is the same file.
/// * Premium: `thumbnailUrl` is null (locked placeholder, no preview
///   of the real file) and `fileUrl` is NOT the file — it is the
///   signed-url endpoint. GET it with `Authorization: Bearer <token>`
///   to receive `{url, expiresAt, expiresIn}`, then GET `url` with
///   no auth header within 5 minutes. A direct download without a
///   valid signed link returns 403.
class QalamixRemoteTemplate {
  const QalamixRemoteTemplate({
    required this.id,
    required this.name,
    required this.category,
    this.thumbnailUrl,
    this.fileUrl,
    required this.isPremium,
    required this.enabled,
  });

  factory QalamixRemoteTemplate.fromJson(Map<String, dynamic> json) {
    return QalamixRemoteTemplate(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: json['category']?.toString() ?? 'Templates',
      thumbnailUrl: json['thumbnailUrl']?.toString(),
      fileUrl: json['fileUrl']?.toString(),
      isPremium: json['isPremium'] == true,
      enabled: json['enabled'] != false,
    );
  }

  final String id;
  final String name;
  final String category;
  final String? thumbnailUrl;
  final String? fileUrl;
  final bool isPremium;
  final bool enabled;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'category': category,
        if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
        if (fileUrl != null) 'fileUrl': fileUrl,
        'isPremium': isPremium,
        'enabled': enabled,
      };
}

/// One server sticker.
class QalamixRemoteSticker {
  const QalamixRemoteSticker({
    required this.id,
    required this.name,
    required this.category,
    this.thumbnailUrl,
    this.fileUrl,
    required this.enabled,
  });

  factory QalamixRemoteSticker.fromJson(Map<String, dynamic> json) {
    return QalamixRemoteSticker(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: json['category']?.toString() ?? 'Stickers',
      thumbnailUrl: json['thumbnailUrl']?.toString(),
      fileUrl: json['fileUrl']?.toString(),
      enabled: json['enabled'] != false,
    );
  }

  final String id;
  final String name;
  final String category;
  final String? thumbnailUrl;
  final String? fileUrl;
  final bool enabled;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'category': category,
        if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
        if (fileUrl != null) 'fileUrl': fileUrl,
        'enabled': enabled,
      };
}

/// True when [json] looks like a layered-template design payload
/// (GET /api/qalamix/templates/:id/design): a `page` map holding
/// the canvas size / background, plus a non-empty TOP-level
/// `layers` list (the layers are siblings of `page`, not inside
/// it). Used by [QalamixApi.templateDesign] and by the session's
/// design cache, so both agree on "usable".
bool qalamixIsTemplateDesignJson(Map<String, dynamic> json) {
  final page = json['page'];
  if (page is! Map) return false;
  final layers = json['layers'];
  return layers is List && layers.isNotEmpty;
}

/// Thin client for the Qalamix backend. One instance per app is
/// enough; pass a fake [QalamixTransport] in tests.
class QalamixApi {
  QalamixApi({
    this.baseUrl = qalamixApiBaseUrl,
    QalamixTransport? transport,
  }) : _transport = transport ?? _HttpClientTransport();

  final String baseUrl;
  final QalamixTransport _transport;

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  /// Resolves a URL the server returned: absolute URLs pass through,
  /// relative paths are resolved against the API base.
  Uri? resolveUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Uri.tryParse(trimmed);
    }
    final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    return Uri.tryParse('$baseUrl$path');
  }

  Map<String, String> _authHeaders(String? token) => <String, String>{
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty)
          'Authorization': 'Bearer $token',
      };

  /// Pulls a human message out of an error body, or [fallback].
  static String extractErrorMessage(String body, String fallback) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final message = decoded['message'] ?? decoded['error'];
        if (message is String && message.trim().isNotEmpty) {
          return message.trim();
        }
      }
    } catch (_) {}
    return fallback;
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    String? token,
  }) async {
    late (int, String) result;
    try {
      result = await _transport.request(
        _uri(path),
        headers: _authHeaders(token),
      );
    } on TimeoutException {
      throw const QalamixApiException(
        'Server took too long to respond. Check your connection.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    }
    final (status, text) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        extractErrorMessage(text, 'Server error ($status).'),
        statusCode: status,
      );
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const QalamixApiException('Unexpected server response.');
    } on FormatException {
      throw const QalamixApiException('Unexpected server response.');
    }
  }

  Future<List<dynamic>> _getJsonList(String path) async {
    late (int, String) result;
    try {
      result = await _transport.request(
        _uri(path),
        headers: _authHeaders(null),
      );
    } on TimeoutException {
      throw const QalamixApiException(
        'Server took too long to respond. Check your connection.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    }
    final (status, text) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        extractErrorMessage(text, 'Server error ($status).'),
        statusCode: status,
      );
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) return decoded;
      // Some backends wrap the list: { "data": [...] }.
      if (decoded is Map<String, dynamic> && decoded['data'] is List) {
        return decoded['data'] as List<dynamic>;
      }
      throw const QalamixApiException('Unexpected server response.');
    } on FormatException {
      throw const QalamixApiException('Unexpected server response.');
    }
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body, {
    String? token,
    Duration? responseTimeout,
    String? timeoutMessage,
  }) async {
    late (int, String) result;
    try {
      result = await _transport.request(
        _uri(path),
        method: 'POST',
        headers: _authHeaders(token),
        body: jsonEncode(body),
        responseTimeout: responseTimeout,
      );
    } on TimeoutException {
      throw QalamixApiException(
        timeoutMessage ??
            'Server took too long to respond. Check your connection.',
      );
    } on HandshakeException {
      // The server was reached but a secure channel could not be
      // established (TLS failure, including a certificate-pinning
      // rejection). This is not the user's connection dropping — say
      // so instead of blaming their network (F8).
      throw const QalamixApiException(
        'Could not establish a secure connection to the Qalamix server. '
        'Please try again later.',
      );
    } on CertificateException {
      throw const QalamixApiException(
        'The Qalamix server’s security certificate could not be verified. '
        'Please try again later.',
      );
    } on HttpException catch (e) {
      // Connection closed or protocol error mid-request.
      throw QalamixApiException(
        'The connection to the Qalamix server was closed unexpectedly'
        '${e.message.isNotEmpty ? ' (${e.message})' : ''}.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    } on IOException catch (e) {
      // Any other dart:io transport failure: name it instead of
      // blaming the user's connection.
      throw QalamixApiException(
        'Could not reach the Qalamix server (${e.runtimeType}).',
      );
    }
    final (status, text) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        extractErrorMessage(text, 'Server error ($status).'),
        statusCode: status,
      );
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const QalamixApiException('Unexpected server response.');
    } on FormatException {
      throw const QalamixApiException('Unexpected server response.');
    }
  }

  /// POST /api/qalamix/auth/register
  Future<QalamixAuthResult> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final json = await _postJson('/api/qalamix/auth/register', <String, dynamic>{
      'name': name,
      'email': email,
      'password': password,
    });
    final result = QalamixAuthResult.fromJson(json);
    if (result.token.isEmpty) {
      throw const QalamixApiException(
        'Registration succeeded but no session was returned.',
      );
    }
    return result;
  }

  /// POST /api/qalamix/auth/login
  Future<QalamixAuthResult> login({
    required String email,
    required String password,
  }) async {
    final json = await _postJson('/api/qalamix/auth/login', <String, dynamic>{
      'email': email,
      'password': password,
    });
    final result = QalamixAuthResult.fromJson(json);
    if (result.token.isEmpty) {
      throw const QalamixApiException(
        'Login succeeded but no session was returned.',
      );
    }
    return result;
  }

  /// GET /api/qalamix/me — validates a stored token and returns the
  /// current user (incl. premium flag).
  Future<QalamixUser> me(String token) async {
    final json = await _getJson('/api/qalamix/me', token: token);
    final userJson = json['user'];
    if (userJson is Map<String, dynamic>) {
      return QalamixUser.fromJson(userJson);
    }
    return QalamixUser.fromJson(json);
  }

  /// GET /api/qalamix/announcements (public).
  Future<List<QalamixAnnouncement>> announcements() async {
    final list = await _getJsonList('/api/qalamix/announcements');
    return list
        .whereType<Map<String, dynamic>>()
        .map(QalamixAnnouncement.fromJson)
        .toList();
  }

  /// GET /api/qalamix/templates (public list; premium files still
  /// need a premium token on download).
  Future<List<QalamixRemoteTemplate>> templates() async {
    final list = await _getJsonList('/api/qalamix/templates');
    return list
        .whereType<Map<String, dynamic>>()
        .map(QalamixRemoteTemplate.fromJson)
        .where((t) => t.enabled && t.id.isNotEmpty)
        .toList();
  }

  /// GET /api/qalamix/templates/:id/design — the layered design for
  /// one template: `{version, templateId, name, page: {width, height,
  /// backgroundColor}, layers: [...]}` — the layers are TOP-level,
  /// siblings of `page`, and each one is plain DesignLayer JSON.
  /// Free templates are public; premium templates need the same
  /// auth + premium check as the signed-url flow (Bearer token; the
  /// server answers 401 with no token, 403 for a free user). Throws
  /// [QalamixApiException] with a human-readable message when the
  /// template has no usable design yet.
  Future<Map<String, dynamic>> templateDesign(
    QalamixRemoteTemplate template, {
    String? token,
  }) async {
    if (template.isPremium) {
      if (token == null || token.isEmpty) {
        throw const QalamixApiException(
          'Log in with a premium account to open this template.',
        );
      }
    }
    final json = await _getJson(
      '/api/qalamix/templates/${template.id}/design',
      token: token,
    );
    if (!qalamixIsTemplateDesignJson(json)) {
      throw const QalamixApiException(
        'This template has no layered design yet.',
      );
    }
    return json;
  }

  /// GET /api/qalamix/stickers (public list).
  Future<List<QalamixRemoteSticker>> stickers() async {
    final list = await _getJsonList('/api/qalamix/stickers');
    return list
        .whereType<Map<String, dynamic>>()
        .map(QalamixRemoteSticker.fromJson)
        .where((s) => s.enabled && s.id.isNotEmpty)
        .toList();
  }

  /// Downloads one template file's bytes.
  ///
  /// * Free template: GET `fileUrl` directly, no auth.
  /// * Premium template: GET `fileUrl` (the signed-url endpoint)
  ///   with the user's Bearer token → `{url, expiresAt, expiresIn}`
  ///   → GET `url` with no auth header, immediately (the link lives
  ///   5 minutes). Throws [QalamixApiException] when there is no
  ///   token, the account is not premium (server answers 401/403),
  ///   or the signed link is missing.
  Future<List<int>> downloadTemplate(
    QalamixRemoteTemplate template, {
    String? token,
  }) async {
    if (template.isPremium) {
      if (token == null || token.isEmpty) {
        throw const QalamixApiException(
          'Log in with a premium account to download this template.',
        );
      }
      final signed = await _signedTemplateUrl(template, token);
      return _downloadUri(signed.url);
    }
    final fileUrl = template.fileUrl;
    if (fileUrl != null && fileUrl.isNotEmpty) {
      final uri = resolveUrl(fileUrl);
      if (uri != null) return _downloadUri(uri.toString());
    }
    return _download('/api/qalamix/templates/${template.id}/download');
  }

  /// GETs the signed download link for a premium template.
  /// `fileUrl` is the signed-url endpoint; when it is missing the
  /// legacy `/download` path is tried with auth instead.
  Future<QalamixSignedUrl> _signedTemplateUrl(
    QalamixRemoteTemplate template,
    String token,
  ) async {
    final endpoint = template.fileUrl;
    final uri = endpoint != null && endpoint.isNotEmpty
        ? resolveUrl(endpoint)
        : _uri('/api/qalamix/templates/${template.id}/download');
    if (uri == null) {
      throw const QalamixApiException(
        'This premium template has no download link.',
      );
    }
    late (int, String) result;
    try {
      result = await _transport.request(
        uri,
        headers: _authHeaders(token),
      );
    } on TimeoutException {
      throw const QalamixApiException(
        'Server took too long to respond. Check your connection.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    }
    final (status, text) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        extractErrorMessage(text, 'Server error ($status).'),
        statusCode: status,
      );
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        final signed = QalamixSignedUrl.fromJson(decoded);
        if (signed.url.isNotEmpty) return signed;
      }
      throw const QalamixApiException(
        'The server did not return a download link.',
      );
    } on FormatException {
      throw const QalamixApiException(
        'The server did not return a download link.',
      );
    }
  }

  /// Downloads one sticker file's bytes. Sticker packs are free:
  /// `fileUrl` is the file itself, GET it directly with no auth
  /// (verified live 3 Dec 2026).
  Future<List<int>> downloadSticker(
    QalamixRemoteSticker sticker, {
    String? token,
  }) async {
    final fileUrl = sticker.fileUrl;
    if (fileUrl != null && fileUrl.isNotEmpty) {
      final uri = resolveUrl(fileUrl);
      if (uri != null) return _downloadUri(uri.toString());
    }
    return _download('/api/qalamix/stickers/${sticker.id}/download',
        token: token);
  }

  /// AI image tools (server-side, Dec 2026 — replaces the
  /// on-device ML Kit selfie segmentation + the local `image`-package
  /// Enhance pipeline).
  ///
  /// POST /api/qalamix/ai/remove-background and POST
  /// /api/qalamix/ai/enhance: multipart field `image`, Bearer user
  /// JWT, response is image/png bytes. No API key ever lives in the
  /// app — the key is server-side only. Both need a login and a
  /// network connection: logged out or offline, they throw
  /// [QalamixApiException] with a message safe to show the user.
  /// Unlike the old ML Kit remover (people only), the AI remover
  /// cuts out any subject — people, products, logos.
  ///
  /// [fromChat] + [turnId] mark a call made by an AI Chat tool in
  /// the turn [turnId]: the backend then counts the turn once
  /// instead of charging the chat call AND the image call (F9).
  Future<Uint8List> removeBackground(
    Uint8List imageBytes, {
    String? token,
    String? turnId,
    bool fromChat = false,
  }) =>
      _uploadAiImage(
        '/api/qalamix/ai/remove-background',
        imageBytes,
        token: token,
        label: 'Background removal',
        turnId: turnId,
        fromChat: fromChat,
      );

  /// POST /api/qalamix/ai/enhance — same contract as
  /// [removeBackground]: multipart `image` + Bearer JWT, PNG bytes
  /// back. AI enhancement instead of the old local
  /// auto-levels pipeline.
  Future<Uint8List> enhanceImage(
    Uint8List imageBytes, {
    String? token,
    String? turnId,
    bool fromChat = false,
  }) =>
      _uploadAiImage(
        '/api/qalamix/ai/enhance',
        imageBytes,
        token: token,
        label: 'Enhance',
        turnId: turnId,
        fromChat: fromChat,
      );

  Future<Uint8List> _uploadAiImage(
    String path,
    Uint8List imageBytes, {
    String? token,
    required String label,
    String? turnId,
    bool fromChat = false,
  }) async {
    if (token == null || token.isEmpty) {
      throw const QalamixApiException(
        'Log in to use this AI feature.',
      );
    }
    if (imageBytes.isEmpty) {
      throw const QalamixApiException('No image to process.');
    }
    late (int, List<int>) result;
    try {
      // F9: a chat-driven image call rides on the chat turn's id,
      // sent as multipart fields (the backend reads them from the
      // multipart body, not the query string).
      result = await _transport.upload(
        _uri(path),
        headers: <String, String>{'Authorization': 'Bearer $token'},
        fieldName: 'image',
        fileName: 'photo.png',
        bytes: imageBytes,
        fields: fromChat && turnId != null && turnId.isNotEmpty
            ? <String, String>{'turnId': turnId, 'fromChat': 'true'}
            : null,
      );
    } on TimeoutException {
      throw const QalamixApiException(
        'The AI server took too long. Check your connection and retry.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    }
    final (status, bytes) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        extractErrorMessage(
          utf8.decode(bytes, allowMalformed: true),
          '$label failed ($status).',
        ),
        statusCode: status,
      );
    }
    if (bytes.isEmpty) {
      throw QalamixApiException('$label returned an empty image.');
    }
    // A 2xx JSON body is an error payload, not the promised PNG.
    if (bytes.first == 0x7B) {
      throw QalamixApiException(
        extractErrorMessage(
          utf8.decode(bytes, allowMalformed: true),
          '$label failed.',
        ),
        statusCode: status,
      );
    }
    return Uint8List.fromList(bytes);
  }

  /// AI chat (server-side, Dec 2026).
  ///
  /// POST /api/qalamix/ai/chat: JSON body `{message, history?,
  /// turnId?}`, Bearer user JWT, response JSON `{reply,
  /// functionCalls?, remaining?, limit?}`.
  /// [history] is the conversation so far as
  /// `{role, content}` entries (`role` is `user` or `model`; tool
  /// calls are `{role: 'model', functionCall: {name, args}}` and
  /// tool results are `{role: 'function', name: <tool>, content:
  /// <result>}`).
  /// No API key ever lives in the app — the key is server-side only.
  ///
  /// [turnId] identifies one user turn (initial call + its tool
  /// follow-ups share it) so the backend counts the turn once
  /// instead of once per call (F9). When null, the backend counts
  /// the call on its own.
  ///
  /// The response timeout is 120s (not the transport default of
  /// 20s): the backend waits on the model, which can take a couple
  /// of minutes, and a slow reply used to trip the 20s timeout and
  /// land in the chat screen's generic error bubble (F7).
  ///
  /// Daily AI use is limited server-side (free 10/day, premium
  /// 50/day, chat + background-remove + enhance combined, day resets
  /// Asia/Karachi): when the limit is hit the server answers 429 and
  /// this throws its message. The app never counts uses itself.
  Future<AiChatReply> chat(
    String message, {
    List<Map<String, dynamic>>? history,
    String? token,
    String? turnId,
  }) async {
    if (token == null || token.isEmpty) {
      throw const QalamixApiException('Log in to use AI Chat.');
    }
    final trimmed = message.trim();
    if (trimmed.isEmpty && (history == null || history.isEmpty)) {
      throw const QalamixApiException('Type a message first.');
    }
    final body = <String, dynamic>{
      'message': trimmed,
      if (history != null && history.isNotEmpty) 'history': history,
      if (turnId != null && turnId.isNotEmpty) 'turnId': turnId,
    };
    late Map<String, dynamic> json;
    try {
      json = await _postJson(
        '/api/qalamix/ai/chat',
        body,
        token: token,
        responseTimeout: const Duration(seconds: 120),
        timeoutMessage:
            'The AI server took too long to reply. Please try again.',
      );
    } on QalamixApiException catch (e) {
      if (e.statusCode == 429) {
        throw QalamixApiException(
          e.message == 'Server error (429).'
              ? 'AI limit reached for today. Try again tomorrow.'
              : e.message,
          statusCode: 429,
        );
      }
      rethrow;
    }
    final reply = AiChatReply.fromJson(json);
    if (reply.reply.isEmpty && reply.functionCalls.isEmpty) {
      throw const QalamixApiException(
        'AI Chat returned an empty reply.',
      );
    }
    return reply;
  }

  /// GET /api/qalamix/ai/faqs — the FAQ list the admin panel manages
  /// (public; the user token is sent when one exists). The chat
  /// screen pulls this on open and caches it on disk; tapping a
  /// question shows its answer from the pulled list, no extra call.
  /// Chat answers themselves are matched FAQ-first server-side
  /// (inside [chat]) — the app does nothing special for that besides
  /// showing the `fromFaq` label.
  Future<List<AiFaq>> faqs({String? token}) async {
    final list = await _getJsonListWithToken(
      '/api/qalamix/ai/faqs',
      token: token,
    );
    return list
        .whereType<Map<String, dynamic>>()
        .map(AiFaq.fromJson)
        .where((f) => f.question.isNotEmpty && f.answer.isNotEmpty)
        .toList();
  }

  Future<List<dynamic>> _getJsonListWithToken(
    String path, {
    String? token,
  }) async {
    late (int, String) result;
    try {
      result = await _transport.request(
        _uri(path),
        headers: _authHeaders(token),
      );
    } on TimeoutException {
      throw const QalamixApiException(
        'Server took too long to respond. Check your connection.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    }
    final (status, text) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        extractErrorMessage(text, 'Server error ($status).'),
        statusCode: status,
      );
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) return decoded;
      if (decoded is Map<String, dynamic> && decoded['data'] is List) {
        return decoded['data'] as List<dynamic>;
      }
      throw const QalamixApiException('Unexpected server response.');
    } on FormatException {
      throw const QalamixApiException('Unexpected server response.');
    }
  }

  /// Binary GET of an absolute URL with no auth header (used for
  /// signed links, whose signature is in the query string).
  Future<List<int>> _downloadUri(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      throw const QalamixApiException('Invalid download link.');
    }
    late (int, List<int>) result;
    try {
      result = await _transport.download(uri);
    } on TimeoutException {
      throw const QalamixApiException(
        'Download took too long. Check your connection.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    }
    final (status, bytes) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        'Download failed ($status).',
        statusCode: status,
      );
    }
    return bytes;
  }

  Future<List<int>> _download(String path, {String? token}) async {
    late (int, List<int>) result;
    try {
      result = await _transport.download(
        _uri(path),
        headers: token == null || token.isEmpty
            ? null
            : <String, String>{'Authorization': 'Bearer $token'},
      );
    } on TimeoutException {
      throw const QalamixApiException(
        'Download took too long. Check your connection.',
      );
    } on SocketException {
      throw const QalamixApiException(
        'No connection to the Qalamix server. You are offline.',
      );
    }
    final (status, bytes) = result;
    if (status < 200 || status >= 300) {
      throw QalamixApiException(
        'Download failed ($status).',
        statusCode: status,
      );
    }
    return bytes;
  }
}
