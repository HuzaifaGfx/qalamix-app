// AI Chat error reporting — the generic "Something went wrong" bubble
// hid the real failure, and the chat call tripped the transport's 20s
// response timeout while the backend waits up to 120s on the model.
//
// Covers, with a fake transport (no network):
//  * TLS handshake / certificate / protocol failures surface as a
//    QalamixApiException with an honest, distinct message (not the
//    generic swallower, and not blamed on the user's connection), and
//  * the AI chat call uses the 120s response timeout while other calls
//    keep the transport default.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/online/qalamix_api.dart';

/// Fake transport that records the response timeout each request asked
/// for, and either throws a configured transport error or answers with
/// canned JSON per path.
class _RecordingTransport implements QalamixTransport {
  _RecordingTransport({this.error, Map<String, String>? bodies})
      : bodies = bodies ?? const {};

  final Object? error;
  final Map<String, String> bodies;

  final List<Duration?> responseTimeouts = [];
  final List<String> paths = [];

  @override
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  }) async {
    responseTimeouts.add(responseTimeout);
    paths.add(uri.path);
    if (error != null) throw error!;
    final canned = bodies[uri.path];
    if (canned != null) return (200, canned);
    return (200, jsonEncode(<String, dynamic>{'reply': 'hi'}));
  }

  @override
  Future<(int, List<int>)> download(
    Uri uri, {
    Map<String, String>? headers,
  }) async =>
      (404, <int>[]);

  @override
  Future<(int, List<int>)> upload(
    Uri uri, {
    Map<String, String>? headers,
    required String fieldName,
    required String fileName,
    required List<int> bytes,
    Map<String, String>? fields,
  }) async =>
      (404, <int>[]);
}

void main() {
  group('AI chat error reporting', () {
    test('handshake failure surfaces as QalamixApiException', () async {
      final api = QalamixApi(
        transport: _RecordingTransport(
          error: const HandshakeException(
            'Connection terminated during handshake',
          ),
        ),
      );
      try {
        await api.chat('hey', token: 't');
        fail('expected QalamixApiException');
      } on QalamixApiException catch (e) {
        expect(e.message, contains('secure connection'));
        expect(e.message, isNot(contains('You are offline')));
      }
    });

    test('certificate failure surfaces as QalamixApiException', () async {
      final api = QalamixApi(
        transport: _RecordingTransport(
          error: const CertificateException('certificate verify failed'),
        ),
      );
      try {
        await api.chat('hey', token: 't');
        fail('expected QalamixApiException');
      } on QalamixApiException catch (e) {
        expect(e.message, contains('certificate'));
        expect(e.message, isNot(contains('You are offline')));
      }
    });

    test('dropped connection surfaces as QalamixApiException', () async {
      final api = QalamixApi(
        transport: _RecordingTransport(
          error: HttpException('Connection closed before full header was received'),
        ),
      );
      try {
        await api.chat('hey', token: 't');
        fail('expected QalamixApiException');
      } on QalamixApiException catch (e) {
        expect(e.message, contains('closed unexpectedly'));
      }
    });

    test('chat uses the 120s timeout, other calls keep the default',
        () async {
      final transport = _RecordingTransport(
        bodies: <String, String>{'/api/qalamix/ai/faqs': '[]'},
      );
      final api = QalamixApi(transport: transport);
      await api.chat('hey', token: 't');
      await api.faqs();
      expect(transport.paths, <String>[
        '/api/qalamix/ai/chat',
        '/api/qalamix/ai/faqs',
      ]);
      expect(transport.responseTimeouts, <Duration?>[
        const Duration(seconds: 120),
        null,
      ]);
    });
  });
}
