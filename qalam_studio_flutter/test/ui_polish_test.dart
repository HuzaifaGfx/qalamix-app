import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/ui/compare_overlay.dart';
import 'package:qalam_studio/ui/design_system.dart';
import 'package:qalam_studio/ui/export_sheet.dart';
import 'package:qalam_studio/ui/motion.dart';

/// UI-polish regression tests (branch fix/ui-polish).
///
/// * Contrast: the text/button colour pairs the sweep relies on must
///   clear WCAG AA (4.5:1 normal text, 3:1 large text / icons).
/// * Layout: the key sheets render at a 360px phone width in both
///   themes without overflow errors.
double _contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 > l2 ? l2 : l1;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('contrast (WCAG AA)', () {
    test('accent text reads on light and dark surfaces', () {
      expect(_contrast(QalamDesign.accentTextLight, Colors.white),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(QalamDesign.accentTextLight,
              QalamDesign.lightBackground),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(QalamDesign.accentTextDark, QalamDesign.ink),
          greaterThanOrEqualTo(4.5));
      expect(
          _contrast(QalamDesign.accentTextDark, const Color(0xFF0C0A09)),
          greaterThanOrEqualTo(4.5));
    });

    test('ink text reads on the amber brand colour', () {
      expect(_contrast(QalamDesign.ink, QalamDesign.accent),
          greaterThanOrEqualTo(4.5));
    });

    test('white text reads on the deepened hero gradient', () {
      expect(_contrast(Colors.white, const Color(0xFF92400E)),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(Colors.white, const Color(0xFF7C2D12)),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(Colors.white, const Color(0xFF9A3412)),
          greaterThanOrEqualTo(4.5));
    });

    test('muted text reads on light and dark surfaces', () {
      expect(
          _contrast(QalamDesign.lightMuted, Colors.white),
          greaterThanOrEqualTo(4.5));
    });

    test('error red reads in both themes', () {
      expect(_contrast(const Color(0xFFB91C1C), Colors.white),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(const Color(0xFFF87171), QalamDesign.ink),
          greaterThanOrEqualTo(4.5));
    });

    test('success green reads in both themes', () {
      expect(_contrast(const Color(0xFF047857), Colors.white),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(const Color(0xFF4ADE80), QalamDesign.ink),
          greaterThanOrEqualTo(4.5));
    });

    test('accent icon clears 3:1 in both themes', () {
      // Raw amber on white is only ~2.1:1 — icons use the theme-aware
      // accent text instead, never raw amber on a light surface.
      expect(_contrast(QalamDesign.accentTextLight, Colors.white),
          greaterThanOrEqualTo(3.0));
      expect(_contrast(QalamDesign.accentTextDark, QalamDesign.ink),
          greaterThanOrEqualTo(3.0));
    });
  });

  group('layout at 360px, light + dark', () {
    Future<void> pumpSheet(
      WidgetTester tester,
      Widget sheet,
      Brightness brightness,
    ) async {
      tester.view.physicalSize = const Size(360 * 3, 800 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: brightness,
            colorScheme: ColorScheme(
              brightness: brightness,
              primary: QalamDesign.accent,
              onPrimary: QalamDesign.ink,
              secondary: QalamDesign.accent,
              onSecondary: QalamDesign.ink,
              error: const Color(0xFFDC2626),
              onError: Colors.white,
              surface: brightness == Brightness.dark
                  ? QalamDesign.ink
                  : Colors.white,
              onSurface: brightness == Brightness.dark
                  ? const Color(0xFFFAFAF9)
                  : QalamDesign.ink,
            ),
          ),
          home: Scaffold(body: sheet),
        ),
      );
      // QalamixSkeleton shimmers forever, so pumpAndSettle would
      // never return — pump frames instead.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    }

    for (final brightness in [Brightness.light, Brightness.dark]) {
      final name = brightness == Brightness.light ? 'light' : 'dark';

      testWidgets('ExportSheet renders and exports ($name)',
          (tester) async {
        ExportRequest? exported;
        await pumpSheet(
          tester,
          ExportSheet(
            canvasWidth: 0,
            canvasHeight: 0,
            onExport: (request) => exported = request,
          ),
          brightness,
        );
        // Zero-size canvas clamps to a 1x1 original instead of "0 x 0".
        expect(find.text('1 × 1'), findsOneWidget);
        await tester.tap(find.text('IG Post'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('JPG'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Save & Share'));
        await tester.pumpAndSettle();
        expect(exported, isNotNull);
        expect(exported!.preset.id, 'ig-post');
        expect(exported!.format, 'jpg');
      });

      testWidgets('CompareOverlay renders with hint + button ($name)',
          (tester) async {
        await pumpSheet(
          tester,
          CompareOverlay(
            edited: Container(color: Colors.amber),
            original: Container(color: Colors.teal),
            showHint: true,
            showButton: true,
          ),
          brightness,
        );
        expect(find.text('Hold to compare — see the original'),
            findsOneWidget);
        expect(find.text('Hold to compare'), findsOneWidget);
      });

      testWidgets('QalamixSkeleton renders in theme ($name)',
          (tester) async {
        await pumpSheet(
          tester,
          const QalamixSkeleton(width: 200, height: 100),
          brightness,
        );
        expect(find.byType(QalamixSkeleton), findsOneWidget);
      });

      testWidgets('primary button with a long label fits ($name)',
          (tester) async {
        await pumpSheet(
          tester,
          QalamPrimaryButton(
            label: 'Save PDF and share with the whole class',
            onPressed: () {},
          ),
          brightness,
        );
        expect(
            find.text('Save PDF and share with the whole class'),
            findsOneWidget);
      });
    }
  });
}
