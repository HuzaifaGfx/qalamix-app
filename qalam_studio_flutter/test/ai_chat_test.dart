// AI Chat — tool registry, chat history, FAQ cache + screen widget tests.
//
// Covers the contract with POST /api/qalamix/ai/chat and
// GET /api/qalamix/ai/faqs using fake transports (no network), the
// Studio-tool registry rules (unknown tools fail loudly, dangerous
// tools need confirmation, handler failures become result strings),
// and the screen's send → tool-call → final-reply flow.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/engine/ai_tools.dart';
import 'package:qalam_studio/online/qalamix_api.dart';
import 'package:qalam_studio/ui/ai_chat_screen.dart';

/// Minimal fake transport: canned JSON per method + URL, and a log of
/// request bodies (so tests can assert the function results sent back).
class FakeChatTransport implements QalamixTransport {
  final Map<String, (int, String)> jsonResponses = {};
  final List<String?> requestBodies = [];
  final List<Uri> requestUris = [];

  @override
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  }) async {
    requestUris.add(uri);
    requestBodies.add(body);
    final key = '$method $uri';
    final response = jsonResponses[key];
    if (response == null) return (404, '{"error":"not found"}');
    return response;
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

/// Fake transport that answers successive /ai/chat calls from a script
/// (first call → tool call, second call → final reply).
class ScriptedChatTransport extends FakeChatTransport {
  ScriptedChatTransport(this.chatScript);

  final List<Map<String, dynamic>> chatScript;

  @override
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  }) async {
    requestUris.add(uri);
    requestBodies.add(body);
    if (uri.path.endsWith('/ai/chat') && chatScript.isNotEmpty) {
      return (200, jsonEncode(chatScript.removeAt(0)));
    }
    final key = '$method $uri';
    final response = jsonResponses[key];
    if (response == null) return (404, '{"error":"not found"}');
    return response;
  }
}

/// Mocks path_provider's documents dir to a fresh temp dir.
Future<Directory> mockDocsDir(String tag) async {
  final tempDir = Directory.systemTemp.createTempSync('qalamix_ai_chat_$tag');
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
  return tempDir;
}

void unmockDocsDir(Directory tempDir) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    null,
  );
  try {
    tempDir.deleteSync(recursive: true);
  } catch (_) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AiToolRegistry', () {
    test('executes a safe tool and returns its result', () async {
      final registry = AiToolRegistry(<String, AiToolHandler>{
        'addText': (args) async => "Added text: '${args['text']}'.",
      });
      expect(
        await registry.execute('addText', <String, dynamic>{'text': 'Hi'}),
        "Added text: 'Hi'.",
      );
    });

    test('unknown tool throws AiToolException', () async {
      final registry = AiToolRegistry.empty();
      expect(
        () => registry.execute('nope', <String, dynamic>{}),
        throwsA(isA<AiToolException>()),
      );
    });

    test('constructor rejects a name with no spec', () {
      expect(
        () => AiToolRegistry(<String, AiToolHandler>{
          'generatePoster': (_) async => 'nope',
        }),
        throwsArgumentError,
      );
    });

    test('deleteLayer is the only dangerous tool', () {
      final dangerous =
          kAiToolSpecs.where((s) => s.requiresConfirmation).toList();
      expect(dangerous.map((s) => s.name), ['deleteLayer']);
      expect(
        kAiToolSpecs.map((s) => s.name),
        containsAll(<String>[
          'removeBackground',
          'enhanceImage',
          'getProjectState',
          'findText',
          'addText',
          'editText',
          'openTemplate',
          'createTemplate',
          'addSticker',
          'changeBackground',
          'moveLayerTo',
          'reorderLayer',
          'duplicateLayer',
          'deleteLayer',
        ]),
      );
      // moveLayer is gone: it meant opposite things on the two sides
      // (audit F3) and is replaced by moveLayerTo + reorderLayer.
      expect(kAiToolSpecs.map((s) => s.name), isNot(contains('moveLayer')));
      // No poster generation tool exists (cancelled by the user).
      expect(
        kAiToolSpecs.map((s) => s.name),
        isNot(contains('generatePoster')),
      );
    });

    test('every spec has a description and an object schema', () {
      for (final spec in kAiToolSpecs) {
        expect(spec.description, isNotEmpty);
        expect(spec.parameters['type'], 'object');
        expect(spec.parameters['properties'], isA<Map>());
      }
    });

    test('a throwing handler becomes a failure result, not a crash',
        () async {
      final registry = AiToolRegistry(<String, AiToolHandler>{
        'addText': (_) async => throw StateError('boom'),
      });
      final result =
          await registry.execute('addText', <String, dynamic>{});
      expect(result, contains('failed'));
    });
  });

  group('AiChatMessage history', () {
    test('round-trips through toJson/fromJson', () {
      final original = AiChatMessage(
        role: AiChatRole.tool,
        text: 'Adding text — done',
        toolName: 'addText',
        toolResult: "Added text: 'Hi'.",
      );
      final restored = AiChatMessage.fromJson(original.toJson());
      expect(restored.role, AiChatRole.tool);
      expect(restored.toolName, 'addText');
      expect(restored.toolResult, "Added text: 'Hi'.");
    });

    test('toHistoryJson shapes user / model / function entries', () {
      expect(
        AiChatMessage.user('hi').toHistoryJson(),
        <String, dynamic>{'role': 'user', 'content': 'hi'},
      );
      expect(
        AiChatMessage.model('hello').toHistoryJson(),
        <String, dynamic>{'role': 'model', 'content': 'hello'},
      );
      final tool = AiChatMessage.tool('addText', 'Adding text — done')
        ..toolResult = "Added text: 'Hi'.";
      expect(
        tool.toHistoryJson(),
        <String, dynamic>{
          'role': 'function',
          'name': 'addText',
          'content': "Added text: 'Hi'.",
        },
      );
      // Errors are never sent to the backend.
      expect(AiChatMessage.error('boom').toHistoryJson(), isNull);
    });

    test('history store saves and loads; FAQ cache round-trips',
        () async {
      final tempDir = await mockDocsDir('store');
      addTearDown(() => unmockDocsDir(tempDir));
      await AiChatHistoryStore.save(<AiChatMessage>[
        AiChatMessage.user('is text ko bada kar do'),
        AiChatMessage.model('Done.', fromFaq: true),
        AiChatMessage.error('never saved'),
      ]);
      final loaded = await AiChatHistoryStore.load();
      expect(loaded.map((m) => m.text),
          ['is text ko bada kar do', 'Done.']);
      expect(loaded.last.fromFaq, isTrue);

      await AiFaqCache.save(<AiFaq>[
        const AiFaq(id: 'f1', question: 'Q?', answer: 'A.'),
      ]);
      final faqs = await AiFaqCache.load();
      expect(faqs.single.question, 'Q?');
    });
  });

  group('AiChatScreen', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await mockDocsDir('screen');
    });

    tearDown(() => unmockDocsDir(tempDir));

    testWidgets('sends a message and shows the reply', (tester) async {
      final transport = FakeChatTransport();
      transport.jsonResponses[
              'POST https://api.traceverisys.com/api/qalamix/ai/chat'] =
          (200, jsonEncode(<String, dynamic>{'reply': 'Hello from AI!'}));
      await tester.pumpWidget(
        MaterialApp(
          home: AiChatScreen(
            api: QalamixApi(transport: transport),
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'hi there');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(find.text('hi there'), findsOneWidget);
      expect(find.text('Hello from AI!'), findsOneWidget);
    });

    testWidgets('runs a tool call, shows it, then shows the final reply',
        (tester) async {
      Map<String, dynamic>? seenArgs;
      final registry = AiToolRegistry(<String, AiToolHandler>{
        'addText': (args) async {
          seenArgs = args;
          return "Added text: '${args['text']}'.";
        },
      });
      final transport = ScriptedChatTransport(<Map<String, dynamic>>[
        <String, dynamic>{
          'reply': '',
          'functionCalls': <dynamic>[
            <String, dynamic>{
              'name': 'addText',
              'args': <String, dynamic>{'text': 'Eid Mubarak'},
            },
          ],
        },
        <String, dynamic>{'reply': 'Text added for you.'},
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: AiChatScreen(
            api: QalamixApi(transport: transport),
            tools: registry,
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'add Eid text');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(seenArgs?['text'], 'Eid Mubarak');
      expect(find.text('Adding text — done'), findsOneWidget);
      expect(find.text('Text added for you.'), findsOneWidget);
      // The second chat call carried the tool result in history
      // (request bodies also include the FAQs refresh with a null body).
      final chatBodies =
          transport.requestBodies.where((b) => b != null).toList();
      expect(chatBodies.length, 2);
      final secondBody =
          jsonDecode(chatBodies[1] ?? '') as Map<String, dynamic>;
      final history = secondBody['history'] as List;
      expect(
        history.any((e) =>
            e is Map &&
            e['role'] == 'function' &&
            e['name'] == 'addText'),
        isTrue,
      );
    });

    testWidgets('FAQ sheet shows pulled FAQs; tap shows the answer',
        (tester) async {
      final transport = FakeChatTransport();
      transport.jsonResponses[
              'GET https://api.traceverisys.com/api/qalamix/ai/faqs'] =
          (200, jsonEncode(<dynamic>[
            <String, dynamic>{
              'id': 'f1',
              'question': 'Is Qalamix free?',
              'answer': 'Yes, with premium extras.',
            },
          ]));
      await tester.pumpWidget(
        MaterialApp(
          home: AiChatScreen(
            api: QalamixApi(transport: transport),
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.help_outline_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Is Qalamix free?'), findsOneWidget);
      await tester.tap(find.text('Is Qalamix free?'));
      await tester.pumpAndSettle();
      expect(find.text('Yes, with premium extras.'), findsOneWidget);
      expect(find.text('FAQ'), findsOneWidget);
    });

    testWidgets('logged-out screen disables sending', (tester) async {
      final transport = FakeChatTransport();
      await tester.pumpWidget(
        MaterialApp(
          home: AiChatScreen(
            api: QalamixApi(transport: transport),
            token: null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Log in to use AI Chat'), findsOneWidget);
      final sendButton = tester.widget<FilledButton>(
        find.ancestor(
          of: find.byIcon(Icons.send_rounded),
          matching: find.byType(FilledButton),
        ),
      );
      expect(sendButton.onPressed, isNull);
    });
  });
}
