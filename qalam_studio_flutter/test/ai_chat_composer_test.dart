// AI Chat composer — regression test for the missing input box.
//
// Huzaifa's report (run #54 APK, real phone): the AI Chat screen opens
// ("AI Chat" title + "Ask AI anything" empty state) but the bottom input
// row (message field + send button) is not visible at all. Pixel
// forensics on his screenshot (1080x2412) showed:
//   * zero amber pixels below the empty-state sparkle icon, i.e. the
//     amber circular send button is NOT painted anywhere;
//   * a ~123-logical-px tall beige vertical line at the left edge of the
//     white bottom band — the TextField's left border, i.e. the field
//     renders enormously tall and its hint + the send button are gone.
// The existing ai_chat_test.dart pumps with a bare MaterialApp (default
// theme) and passes, so this test pumps with the REAL app light theme
// (main.dart: filledButtonTheme minimumSize Size.fromHeight(48),
// inputDecorationTheme, light ColorScheme) at a real phone size, and
// asserts the composer is actually visible and tappable on screen.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/online/qalamix_api.dart';
import 'package:qalam_studio/ui/ai_chat_screen.dart';

/// Minimal fake transport: every request 404s (the screen tolerates a
/// failed FAQ refresh and an empty history).
class _SilentTransport implements QalamixTransport {
  @override
  Future<(int, String)> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration? responseTimeout,
  }) async =>
      (404, '{"error":"not found"}');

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

/// Mocks path_provider's documents dir to a fresh temp dir.
Future<Directory> _mockDocsDir(String tag) async {
  final tempDir = Directory.systemTemp.createTempSync('qalamix_ai_composer_$tag');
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

void _unmockDocsDir(Directory tempDir) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    null,
  );
  try {
    tempDir.deleteSync(recursive: true);
  } catch (_) {}
}

/// The real app light theme, verbatim from lib/main.dart (only the parts
/// that touch the composer: color scheme, filled-button theme,
/// input-decoration theme). If main.dart changes these, update here too.
ThemeData _realLightTheme() {
  const amberNib = Color(0xFFF59E0B);
  const inkOnAmber = Color(0xFF1C1917);
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: const Color(0xFFFAFAF9),
    colorScheme: const ColorScheme.light(
      primary: amberNib,
      onPrimary: inkOnAmber,
      secondary: Color(0xFFB45309),
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: Color(0xFF1C1917),
      onSurfaceVariant: Color(0xFF57534E),
      outline: Color(0xFFD6D3D1),
      outlineVariant: Color(0xFFE7E5E4),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: amberNib,
        foregroundColor: inkOnAmber,
        minimumSize: const Size.fromHeight(48),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFFFAF8F4),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE7E2D8)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE7E2D8)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: amberNib, width: 2),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AI Chat composer visibility (real theme, phone size)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await _mockDocsDir('screen');
    });

    tearDown(() => _unmockDocsDir(tempDir));

    testWidgets('input field + send button are visible and tappable',
        (tester) async {
      // Huzaifa's phone: 1080x2412 physical, ~2.625 density
      // (411x919 logical), gesture navigation (bottom view padding).
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 2.625;
      tester.view.viewPadding =
          const FakeViewPadding(bottom: 20, top: 28);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: _realLightTheme(),
          home: AiChatScreen(
            api: QalamixApi(transport: _SilentTransport()),
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fieldFinder = find.byType(TextField);
      expect(fieldFinder, findsOneWidget);
      final fieldRect = tester.getRect(fieldFinder);
      final sendFinder = find.byIcon(Icons.send_rounded);
      expect(sendFinder, findsOneWidget);
      final sendRect = tester.getRect(sendFinder);

      // Diagnostics: what the layout actually produced.
      debugPrint('SCREEN ${tester.view.physicalSize} '
          'dpr=${tester.view.devicePixelRatio}');
      debugPrint('FIELD rect=$fieldRect');
      debugPrint('SEND icon rect=$sendRect');

      final screenRect = Offset.zero &
          Size(
            tester.view.physicalSize.width / tester.view.devicePixelRatio,
            tester.view.physicalSize.height / tester.view.devicePixelRatio,
          );
      // The whole composer must sit inside the visible screen.
      expect(screenRect.contains(fieldRect.topLeft), isTrue,
          reason: 'TextField top-left off screen: $fieldRect');
      expect(screenRect.contains(fieldRect.bottomRight), isTrue,
          reason: 'TextField bottom-right off screen: $fieldRect');
      expect(screenRect.contains(sendRect.center), isTrue,
          reason: 'Send button off screen: $sendRect');
      // Sane composer geometry: a one-line field (~48-64px tall) that
      // actually spans most of the row width.
      expect(fieldRect.width, greaterThan(200),
          reason: 'TextField squeezed to zero width: $fieldRect');
      expect(fieldRect.height, lessThan(120),
          reason: 'TextField ballooned tall: $fieldRect');
      // And both must be hit-testable (tappable by a real finger).
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.send_rounded).hitTestable(), findsOneWidget);
    });

    testWidgets('logged-out: disabled composer still visible',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 2.625;
      tester.view.viewPadding =
          const FakeViewPadding(bottom: 20, top: 28);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: _realLightTheme(),
          home: AiChatScreen(
            api: QalamixApi(transport: _SilentTransport()),
            token: null,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fieldRect = tester.getRect(find.byType(TextField));
      final sendRect = tester.getRect(find.byIcon(Icons.send_rounded));
      debugPrint('LOGGED-OUT FIELD rect=$fieldRect SEND rect=$sendRect');
      expect(fieldRect.height, lessThan(120),
          reason: 'Logged-out field ballooned tall: $fieldRect');
      expect(fieldRect.width, greaterThan(200),
          reason: 'Logged-out field squeezed: $fieldRect');
      final screenHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(sendRect.center.dy, lessThan(screenHeight),
          reason: 'Send button below the fold: $sendRect');
    });

    testWidgets('narrow 360px screen: composer still fits', (tester) async {
      tester.view.physicalSize = const Size(720, 1440);
      tester.view.devicePixelRatio = 2.0;
      tester.view.viewPadding =
          const FakeViewPadding(bottom: 16, top: 24);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: _realLightTheme(),
          home: AiChatScreen(
            api: QalamixApi(transport: _SilentTransport()),
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fieldRect = tester.getRect(find.byType(TextField));
      final sendRect = tester.getRect(find.byIcon(Icons.send_rounded));
      debugPrint('360px FIELD rect=$fieldRect SEND rect=$sendRect');
      expect(tester.takeException(), isNull);
      expect(fieldRect.width, greaterThan(150));
      expect(fieldRect.height, lessThan(120));
      expect(sendRect.center.dx, lessThan(360));
    });

    testWidgets('clear-history dialog buttons are visible and tappable',
        (tester) async {
      // Same infinite-minimumWidth trap as the composer: the dialog's
      // FilledButton ('Clear') also lives in a row of actions.
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 2.625;
      tester.view.viewPadding =
          const FakeViewPadding(bottom: 20, top: 28);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
      });

      // NOTE: testWidgets runs inside FakeAsync, so real dart:io file
      // I/O (the history store) never completes unless it runs via
      // runAsync in the real async zone.
      await tester.runAsync(() => AiChatHistoryStore.save(
          <AiChatMessage>[AiChatMessage.user('hi')]));
      await tester.pumpWidget(
        MaterialApp(
          theme: _realLightTheme(),
          home: AiChatScreen(
            api: QalamixApi(transport: _SilentTransport()),
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('hi'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete_outline_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Clear chat history?'), findsOneWidget);

      final clearButton = find.ancestor(
        of: find.text('Clear'),
        matching: find.byType(FilledButton),
      );
      expect(clearButton, findsOneWidget);
      final clearRect = tester.getRect(clearButton);
      debugPrint('CLEAR dialog button rect=$clearRect');
      expect(clearRect.width, greaterThan(40));
      expect(clearRect.width, lessThan(400));
      expect(clearRect.height, greaterThanOrEqualTo(48));
      expect(clearButton.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Dismiss without clearing.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('hi'), findsOneWidget);
    });
  });
}
