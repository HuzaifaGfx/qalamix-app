// AI Chat audit fixes — contract, history, counting and auto-fit tests.
//
// * Tool contract (audit F3–F6): the app's `kAiToolSpecs` must match the
//   backend's `AI_CHAT_TOOLS` declarations (names, required params,
//   declared properties). The backend contract is embedded here as data
//   — copied from the live backend (`index.js`, verified 2026-12-07)
//   plus the new tools the backend fix adds (`getProjectState`,
//   `findText`, `deleteLayer`, `moveLayerTo`). If either side drifts,
//   this test fails the build instead of the user finding out in chat.
// * History trimming (F1/F10) + functionCall history (F2).
// * Per-turn counting (F9): `turnId` in the chat body, `turnId` /
//   `fromChat` as multipart fields on chat-driven image calls.
// * Auto-fit engine (option D / G4) + page-gradient round-trip (F6).
library;

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/engine/ai_tools.dart';
import 'package:qalam_studio/engine/text_autofit.dart';
import 'package:qalam_studio/models/design_project.dart';
import 'package:qalam_studio/online/qalamix_api.dart';
import 'package:qalam_studio/ui/ai_chat_screen.dart';

/// The backend's tool declarations, as data. Source: live backend
/// `AI_CHAT_TOOLS` (verified against `/opt/qalamix-backend/index.js`
/// on 2026-12-07) plus the tools the backend audit fix adds
/// (`getProjectState`, `findText`, `deleteLayer`, `moveLayerTo` —
/// see `qalamix-ai-chat-backend-fixes.patch`). `properties` lists the
/// parameter names the backend declares; `required` the ones it
/// requires. The app may declare extra convenience parameters
/// (e.g. `shape` on addSticker), but it must never miss a backend
/// one or require something different.
const Map<String, ({List<String> properties, List<String> required})>
    kBackendToolContract = {
  'removeBackground': (properties: <String>[], required: <String>[]),
  'enhanceImage': (properties: <String>[], required: <String>[]),
  'getProjectState': (properties: <String>[], required: <String>[]),
  'findText': (
    properties: <String>['text'],
    required: <String>['text'],
  ),
  'addText': (
    properties: <String>['text', 'fontSize', 'color', 'bold'],
    required: <String>['text'],
  ),
  'editText': (
    properties: <String>['layerId', 'text', 'fontSize', 'color', 'bold'],
    required: <String>[],
  ),
  'openTemplate': (
    properties: <String>['templateId', 'templateName'],
    required: <String>[],
  ),
  'createTemplate': (
    properties: <String>['name', 'category'],
    required: <String>['name'],
  ),
  'addSticker': (
    properties: <String>['stickerId', 'stickerName', 'category'],
    required: <String>[],
  ),
  'changeBackground': (
    properties: <String>['color', 'gradientColors'],
    required: <String>[],
  ),
  'moveLayerTo': (
    properties: <String>['layerId', 'x', 'y'],
    required: <String>['x', 'y'],
  ),
  'reorderLayer': (
    properties: <String>['layerId', 'direction'],
    required: <String>['direction'],
  ),
  'duplicateLayer': (
    properties: <String>['layerId'],
    required: <String>[],
  ),
  'deleteLayer': (
    properties: <String>['layerId'],
    required: <String>[],
  ),
};

/// Fake transport that records request bodies, timeouts and upload
/// fields (no network).
class _RecordingTransport implements QalamixTransport {
  final List<String?> bodies = [];
  final List<Duration?> responseTimeouts = [];
  final List<Map<String, String>?> uploadFields = [];
  Map<String, dynamic> chatReply = <String, dynamic>{'reply': 'hi'};

  @override
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  }) async {
    bodies.add(body);
    responseTimeouts.add(responseTimeout);
    if (uri.path.endsWith('/ai/chat')) return (200, jsonEncode(chatReply));
    return (404, '{"error":"not found"}');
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
  }) async {
    uploadFields.add(fields);
    // Minimal PNG magic — enough for the client to accept the bytes.
    return (200, <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  }
}

void main() {
  group('tool contract (backend declarations vs kAiToolSpecs)', () {
    test('same tool names on both sides', () {
      expect(
        kAiToolSpecs.map((s) => s.name).toSet(),
        kBackendToolContract.keys.toSet(),
      );
    });

    test('every backend property exists in the app spec', () {
      for (final entry in kBackendToolContract.entries) {
        final spec =
            kAiToolSpecs.firstWhere((s) => s.name == entry.key);
        final props = (spec.parameters['properties'] as Map).keys.cast<String>();
        for (final prop in entry.value.properties) {
          expect(props, contains(prop),
              reason: '${entry.key} is missing $prop in the app spec');
        }
      }
    });

    test('required params match the backend exactly', () {
      for (final entry in kBackendToolContract.entries) {
        final spec =
            kAiToolSpecs.firstWhere((s) => s.name == entry.key);
        final required = (spec.parameters['required'] as List?)
                ?.cast<String>() ??
            <String>[];
        expect(required, unorderedEquals(entry.value.required),
            reason: '${entry.key} required params drifted');
      }
    });

    test('reorderLayer direction enum matches the backend', () {
      final spec =
          kAiToolSpecs.firstWhere((s) => s.name == 'reorderLayer');
      final props = spec.parameters['properties'] as Map;
      expect(
        (props['direction'] as Map)['enum'],
        ['forward', 'backward', 'front', 'back'],
      );
    });

    test('changeBackground gradientColors is an array of strings', () {
      final spec =
          kAiToolSpecs.firstWhere((s) => s.name == 'changeBackground');
      final props = spec.parameters['properties'] as Map;
      expect((props['gradientColors'] as Map)['type'], 'array');
    });

    test('deleteLayer is declared and requires confirmation', () {
      final spec =
          kAiToolSpecs.firstWhere((s) => s.name == 'deleteLayer');
      expect(spec.requiresConfirmation, isTrue);
    });
  });

  group('history trimming (F1/F10)', () {
    List<Map<String, dynamic>> userModel(int n) => List.generate(n, (i) {
          final user = i.isEven;
          return <String, dynamic>{
            'role': user ? 'user' : 'model',
            'content': 'message $i',
          };
        });

    test('caps at 16 entries', () {
      final trimmed = trimAiChatHistory(userModel(40));
      expect(trimmed.length, 16);
      expect(trimmed.first['role'], 'user');
      expect(trimmed.last['content'], 'message 39');
    });

    test('drops leading model entries so history starts with a user', () {
      final entries = <Map<String, dynamic>>[
        {'role': 'model', 'content': 'old reply'},
        {'role': 'user', 'content': 'hi'},
        {'role': 'model', 'content': 'hello'},
      ];
      final trimmed = trimAiChatHistory(entries);
      expect(trimmed.first['role'], 'user');
      expect(trimmed.first['content'], 'hi');
    });

    test('drops a function result whose functionCall was cut', () {
      final entries = <Map<String, dynamic>>[
        {'role': 'user', 'content': 'add text'},
        {
          'role': 'model',
          'functionCall': {'name': 'addText', 'args': {'text': 'Hi'}},
        },
        {'role': 'function', 'name': 'addText', 'content': 'done'},
        {'role': 'user', 'content': 'thanks'},
      ];
      // Cutting to 2 keeps only [function, user] — the orphaned
      // function result must go, leaving just the user turn.
      final trimmed = trimAiChatHistory(entries, maxItems: 2);
      expect(trimmed, [
        {'role': 'user', 'content': 'thanks'},
      ]);
    });

    test('keeps a function result whose call is right before it', () {
      final entries = <Map<String, dynamic>>[
        {'role': 'user', 'content': 'add text'},
        {
          'role': 'model',
          'functionCall': {'name': 'addText', 'args': {'text': 'Hi'}},
        },
        {'role': 'function', 'name': 'addText', 'content': 'done'},
      ];
      final trimmed = trimAiChatHistory(entries);
      expect(trimmed.length, 3);
      expect(trimmed[1]['functionCall']['name'], 'addText');
      expect(trimmed[2]['role'], 'function');
    });

    test('truncates text over 2000 chars', () {
      final entries = <Map<String, dynamic>>[
        {'role': 'user', 'content': 'x' * 2500},
      ];
      final trimmed = trimAiChatHistory(entries);
      expect((trimmed.single['content'] as String).length, 2000);
    });
  });

  group('functionCall history (F2)', () {
    test('tool rows persist the full call incl. thought_signature', () {
      final row = AiChatMessage.tool(
        'editText',
        'Editing text — done',
        functionCall: <String, dynamic>{
          'name': 'editText',
          'args': {'text': 'Muse'},
          'thought_signature': 'sig-abc',
        },
      )..toolResult = "Updated the text layer (text 'Muse').";
      final restored = AiChatMessage.fromJson(row.toJson());
      expect(restored.functionCall?['name'], 'editText');
      expect(restored.functionCall?['thought_signature'], 'sig-abc');
      expect(restored.toolResult, contains('Muse'));
    });

    test('AiFunctionCall parses snake_case thought_signature', () {
      final call = AiFunctionCall.fromJson(<String, dynamic>{
        'name': 'editText',
        'args': {'text': 'Muse'},
        'thought_signature': 'sig-1',
      });
      expect(call.thoughtSignature, 'sig-1');
      // The history part uses the backend's snake_case key, never
      // the camelCase spelling.
      expect(call.toHistoryPart(), containsPair('thought_signature', 'sig-1'));
      expect(call.toHistoryPart().containsKey('thoughtSignature'), isFalse);
    });

    test('chat reply parses remaining uses and limit', () {
      final reply = AiChatReply.fromJson(<String, dynamic>{
        'reply': 'hi',
        'remaining': 7,
        'limit': 10,
      });
      expect(reply.remainingUses, 7);
      expect(reply.dailyLimit, 10);
    });
  });

  group('per-turn counting (F9)', () {
    test('chat sends the turnId in the body', () async {
      final transport = _RecordingTransport();
      final api = QalamixApi(transport: transport);
      await api.chat('hi', token: 't', turnId: 'turn_1');
      final body =
          jsonDecode(transport.bodies.single!) as Map<String, dynamic>;
      expect(body['turnId'], 'turn_1');
      expect(transport.responseTimeouts.single,
          const Duration(seconds: 120));
    });

    test('chat-driven image calls send turnId/fromChat as fields',
        () async {
      final transport = _RecordingTransport();
      final api = QalamixApi(transport: transport);
      await api.removeBackground(
        Uint8List.fromList(<int>[1, 2, 3]),
        token: 't',
        turnId: 'turn_1',
        fromChat: true,
      );
      expect(transport.uploadFields.single,
          {'turnId': 'turn_1', 'fromChat': 'true'});
    });

    test('standalone image calls send no fields', () async {
      final transport = _RecordingTransport();
      final api = QalamixApi(transport: transport);
      await api.enhanceImage(
        Uint8List.fromList(<int>[1, 2, 3]),
        token: 't',
      );
      expect(transport.uploadFields.single, isNull);
    });
  });

  group('auto-fit engine (option D / G4)', () {
    AutoFitResult fit(
      String text, {
      double fontSize = 44,
      double innerWidth = 800,
      double currentHeight = 200,
      double maxHeight = 600,
    }) =>
        autoFitText(
          text: text,
          fontFamily: 'PlusJakartaSans',
          fontSize: fontSize,
          fontWeight: 400,
          lineHeight: 1.35,
          letterSpacing: 0,
          isRtl: false,
          innerWidth: innerWidth,
          currentHeight: currentHeight,
          maxHeight: maxHeight,
        );

    test('short text keeps its size', () {
      final result = fit('Hi');
      expect(result.fontSize, 44);
      expect(result.height, 200);
      expect(result.overflow, isFalse);
    });

    test('long text shrinks instead of overflowing', () {
      final result = fit('A very long line of text ' * 20,
          innerWidth: 200, currentHeight: 200);
      expect(result.fontSize, lessThan(44));
      expect(result.fontSize, greaterThanOrEqualTo(kAutoFitMinFontSize));
      expect(result.overflow, isFalse);
    });

    test('impossible text reports overflow at the floor', () {
      final result = fit('A very long line of text ' * 40,
          innerWidth: 100, currentHeight: 40, maxHeight: 40);
      expect(result.fontSize, kAutoFitMinFontSize);
      expect(result.overflow, isTrue);
    });
  });

  group('page gradient (F6)', () {
    test('DocumentPage round-trips a gradient background', () {
      final page = DocumentPage(
        id: 'page_1',
        title: 'Design 1',
        width: 1080,
        height: 1350,
        backgroundColor: const Color(0xFFF59E0B),
        backgroundGradientColors: const [
          Color(0xFFF59E0B),
          Color(0xFFB45309),
        ],
        backgroundGradientDirection: 'vertical',
        layers: const [],
      );
      final restored = DocumentPage.fromJson(page.toJson());
      expect(restored.hasBackgroundGradient, isTrue);
      expect(restored.backgroundGradientColors.length, 2);
      expect(restored.backgroundColor, const Color(0xFFF59E0B));
      expect(restored.backgroundGradientDirection, 'vertical');
    });

    test('a page without a gradient stays solid', () {
      final page = DocumentPage(
        id: 'page_1',
        title: 'Design 1',
        layers: <DesignLayer>[],
      );
      final restored = DocumentPage.fromJson(page.toJson());
      expect(restored.hasBackgroundGradient, isFalse);
      expect(restored.backgroundGradientColors, isEmpty);
    });
  });
}
