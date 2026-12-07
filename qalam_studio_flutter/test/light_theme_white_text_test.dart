// Light-theme white-text sweep — contrast regression tests.
//
// Huzaifa's report (run #54 APK): white text hidden on white / light UI
// across the app. The fixes live in lib/main.dart (chip label colours,
// button foregrounds, secondaryContainer) and in the individual screens
// (chips/labels/icons that used null, black54, raw amber or white on a
// light background). These tests pin the fixed pairs with WCAG contrast
// ratios and verify the key widgets render dark, readable labels under
// the real (fixed) app light theme.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/online/qalamix_api.dart';
import 'package:qalam_studio/ui/ai_chat_screen.dart';
import 'package:qalam_studio/ui/design_system.dart';

/// WCAG relative luminance / contrast ratio (same maths as PR #11's
/// ui_polish_test.dart).
double _luminance(Color color) {
  double channel(int value) {
    final c = value / 255.0;
    return c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4) as double;
  }

  return 0.2126 * channel(color.red) +
      0.7152 * channel(color.green) +
      0.0722 * channel(color.blue);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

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
  final tempDir = Directory.systemTemp.createTempSync('qalamix_ai_white_$tag');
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

/// The FIXED app light theme (lib/main.dart after the sweep): chip label
/// colours, button foregrounds and secondaryContainer are explicit.
ThemeData _fixedLightTheme() {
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
      secondaryContainer: Color(0xFFFEF3C7),
      onSecondaryContainer: Color(0xFF92400E),
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: Color(0xFF1C1917),
      onSurfaceVariant: Color(0xFF57534E),
      outline: Color(0xFFE7E5E4),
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
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFFB45309),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    ),
    chipTheme: const ChipThemeData(
      labelStyle: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Color(0xFF57534E)),
      secondaryLabelStyle: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Color(0xFF92400E)),
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      shape: StadiumBorder(),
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

  group('light-theme white-text sweep: fixed colour pairs', () {
    test('chip label colours clear WCAG AA on white', () {
      // Unselected chip label (#57534E) and selected (#92400E).
      expect(_contrast(const Color(0xFF57534E), Colors.white),
          greaterThan(4.5));
      expect(_contrast(const Color(0xFF92400E), Colors.white),
          greaterThan(4.5));
    });

    test('ink on amber clears WCAG AA (white on amber does not)', () {
      // The old white-on-amber (~2.1:1) is why user-bubble text, the
      // Run button and the send icon now use ink.
      expect(_contrast(QalamDesign.ink, QalamDesign.accent),
          greaterThan(4.5));
      expect(_contrast(Colors.white, QalamDesign.accent), lessThan(3.0));
    });

    test('dark amber text, muted text and error red clear AA on white',
        () {
      expect(_contrast(QalamDesign.accentTextLight, Colors.white),
          greaterThan(4.5));
      expect(_contrast(QalamDesign.lightMuted, Colors.white),
          greaterThan(4.5));
      expect(_contrast(const Color(0xFFB91C1C), Colors.white),
          greaterThan(4.5));
      expect(_contrast(const Color(0xFF047857), Colors.white),
          greaterThan(4.5));
    });

    test('template gradient accents that flip the title to ink', () {
      // The luminance rule in templates_screen.dart /
      // template_detail_screen.dart: accent luminance > 0.5 → ink.
      expect(const Color(0xFFF9A8D4).computeLuminance(),
          greaterThan(0.5));
      expect(const Color(0xFF2DD4BF).computeLuminance(),
          greaterThan(0.5));
      expect(const Color(0xFFFBBF24).computeLuminance(),
          greaterThan(0.5));
    });
  });

  group('light-theme white-text sweep: widgets under the fixed theme', () {
    testWidgets('ChoiceChip labels are dark, selected and unselected',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _fixedLightTheme(),
          home: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ChoiceChip(
                    label: const Text('30 min'),
                    selected: false,
                    onSelected: (_) {},
                  ),
                  ChoiceChip(
                    label: const Text('1 hr'),
                    selected: true,
                    onSelected: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final label in <String>['30 min', '1 hr']) {
        // The Chip wraps its label in the nearest DefaultTextStyle.
        final dts = tester.widget<DefaultTextStyle>(
          find
              .ancestor(
                of: find.text(label),
                matching: find.byType(DefaultTextStyle),
              )
              .first,
        );
        final style = dts.style;
        debugPrint('CHIP "$label" label color=${style.color}');
        expect(style.color, isNotNull,
            reason: 'chip label "$label" must have an explicit colour');
        expect(_contrast(style.color!, Colors.white), greaterThan(4.5),
            reason: 'chip label "$label" must read on white');
      }
    });

    testWidgets('bare TextButton label uses the dark-amber foreground',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _fixedLightTheme(),
          home: Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () {},
                child: const Text('Cancel'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final dts = tester.widget<DefaultTextStyle>(
        find
            .ancestor(
              of: find.text('Cancel'),
              matching: find.byType(DefaultTextStyle),
            )
            .first,
      );
      final style = dts.style;
      debugPrint('TEXTBUTTON label color=${style.color}');
      expect(style.color, isNotNull);
      expect(_contrast(style.color!, Colors.white), greaterThan(4.5));
    });
  });

  group('light-theme white-text sweep: AI Chat screen', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await _mockDocsDir('white');
    });

    tearDown(() => _unmockDocsDir(tempDir));

    testWidgets('user message text is ink on the amber bubble',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 2.625;
      tester.view.viewPadding = const FakeViewPadding(bottom: 20, top: 28);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
      });

      // testWidgets runs in FakeAsync: real file I/O needs runAsync.
      await tester.runAsync(() => AiChatHistoryStore.save(
          <AiChatMessage>[AiChatMessage.user('hello AI')]));
      await tester.pumpWidget(
        MaterialApp(
          theme: _fixedLightTheme(),
          home: AiChatScreen(
            api: QalamixApi(transport: _SilentTransport()),
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('hello AI'), findsOneWidget);

      final textWidget = tester.widget<Text>(find.text('hello AI'));
      final color = textWidget.style?.color;
      debugPrint('USER BUBBLE text color=$color');
      expect(color, isNotNull);
      expect(color, QalamDesign.ink);
      expect(_contrast(color!, QalamDesign.accent), greaterThan(4.5));
    });

    testWidgets('FAQ sheet subtitle and empty state are muted, not grey',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 2.625;
      tester.view.viewPadding = const FakeViewPadding(bottom: 20, top: 28);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: _fixedLightTheme(),
          home: AiChatScreen(
            api: QalamixApi(transport: _SilentTransport()),
            token: 'jwt-1',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.help_outline_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Tap a question to see its answer.'), findsOneWidget);

      final subtitle =
          tester.widget<Text>(find.text('Tap a question to see its answer.'));
      final subColor = subtitle.style?.color;
      debugPrint('FAQ SUBTITLE color=$subColor');
      expect(subColor, isNotNull);
      expect(_contrast(subColor!, Colors.white), greaterThan(4.5));

      final empty = tester.widget<Text>(
          find.text('No FAQs yet. Check your connection and reopen.'));
      final emptyColor = empty.style?.color;
      debugPrint('FAQ EMPTY color=$emptyColor');
      expect(emptyColor, isNotNull);
      expect(_contrast(emptyColor!, Colors.white), greaterThan(4.5));
    });
  });
}
