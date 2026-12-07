// Qalamix online backend — API client + session unit tests.
//
// Covers the contract with https://api.traceverisys.com/api/qalamix
// using a fake transport (no network): model parsing, premium
// expiry, the premium signed-URL download flow, the free direct
// download flow, and error-message extraction. The live API was
// verified separately with curl on 3 Dec 2026 (41 templates: 5 free
// + 36 premium; 1 sticker pack; announcements empty).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/models/design_project.dart';
import 'package:qalam_studio/online/qalamix_api.dart';
import 'package:qalam_studio/online/qalamix_session.dart';
import 'package:qalam_studio/online/qalamix_token_store.dart';
import 'package:qalam_studio/ui/templates_screen.dart';

/// Fake transport: canned (status, body/bytes) per method + URL, and
/// a log of the headers each call carried (so tests can assert the
/// Bearer token is sent — or deliberately NOT sent — per flow).
class FakeTransport implements QalamixTransport {
  final Map<String, (int, String)> jsonResponses = {};
  final Map<String, (int, List<int>)> downloadResponses = {};
  final Map<String, (int, List<int>)> uploadResponses = {};
  final List<(String, Uri, Map<String, String>?, String?)> requests = [];
  final List<(Uri, Map<String, String>?)> downloads = [];
  final List<(Uri, Map<String, String>?, String, List<int>)> uploads = [];

  @override
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  }) async {
    requests.add((method, uri, headers, body));
    final key = '$method $uri';
    final response = jsonResponses[key];
    if (response == null) return (404, '{"error":"not found"}');
    return response;
  }

  @override
  Future<(int, List<int>)> download(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    downloads.add((uri, headers));
    final response = downloadResponses[uri.toString()];
    if (response == null) return (404, <int>[]);
    return response;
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
    uploads.add((uri, headers, fieldName, bytes));
    final response = uploadResponses[uri.toString()];
    if (response == null) return (404, <int>[]);
    return response;
  }
}

void main() {
  // The design-cache tests mock the path_provider platform channel,
  // which needs the test binding up before use.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('QalamixUser', () {
    test('parses /me payload and reports premium active', () {
      final user = QalamixUser.fromJson(<String, dynamic>{
        'id': 'u1',
        'name': 'Huzaifa',
        'email': 'h@example.com',
        'premium': true,
        'premiumUntil': '2099-01-01T00:00:00.000Z',
      });
      expect(user.id, 'u1');
      expect(user.isPremiumActive, isTrue);
    });

    test('expired premiumUntil means not premium', () {
      final user = QalamixUser.fromJson(<String, dynamic>{
        'id': 'u1',
        'name': 'Huzaifa',
        'email': 'h@example.com',
        'premium': true,
        'premiumUntil': '2020-01-01T00:00:00.000Z',
      });
      expect(user.isPremiumActive, isFalse);
    });

    test('premium without expiry stays active; free stays free', () {
      final noExpiry = QalamixUser.fromJson(<String, dynamic>{
        'id': 'u1',
        'name': 'A',
        'email': 'a@b.c',
        'premium': true,
      });
      expect(noExpiry.isPremiumActive, isTrue);
      const free = QalamixUser(
        id: 'u2',
        name: 'B',
        email: 'b@c.d',
        premium: false,
      );
      expect(free.isPremiumActive, isFalse);
    });

    test('round-trips through toJson/fromJson', () {
      const user = QalamixUser(
        id: 'u3',
        name: 'C',
        email: 'c@d.e',
        premium: true,
        premiumUntil: null,
      );
      final restored = QalamixUser.fromJson(user.toJson());
      expect(restored.email, 'c@d.e');
      expect(restored.isPremiumActive, isTrue);
    });
  });

  group('QalamixApi parsing', () {
    test('auth result parses token + user', () {
      final result = QalamixAuthResult.fromJson(<String, dynamic>{
        'token': 'tok123',
        'user': <String, dynamic>{
          'id': 'u1',
          'name': 'H',
          'email': 'h@x.y',
          'premium': false,
        },
      });
      expect(result.token, 'tok123');
      expect(result.user.email, 'h@x.y');
    });

    test('announcement parses with and without createdAt', () {
      final withDate = QalamixAnnouncement.fromJson(<String, dynamic>{
        'id': 'a1',
        'title': 'New templates',
        'body': '41 new designs',
        'createdAt': '2026-12-03T10:00:00.000Z',
      });
      expect(withDate.createdAt, isNotNull);
      final withoutDate = QalamixAnnouncement.fromJson(<String, dynamic>{
        'id': 'a2',
        'title': 'Hi',
        'body': 'Hello',
      });
      expect(withoutDate.createdAt, isNull);
    });

    test('premium template has null thumbnail and signed fileUrl', () {
      final template = QalamixRemoteTemplate.fromJson(<String, dynamic>{
        'id': 't-premium',
        'name': 'Wedding Invitation Gold',
        'category': 'Wedding',
        'thumbnailUrl': null,
        'fileUrl':
            'https://api.traceverisys.com/api/qalamix/templates/t-premium/signed-url',
        'isPremium': true,
        'enabled': true,
      });
      expect(template.thumbnailUrl, isNull);
      expect(template.isPremium, isTrue);
      expect(template.fileUrl, contains('signed-url'));
    });

    test('free template parses thumbnail + file URLs', () {
      final template = QalamixRemoteTemplate.fromJson(<String, dynamic>{
        'id': 't-free',
        'name': 'Simple Birthday Card',
        'category': 'Birthday',
        'thumbnailUrl': 'https://example.com/t-free/download',
        'fileUrl': 'https://example.com/t-free/download',
        'isPremium': false,
        'enabled': true,
      });
      expect(template.isPremium, isFalse);
      expect(template.thumbnailUrl, isNotNull);
    });

    test('signed URL parses url + expiry', () {
      final signed = QalamixSignedUrl.fromJson(<String, dynamic>{
        'url': 'https://cdn.example.com/file.svg?sig=abc',
        'expiresAt': '2026-12-03T10:05:00.000Z',
        'expiresIn': 300,
      });
      expect(signed.url, contains('sig=abc'));
      expect(signed.expiresIn, 300);
    });

    test('extractErrorMessage prefers server message/error fields', () {
      expect(
        QalamixApi.extractErrorMessage(
          '{"message":"Email already registered"}',
          'fallback',
        ),
        'Email already registered',
      );
      expect(
        QalamixApi.extractErrorMessage(
          '{"error":"Login required for premium templates"}',
          'fallback',
        ),
        'Login required for premium templates',
      );
      expect(
        QalamixApi.extractErrorMessage('not json', 'fallback'),
        'fallback',
      );
    });

    test('resolveUrl passes absolute URLs through, resolves relative', () {
      final api = QalamixApi();
      expect(
        api.resolveUrl('https://cdn.example.com/a.svg').toString(),
        'https://cdn.example.com/a.svg',
      );
      expect(
        api.resolveUrl('/api/qalamix/templates/x/download').toString(),
        'https://api.traceverisys.com/api/qalamix/templates/x/download',
      );
      expect(api.resolveUrl(null), isNull);
      expect(api.resolveUrl(''), isNull);
    });
  });

  group('QalamixApi with fake transport', () {
    late FakeTransport transport;
    late QalamixApi api;

    setUp(() {
      transport = FakeTransport();
      api = QalamixApi(transport: transport);
    });

    test('login posts credentials and returns token + user', () async {
      transport.jsonResponses['POST https://api.traceverisys.com/api/qalamix/auth/login'] =
          (200, jsonEncode(<String, dynamic>{
            'token': 'jwt-1',
            'user': <String, dynamic>{
              'id': 'u1',
              'name': 'H',
              'email': 'h@x.y',
              'premium': true,
            },
          }));
      final result = await api.login(
        email: 'h@x.y',
        password: 'secret123',
      );
      expect(result.token, 'jwt-1');
      expect(result.user.isPremiumActive, isTrue);
    });

    test('me sends Bearer token and parses user', () async {
      transport.jsonResponses['GET https://api.traceverisys.com/api/qalamix/me'] =
          (200, jsonEncode(<String, dynamic>{
            'user': <String, dynamic>{
              'id': 'u1',
              'name': 'H',
              'email': 'h@x.y',
              'premium': false,
            },
          }));
      final user = await api.me('jwt-1');
      expect(user.email, 'h@x.y');
      final authHeader = transport.requests.single.$3?['Authorization'];
      expect(authHeader, 'Bearer jwt-1');
    });

    test('failed login surfaces the server message', () async {
      transport.jsonResponses['POST https://api.traceverisys.com/api/qalamix/auth/login'] =
          (401, '{"error":"Invalid email or password"}');
      expect(
        () => api.login(email: 'h@x.y', password: 'wrong'),
        throwsA(
          isA<QalamixApiException>().having(
            (e) => e.message,
            'message',
            'Invalid email or password',
          ),
        ),
      );
    });

    test('templates list skips disabled entries', () async {
      transport.jsonResponses['GET https://api.traceverisys.com/api/qalamix/templates'] =
          (200, jsonEncode(<dynamic>[
            <String, dynamic>{
              'id': 't1',
              'name': 'Free One',
              'category': 'Birthday',
              'isPremium': false,
              'enabled': true,
            },
            <String, dynamic>{
              'id': 't2',
              'name': 'Hidden',
              'category': 'Birthday',
              'isPremium': false,
              'enabled': false,
            },
          ]));
      final templates = await api.templates();
      expect(templates.map((t) => t.id), ['t1']);
    });

    test('free template downloads straight from fileUrl, no auth', () async {
      const template = QalamixRemoteTemplate(
        id: 't-free',
        name: 'Simple Birthday Card',
        category: 'Birthday',
        thumbnailUrl: 'https://api.traceverisys.com/api/qalamix/templates/t-free/download',
        fileUrl: 'https://api.traceverisys.com/api/qalamix/templates/t-free/download',
        isPremium: false,
        enabled: true,
      );
      transport.downloadResponses[
              'https://api.traceverisys.com/api/qalamix/templates/t-free/download'] =
          (200, <int>[0x89, 0x50, 0x4E, 0x47]);
      final bytes = await api.downloadTemplate(template);
      expect(bytes, <int>[0x89, 0x50, 0x4E, 0x47]);
      // No auth header on a free direct download.
      expect(transport.downloads.single.$2, isNull);
    });

    test('premium template uses the signed-URL flow with auth', () async {
      const template = QalamixRemoteTemplate(
        id: 't-premium',
        name: 'Wedding Invitation Gold',
        category: 'Wedding',
        fileUrl:
            'https://api.traceverisys.com/api/qalamix/templates/t-premium/signed-url',
        isPremium: true,
        enabled: true,
      );
      transport.jsonResponses['GET https://api.traceverisys.com/api/qalamix/templates/t-premium/signed-url'] =
          (200, jsonEncode(<String, dynamic>{
            'url': 'https://cdn.example.com/wedding.svg?sig=abc',
            'expiresAt': '2026-12-03T10:05:00.000Z',
            'expiresIn': 300,
          }));
      transport.downloadResponses['https://cdn.example.com/wedding.svg?sig=abc'] =
          (200, <int>[1, 2, 3]);
      final bytes = await api.downloadTemplate(
        template,
        token: 'jwt-premium',
      );
      expect(bytes, <int>[1, 2, 3]);
      // Step 1 (signed-url endpoint) carries the Bearer token…
      final signedRequest = transport.requests.single;
      expect(signedRequest.$3?['Authorization'], 'Bearer jwt-premium');
      // …step 2 (the signed link) carries NO auth header.
      expect(transport.downloads.single.$2, isNull);
      expect(
        transport.downloads.single.$1.toString(),
        'https://cdn.example.com/wedding.svg?sig=abc',
      );
    });

    test('premium template without a token throws before any request',
        () async {
      const template = QalamixRemoteTemplate(
        id: 't-premium',
        name: 'Wedding Invitation Gold',
        category: 'Wedding',
        fileUrl:
            'https://api.traceverisys.com/api/qalamix/templates/t-premium/signed-url',
        isPremium: true,
        enabled: true,
      );
      expect(
        () => api.downloadTemplate(template),
        throwsA(isA<QalamixApiException>()),
      );
      expect(transport.requests, isEmpty);
      expect(transport.downloads, isEmpty);
    });

    test('sticker downloads straight from fileUrl, no auth', () async {
      const sticker = QalamixRemoteSticker(
        id: 's1',
        name: 'Islamic Calligraphy Pack',
        category: 'Islamic',
        thumbnailUrl:
            'https://api.traceverisys.com/api/qalamix/stickers/s1/download',
        fileUrl:
            'https://api.traceverisys.com/api/qalamix/stickers/s1/download',
        enabled: true,
      );
      transport.downloadResponses[
              'https://api.traceverisys.com/api/qalamix/stickers/s1/download'] =
          (200, <int>[9, 9, 9]);
      final bytes = await api.downloadSticker(sticker);
      expect(bytes, <int>[9, 9, 9]);
      expect(transport.downloads.single.$2, isNull);
    });
  });

  group('QalamixApi AI tools (server-side, Dec 2026)', () {
    late FakeTransport transport;
    late QalamixApi api;

    setUp(() {
      transport = FakeTransport();
      api = QalamixApi(transport: transport);
    });

    test('removeBackground uploads image field with Bearer token', () async {
      transport.uploadResponses[
              'https://api.traceverisys.com/api/qalamix/ai/remove-background'] =
          (200, <int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      final png = await api.removeBackground(
        Uint8List.fromList(<int>[9, 9, 9]),
        token: 'jwt-1',
      );
      expect(png, <int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      final upload = transport.uploads.single;
      expect(upload.$3, 'image');
      expect(upload.$4, <int>[9, 9, 9]);
      expect(upload.$2?['Authorization'], 'Bearer jwt-1');
    });

    test('removeBackground without a token throws before any request',
        () async {
      expect(
        () => api.removeBackground(Uint8List.fromList(<int>[1])),
        throwsA(isA<QalamixApiException>().having(
          (e) => e.message,
          'message',
          'Log in to use this AI feature.',
        )),
      );
      expect(transport.uploads, isEmpty);
    });

    test('removeBackground surfaces the server error message', () async {
      transport.uploadResponses[
              'https://api.traceverisys.com/api/qalamix/ai/remove-background'] =
          (429, utf8.encode('{"error":"AI limit reached for today"}'));
      expect(
        () => api.removeBackground(
          Uint8List.fromList(<int>[1]),
          token: 'jwt-1',
        ),
        throwsA(isA<QalamixApiException>().having(
          (e) => e.message,
          'message',
          'AI limit reached for today',
        )),
      );
    });

    test('removeBackground rejects a 2xx JSON error body', () async {
      transport.uploadResponses[
              'https://api.traceverisys.com/api/qalamix/ai/remove-background'] =
          (200, utf8.encode('{"error":"no person found"}'));
      expect(
        () => api.removeBackground(
          Uint8List.fromList(<int>[1]),
          token: 'jwt-1',
        ),
        throwsA(isA<QalamixApiException>().having(
          (e) => e.message,
          'message',
          'no person found',
        )),
      );
    });

    test('enhanceImage uploads to the enhance endpoint', () async {
      transport.uploadResponses[
              'https://api.traceverisys.com/api/qalamix/ai/enhance'] =
          (200, <int>[0x89, 0x50, 0x4E, 0x47]);
      final png = await api.enhanceImage(
        Uint8List.fromList(<int>[5, 6]),
        token: 'jwt-1',
      );
      expect(png, <int>[0x89, 0x50, 0x4E, 0x47]);
      expect(transport.uploads.single.$1.toString(),
          'https://api.traceverisys.com/api/qalamix/ai/enhance');
    });

    test('chat posts message + history and parses reply + calls', () async {
      transport.jsonResponses[
              'POST https://api.traceverisys.com/api/qalamix/ai/chat'] =
          (200, jsonEncode(<String, dynamic>{
            'reply': 'Done — background removed.',
            'functionCalls': <dynamic>[
              <String, dynamic>{
                'name': 'removeBackground',
                'args': <String, dynamic>{},
              },
            ],
          }));
      final reply = await api.chat(
        'is photo ka background hata do',
        history: <Map<String, dynamic>>[
          <String, dynamic>{'role': 'user', 'content': 'hi'},
          <String, dynamic>{'role': 'model', 'content': 'Hello!'},
        ],
        token: 'jwt-1',
      );
      expect(reply.reply, 'Done — background removed.');
      expect(reply.functionCalls.single.name, 'removeBackground');
      expect(reply.fromFaq, isFalse);
      final sent = jsonDecode(transport.requests.single.$4 ?? '');
      expect(sent['message'], 'is photo ka background hata do');
      expect((sent['history'] as List).length, 2);
      expect(transport.requests.single.$3?['Authorization'], 'Bearer jwt-1');
    });

    test('chat without a token throws before any request', () async {
      expect(
        () => api.chat('hello'),
        throwsA(isA<QalamixApiException>()),
      );
      expect(transport.requests, isEmpty);
    });

    test('chat maps a bare 429 to the daily-limit message', () async {
      transport.jsonResponses[
              'POST https://api.traceverisys.com/api/qalamix/ai/chat'] =
          (429, 'Server error (429).');
      expect(
        () => api.chat('hello', token: 'jwt-1'),
        throwsA(isA<QalamixApiException>().having(
          (e) => e.message,
          'message',
          'AI limit reached for today. Try again tomorrow.',
        )),
      );
    });

    test('chat flags FAQ replies from either response shape', () {
      final fromFlag = AiChatReply.fromJson(<String, dynamic>{
        'reply': 'Premium costs…',
        'fromFaq': true,
      });
      expect(fromFlag.fromFaq, isTrue);
      final fromSource = AiChatReply.fromJson(<String, dynamic>{
        'reply': 'Premium costs…',
        'source': 'faq',
      });
      expect(fromSource.fromFaq, isTrue);
      final plain = AiChatReply.fromJson(<String, dynamic>{
        'reply': 'Hello!',
      });
      expect(plain.fromFaq, isFalse);
    });

    test('faqs parses the list and skips incomplete entries', () async {
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/ai/faqs'] =
          (200, jsonEncode(<dynamic>[
            <String, dynamic>{
              'id': 'f1',
              'question': 'Is Qalamix free?',
              'answer': 'Yes, with premium extras.',
            },
            <String, dynamic>{
              'id': 'f2',
              'question': '',
              'answer': 'No question, skipped.',
            },
          ]));
      final faqs = await api.faqs(token: 'jwt-1');
      expect(faqs.map((f) => f.id), ['f1']);
      expect(faqs.single.question, 'Is Qalamix free?');
    });
  });

  group('qalamixSafeId', () {
    test('sanitises ids for cache file names', () {
      expect(qalamixSafeId('abc-123_X.y'), 'abc-123_X.y');
      expect(qalamixSafeId('a/b?c=d&e'), 'a_b_c_d_e');
      expect(qalamixSafeId('126af3a9-0801-402d-b58a-114843bd4eb3'),
          '126af3a9-0801-402d-b58a-114843bd4eb3');
    });
  });

  group('template file obfuscation', () {
    test('round-trips and actually changes the bytes', () {
      const original = <int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 250, 0, 17];
      final stored = qalamixObfuscateBytes(original, 'tpl-1');
      expect(stored, isNot(original));
      expect(qalamixDeobfuscateBytes(stored, 'tpl-1'), original);
    });

    test('different template ids obfuscate differently', () {
      // 40 bytes: long enough that the key cycles past the shared
      // salt and reaches the template-id part of the key.
      const original = <int>[
        10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140,
        150, 160, 170, 180, 190, 200, 210, 220, 230, 240, 250, 10,
        20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140, 150,
      ];
      expect(
        qalamixObfuscateBytes(original, 'tpl-a'),
        isNot(qalamixObfuscateBytes(original, 'tpl-b')),
      );
    });

    test('wrong id does not restore the bytes', () {
      const original = <int>[
        10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140,
        150, 160, 170, 180, 190, 200, 210, 220, 230, 240, 250, 10,
        20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140, 150,
      ];
      final stored = qalamixObfuscateBytes(original, 'tpl-a');
      expect(qalamixDeobfuscateBytes(stored, 'tpl-b'), isNot(original));
    });

    test('empty input stays empty', () {
      expect(qalamixObfuscateBytes(<int>[], 'tpl-1'), <int>[]);
    });
  });

  group('qalamixFilterRemoteTemplates', () {
    const catalog = <QalamixRemoteTemplate>[
      QalamixRemoteTemplate(
        id: 't1',
        name: 'Simple Birthday Card',
        category: 'Birthday',
        isPremium: false,
        enabled: true,
      ),
      QalamixRemoteTemplate(
        id: 't2',
        name: 'Wedding Invitation Gold',
        category: 'Wedding',
        isPremium: true,
        enabled: true,
      ),
      QalamixRemoteTemplate(
        id: 't3',
        name: 'Eid Mubarak Poster',
        category: 'Festive',
        isPremium: false,
        enabled: true,
      ),
    ];

    test('All + empty query returns the whole catalog', () {
      expect(qalamixFilterRemoteTemplates(catalog, '', 'All'), catalog);
    });

    test('category narrows to that category only', () {
      final found = qalamixFilterRemoteTemplates(catalog, '', 'Wedding');
      expect(found.map((t) => t.id), ['t2']);
    });

    test('query matches case-insensitively on the name', () {
      final found = qalamixFilterRemoteTemplates(catalog, 'BIRTHDAY', 'All');
      expect(found.map((t) => t.id), ['t1']);
    });

    test('query and category combine', () {
      expect(
        qalamixFilterRemoteTemplates(catalog, 'poster', 'Festive')
            .map((t) => t.id),
        ['t3'],
      );
      expect(
        qalamixFilterRemoteTemplates(catalog, 'poster', 'Birthday'),
        isEmpty,
      );
    });

    test('unknown category matches nothing', () {
      expect(
        qalamixFilterRemoteTemplates(catalog, '', 'No Such Category'),
        isEmpty,
      );
    });
  });

  group('QalamixSession premium download gate', () {
    test('premium download is refused before any network or disk use',
        () async {
      final transport = FakeTransport();
      final session =
          QalamixSession.testInstance(QalamixApi(transport: transport));
      expect(session.isPremium, isFalse);
      const premium = QalamixRemoteTemplate(
        id: 't-premium',
        name: 'Wedding Invitation Gold',
        category: 'Wedding',
        fileUrl:
            'https://api.traceverisys.com/api/qalamix/templates/t-premium/signed-url',
        isPremium: true,
        enabled: true,
      );
      expect(
        () => session.downloadTemplateFile(premium),
        throwsA(
          isA<QalamixApiException>().having(
            (e) => e.message,
            'message',
            'This template needs Qalamix PRO.',
          ),
        ),
      );
      // Nothing was requested and nothing touched disk.
      expect(transport.requests, isEmpty);
      expect(transport.downloads, isEmpty);
    });
  });

  group('QalamixSession token storage (M-02, secure storage)', () {
    // The token must never touch the plain-text flag file again:
    // login writes it to the injected token store, logout deletes
    // it, and restore() migrates a legacy file into the store once
    // and deletes the file. The memory store stands in for the
    // Keystore-backed store so tests never touch a platform channel.
    const loginJson =
        '{"token":"jwt-1","user":{"id":"u1","name":"H","email":"h@x.y","premium":true}}';
    const meJson =
        '{"user":{"id":"u1","name":"H","email":"h@x.y","premium":true}}';

    Future<void> mockDocsDir(Directory dir) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return dir.path;
          }
          return null;
        },
      );
    }

    void unmockDocsDir() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
    }

    test('login stores the token in the token store, not a file',
        () async {
      final transport = FakeTransport();
      transport.jsonResponses[
              'POST https://api.traceverisys.com/api/qalamix/auth/login'] =
          (200, loginJson);
      final store = QalamixMemoryTokenStore();
      final session = QalamixSession.testInstance(
        QalamixApi(transport: transport),
        tokenStore: store,
      );
      await session.login(email: 'h@x.y', password: 'secret123');
      expect(await store.read(), 'jwt-1');
      expect(session.token, 'jwt-1');
      expect(session.isLoggedIn, isTrue);
    });

    test('logout clears the token store', () async {
      final transport = FakeTransport();
      transport.jsonResponses[
              'POST https://api.traceverisys.com/api/qalamix/auth/login'] =
          (200, loginJson);
      final store = QalamixMemoryTokenStore();
      final session = QalamixSession.testInstance(
        QalamixApi(transport: transport),
        tokenStore: store,
      );
      await session.login(email: 'h@x.y', password: 'secret123');
      expect(await store.read(), 'jwt-1');
      await session.logout();
      expect(await store.read(), isNull);
      expect(session.token, isNull);
      expect(session.isLoggedIn, isFalse);
    });

    test('restore migrates a legacy plain-text token file once',
        () async {
      final tempDir =
          Directory.systemTemp.createTempSync('qalamix_token_migrate_');
      addTearDown(() {
        unmockDocsDir();
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      await mockDocsDir(tempDir);
      // The pre-M-02 layout: a plain-text token file on disk.
      File('${tempDir.path}/qalamix_auth_token.txt')
          .writeAsStringSync('legacy-jwt');
      final transport = FakeTransport();
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/me'] =
          (200, meJson);
      final store = QalamixMemoryTokenStore();
      final session = QalamixSession.testInstance(
        QalamixApi(transport: transport),
        tokenStore: store,
      );
      await session.restore();
      expect(session.token, 'legacy-jwt');
      expect(await store.read(), 'legacy-jwt');
      expect(session.isLoggedIn, isTrue);
      // The legacy file is gone after the migration.
      expect(
        File('${tempDir.path}/qalamix_auth_token.txt').existsSync(),
        isFalse,
      );
      // And the token is sent to /me (refreshOnlineData also fires
      // unawaited after restore, so there may be more requests —
      // find the /me one by path instead of assuming it is alone).
      final meRequest = transport.requests.firstWhere(
        (r) => r.$2.path.endsWith('/api/qalamix/me'),
      );
      expect(
        meRequest.$3?['Authorization'],
        'Bearer legacy-jwt',
      );
    });

    test('restore with no token anywhere stays logged out', () async {
      final tempDir =
          Directory.systemTemp.createTempSync('qalamix_token_empty_');
      addTearDown(() {
        unmockDocsDir();
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      await mockDocsDir(tempDir);
      final transport = FakeTransport();
      final store = QalamixMemoryTokenStore();
      final session = QalamixSession.testInstance(
        QalamixApi(transport: transport),
        tokenStore: store,
      );
      await session.restore();
      expect(session.token, isNull);
      expect(session.isLoggedIn, isFalse);
      expect(transport.requests, isEmpty);
    });
  });

  group('real layered templates (GET /templates/:id/design)', () {
    // Fixture built from the fixed design schema + the tpl-01.svg
    // content ("Simple Birthday Card"): 800x1000 page on #F59E0B,
    // 2 circle shapes, 1 stroke-only frame, 4 text layers, with the
    // layers at the TOP level (siblings of `page`). Verified
    // against the live endpoint on 3 Dec 2026: the real design for
    // this template has the same shape and the same 7 layers.
    Map<String, dynamic> tpl01Design() =>
        jsonDecode(_tpl01DesignJson) as Map<String, dynamic>;

    const freeTemplate = QalamixRemoteTemplate(
      id: 'tpl-01',
      name: 'Simple Birthday Card',
      category: 'Birthday',
      isPremium: false,
      enabled: true,
    );

    test('api fetches the design and sends the token when available',
        () async {
      final transport = FakeTransport();
      final api = QalamixApi(transport: transport);
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/templates/tpl-01/design'] =
          (200, _tpl01DesignJson);
      final design = await api.templateDesign(
        freeTemplate,
        token: 'jwt-1',
      );
      expect(design['templateId'], 'tpl-01');
      expect(design['name'], 'Simple Birthday Card');
      final authHeader = transport.requests.single.$3?['Authorization'];
      expect(authHeader, 'Bearer jwt-1');
    });

    test('api fetches a free design with no token and no auth header',
        () async {
      final transport = FakeTransport();
      final api = QalamixApi(transport: transport);
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/templates/tpl-01/design'] =
          (200, _tpl01DesignJson);
      final design = await api.templateDesign(freeTemplate);
      expect(design['templateId'], 'tpl-01');
      expect(
        transport.requests.single.$3?['Authorization'],
        isNull,
      );
    });

    test('api throws a readable error when the design is missing',
        () async {
      final transport = FakeTransport();
      final api = QalamixApi(transport: transport);
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/templates/tpl-01/design'] =
          (404, '{"error":"Not found"}');
      expect(
        () => api.templateDesign(freeTemplate),
        throwsA(
          isA<QalamixApiException>().having(
            (e) => e.message,
            'message',
            'Not found',
          ),
        ),
      );
    });

    test('api rejects a payload with no usable page/layers', () async {
      final transport = FakeTransport();
      final api = QalamixApi(transport: transport);
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/templates/tpl-01/design'] =
          (200, '{"version":1,"templateId":"tpl-01","page":{"width":800}}');
      expect(
        () => api.templateDesign(freeTemplate),
        throwsA(
          isA<QalamixApiException>().having(
            (e) => e.message,
            'message',
            'This template has no layered design yet.',
          ),
        ),
      );
    });

    test('premium design without a token throws before any request',
        () async {
      final transport = FakeTransport();
      final api = QalamixApi(transport: transport);
      const premium = QalamixRemoteTemplate(
        id: 't-premium',
        name: 'Wedding Invitation Gold',
        category: 'Wedding',
        isPremium: true,
        enabled: true,
      );
      expect(
        () => api.templateDesign(premium),
        throwsA(isA<QalamixApiException>()),
      );
      expect(transport.requests, isEmpty);
    });

    test('fixture parses into an editable project', () {
      final project = DesignProject.fromTemplateDesign(
        tpl01Design(),
        templateName: 'Simple Birthday Card',
      );
      expect(project, isNotNull);
      final page = project!.pages.single;
      // Page background + size come from the design, not a default.
      expect(page.width, 800);
      expect(page.height, 1000);
      expect(page.backgroundColor.value, 0xFFF59E0B);
      // Layer count: 2 circles + 1 frame + 4 texts.
      expect(page.layers, hasLength(7));
      // The text layers are ordinary editable text layers.
      final texts =
          page.layers.where((l) => l.type == LayerType.text).toList();
      expect(texts, hasLength(4));
      expect(
        texts.map((l) => l.text),
        containsAll(<String>[
          'Simple Birthday',
          'Card',
          'Happy Birthday!',
          "You're invited!",
        ]),
      );
      expect(texts.every((l) => l.fontFamily == 'PlusJakartaSans'), isTrue);
      expect(texts.every((l) => l.isRtl == false), isTrue);
      // The circles parse as circle shapes with their fills.
      final circles = page.layers
          .where((l) =>
              l.type == LayerType.shape && l.shapeKind == 'circle')
          .toList();
      expect(circles, hasLength(2));
      expect(circles.first.textColor.value, 0xFFFFFFFF);
      // The frame is a stroke-only rect: transparent fill, white
      // 4pt stroke, rounded corners.
      final frame = page.layers.firstWhere((l) => l.name == 'Frame');
      expect(frame.type, LayerType.shape);
      expect(frame.shapeKind, 'rect');
      expect(frame.textColor.value, 0x00000000);
      expect(frame.shapeStrokeColor.value, 0xFFFFFFFF);
      expect(frame.shapeStrokeWidth, 4);
      expect(frame.borderRadius, 24);
      expect(frame.opacity, 0.5);
      // Project id follows the online-template convention.
      expect(project.id, startsWith('proj_tpl_online_'));
      // Round-trip through encode/decode keeps every layer.
      final restored = DesignProject.decode(project.encode());
      expect(restored.pages.single.layers, hasLength(7));
      expect(
        restored.pages.single.layers
            .where((l) => l.type == LayerType.text)
            .map((l) => l.text),
        contains('Happy Birthday!'),
      );
    });

    test('layers without ids get stable ids', () {
      final design = <String, dynamic>{
        'version': 1,
        'templateId': 'tpl-x',
        'name': 'No Ids',
        'page': <String, dynamic>{
          'width': 800,
          'height': 1000,
          'backgroundColor': '#FFFFFF',
        },
        'layers': <dynamic>[
          <String, dynamic>{
            'type': 'text',
            'text': 'Hello',
            'x': 10,
            'y': 10,
            'width': 100,
            'height': 40,
          },
        ],
      };
      final project = DesignProject.fromTemplateDesign(
        design,
        templateName: 'No Ids',
      );
      expect(project, isNotNull);
      expect(project!.pages.single.layers.single.id, 'lyr_0');
    });

    test('invalid designs fall back (null project, never a crash)', () {
      // No page at all.
      expect(
        DesignProject.fromTemplateDesign(
          <String, dynamic>{'version': 1, 'templateId': 'tpl-x'},
          templateName: 'Broken',
        ),
        isNull,
      );
      // Empty layers.
      expect(
        DesignProject.fromTemplateDesign(
          <String, dynamic>{
            'version': 1,
            'templateId': 'tpl-x',
            'page': <String, dynamic>{
              'width': 800,
              'height': 1000,
            },
            'layers': <dynamic>[],
          },
          templateName: 'Empty',
        ),
        isNull,
      );
      // Layers that are not objects at all.
      expect(
        DesignProject.fromTemplateDesign(
          <String, dynamic>{
            'version': 1,
            'templateId': 'tpl-x',
            'page': <String, dynamic>{
              'width': 800,
              'height': 1000,
            },
            'layers': <dynamic>['nope', 42],
          },
          templateName: 'Garbage',
        ),
        isNull,
      );
      // The validator agrees: none of these is a usable design.
      expect(qalamixIsTemplateDesignJson(<String, dynamic>{}), isFalse);
      expect(
        qalamixIsTemplateDesignJson(<String, dynamic>{
          'page': <String, dynamic>{
            'width': 800,
            'height': 1000,
          },
          'layers': <dynamic>[],
        }),
        isFalse,
      );
      expect(
        qalamixIsTemplateDesignJson(tpl01Design()),
        isTrue,
      );
    });

    test('session refuses a premium design before any network/disk',
        () async {
      final transport = FakeTransport();
      final session =
          QalamixSession.testInstance(QalamixApi(transport: transport));
      expect(session.isPremium, isFalse);
      const premium = QalamixRemoteTemplate(
        id: 't-premium',
        name: 'Wedding Invitation Gold',
        category: 'Wedding',
        isPremium: true,
        enabled: true,
      );
      expect(
        () => session.fetchTemplateDesign(premium),
        throwsA(
          isA<QalamixApiException>().having(
            (e) => e.message,
            'message',
            'This template needs Qalamix PRO.',
          ),
        ),
      );
      expect(transport.requests, isEmpty);
    });

    test('session caches the design on disk; re-open is instant',
        () async {
      // path_provider has no platform channel in unit tests, so the
      // documents dir is mocked to a temp dir for this test only.
      final tempDir =
          Directory.systemTemp.createTempSync('qalamix_design_cache_');
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
          }
          return null;
        },
      );
      final transport = FakeTransport();
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/templates/tpl-01/design'] =
          (200, _tpl01DesignJson);
      final session =
          QalamixSession.testInstance(QalamixApi(transport: transport));
      final first = await session.fetchTemplateDesign(freeTemplate);
      expect(first, isNotNull);
      expect(first!['templateId'], 'tpl-01');
      // The cached file on disk is obfuscated, not plain JSON — but
      // it still decodes back to the design in memory.
      final cachedFiles = tempDir
          .listSync(recursive: true)
          .whereType<File>()
          .toList();
      expect(cachedFiles, hasLength(1));
      final rawCache = cachedFiles.single.readAsBytesSync();
      expect(
        utf8.decode(rawCache, allowMalformed: true),
        isNot(contains('Happy Birthday')),
      );
      final decodedCache = jsonDecode(
        utf8.decode(qalamixDeobfuscateBytes(rawCache, 'tpl-01')),
      );
      expect(decodedCache, isA<Map<String, dynamic>>());
      expect(
        (decodedCache as Map<String, dynamic>)['templateId'],
        'tpl-01',
      );
      // Second fetch serves the cache: no second network request.
      final second = await session.fetchTemplateDesign(freeTemplate);
      expect(second, isNotNull);
      expect(second!['templateId'], 'tpl-01');
      expect(transport.requests, hasLength(1));
    });

    test('session returns null (not a crash) when the design fetch fails',
        () async {
      final tempDir =
          Directory.systemTemp.createTempSync('qalamix_design_fail_');
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
          }
          return null;
        },
      );
      final transport = FakeTransport();
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/templates/tpl-01/design'] =
          (404, '{"error":"Not found"}');
      final session =
          QalamixSession.testInstance(QalamixApi(transport: transport));
      expect(await session.fetchTemplateDesign(freeTemplate), isNull);
    });
  });
}

/// Fixture: the tpl-01 "Simple Birthday Card" design, built from the
/// fixed /design schema and the SVG's content — 800x1000 page on
/// #F59E0B, with 2 circle shapes, 1 stroke-only frame and 4 text
/// layers at the TOP level (siblings of `page`).
const String _tpl01DesignJson = '''
{
  "version": 1,
  "templateId": "tpl-01",
  "name": "Simple Birthday Card",
  "page": {
    "width": 800,
    "height": 1000,
    "backgroundColor": "#F59E0B"
  },
  "layers": [
      {"id": "lyr_circle_1", "name": "Circle Top", "type": "shape", "x": 60, "y": 60, "width": 120, "height": 120, "shapeKind": "circle", "textColor": "#FFFFFF", "opacity": 0.35},
      {"id": "lyr_circle_2", "name": "Circle Bottom", "type": "shape", "x": 620, "y": 820, "width": 140, "height": 140, "shapeKind": "circle", "textColor": "#FDE68A", "opacity": 0.5},
      {"id": "lyr_frame", "name": "Frame", "type": "shape", "x": 40, "y": 40, "width": 720, "height": 920, "shapeKind": "rect", "borderRadius": 24, "textColor": "transparent", "shapeStrokeColor": "#ffffff", "shapeStrokeWidth": 4, "opacity": 0.5},
      {"id": "lyr_t1", "name": "Title Line 1", "type": "text", "x": 80, "y": 120, "width": 640, "height": 80, "text": "Simple Birthday", "fontFamily": "PlusJakartaSans", "fontSize": 44, "fontWeight": 700, "textColor": "#FFFFFF", "textAlign": "center", "isRtl": false},
      {"id": "lyr_t2", "name": "Title Line 2", "type": "text", "x": 80, "y": 210, "width": 640, "height": 90, "text": "Card", "fontFamily": "PlusJakartaSans", "fontSize": 64, "fontWeight": 800, "textColor": "#FFFFFF", "textAlign": "center", "isRtl": false},
      {"id": "lyr_t3", "name": "Greeting", "type": "text", "x": 80, "y": 420, "width": 640, "height": 70, "text": "Happy Birthday!", "fontFamily": "PlusJakartaSans", "fontSize": 40, "fontWeight": 700, "textColor": "#FFFFFF", "textAlign": "center", "isRtl": false},
      {"id": "lyr_t4", "name": "Invite", "type": "text", "x": 80, "y": 520, "width": 640, "height": 60, "text": "You're invited!", "fontFamily": "PlusJakartaSans", "fontSize": 30, "fontWeight": 500, "textColor": "#FFFBEB", "textAlign": "center", "isRtl": false}
  ]
}
''';
