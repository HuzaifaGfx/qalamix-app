/// Auto-fit for AI Chat text edits (audit option D / gap G4).
///
/// After a chat tool changes a text layer, the text must fit its box:
/// the font shrinks (down to a floor) so a longer replacement does
/// not overflow, and only when shrinking is not enough does the box
/// grow — never past [maxHeight], which the caller computes from the
/// page bottom and the next layer below, so the text cannot run into
/// the layer underneath or off the canvas.
///
/// Pure function (no widget state) so it is unit-testable: it measures
/// with [TextPainter] using the same style fields the canvas painter
/// reads ([DesignLayer.fontFamily], `fontSize`, `fontWeight`,
/// `lineHeight`, `letterSpacing`), so the fit it computes is the fit
/// the canvas paints.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Smallest font the auto-fit will shrink to (points). Below this the
/// text is unreadable, so the box grows instead (and reports overflow
/// when even that is not possible).
const double kAutoFitMinFontSize = 12;

/// Result of one auto-fit pass.
class AutoFitResult {
  const AutoFitResult({
    required this.fontSize,
    required this.height,
    required this.overflow,
  });

  /// Font size to use after fitting.
  final double fontSize;

  /// Box height to use after fitting.
  final double height;

  /// True when the text still does not fit even at the minimum font
  /// size and the maximum allowed height — the caller must tell the
  /// model (the tool result carries it) instead of silently
  /// overflowing.
  final bool overflow;
}

/// Measures how tall [text] lays out at [fontSize] inside [innerWidth].
double measureTextHeight({
  required String text,
  required String fontFamily,
  required double fontSize,
  required int fontWeight,
  required double lineHeight,
  required double letterSpacing,
  required bool isRtl,
  required double innerWidth,
}) {
  final weightIndex = ((fontWeight / 100).round() - 1).clamp(0, 8);
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: FontWeight.values[weightIndex],
        height: lineHeight,
        letterSpacing: letterSpacing,
      ),
    ),
    textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
  )..layout(minWidth: 0, maxWidth: math.max(1.0, innerWidth));
  return painter.height;
}

/// Fits [text] into a box of [innerWidth] × [currentHeight].
///
/// * Shrinks [fontSize] (×0.92 per step, down to [kAutoFitMinFontSize])
///   until the text fits in [currentHeight].
/// * If it still does not fit at the floor, grows the height up to
///   [maxHeight] (the caller caps this at the page edge / next layer).
/// * If even [maxHeight] is not enough, returns `overflow: true` with
///   the minimum font and the maximum height — the caller reports
///   that instead of pretending the edit fit.
AutoFitResult autoFitText({
  required String text,
  required String fontFamily,
  required double fontSize,
  required int fontWeight,
  required double lineHeight,
  required double letterSpacing,
  required bool isRtl,
  required double innerWidth,
  required double currentHeight,
  required double maxHeight,
}) {
  double size = fontSize;
  double needed(double s) => measureTextHeight(
        text: text,
        fontFamily: fontFamily,
        fontSize: s,
        fontWeight: fontWeight,
        lineHeight: lineHeight,
        letterSpacing: letterSpacing,
        isRtl: isRtl,
        innerWidth: innerWidth,
      );

  if (needed(size) <= currentHeight) {
    return AutoFitResult(
      fontSize: size,
      height: currentHeight,
      overflow: false,
    );
  }
  // Shrink until it fits, or the floor is reached.
  while (size > kAutoFitMinFontSize && needed(size) > currentHeight) {
    size = math.max(kAutoFitMinFontSize, size * 0.92);
  }
  if (needed(size) <= currentHeight) {
    return AutoFitResult(
      fontSize: size,
      height: currentHeight,
      overflow: false,
    );
  }
  // Still too tall at the floor: grow the box, capped by maxHeight.
  final grown = math.min(maxHeight, needed(size));
  return AutoFitResult(
    fontSize: size,
    height: math.max(currentHeight, grown),
    overflow: needed(size) > maxHeight,
  );
}
