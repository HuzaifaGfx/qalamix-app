// Project PDF export — VECTOR text (Huzaifa's feedback, 29 Nov 2026).
//
// The old export rasterized every page to PNG and embedded the image,
// so PDF text could not be selected or copied, and every page paid a
// full raster + PNG encode. This builder draws every text layer that
// can be drawn faithfully as real vector `pw.Text` on top of a raster
// of the page WITHOUT those text layers — the text is selectable, and
// a text-only page skips the raster entirely (pure vector, much faster).
//
// Visual identity: the vector text uses the SAME font bytes the canvas
// uses (every picker font is a bundled asset), the same size, line
// height, letter spacing, colour, alignment and box — including the
// highlight background (drawn as a rounded rect, like the canvas),
// opacity and rotation (around the layer centre, like the canvas).
// A layer the PDF library cannot draw faithfully — text stroke,
// shadow, non-srcOver blend, or a font whose bytes are unavailable —
// stays in the raster, so the design never breaks or loses a layer.
//
// Urdu / RTL: the `pdf` package shapes Arabic only with the
// `--dart-define=use_arabic=true` build flag (already set in
// build.sh, same as Paper Maker). RTL text is drawn with
// `pw.TextDirection.rtl`, right-aligned by default — the same rules
// the canvas uses.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show BlendMode, TextAlign;

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../engine/layer_canvas.dart';
import '../models/design_project.dart';

/// Bundled font files per family, by weight — mirrors the `fonts:`
/// section of `pubspec.yaml`. A layer's font is resolved to the
/// nearest available weight (exact first, then closest, heavier on a
/// tie), the same file Flutter's font loader picks for the canvas.
const Map<String, List<({int weight, String asset})>> _fontFiles = {
  'NotoNastaliqUrdu': [
    (weight: 400, asset: 'assets/fonts/NotoNastaliqUrdu-Regular.ttf'),
    (weight: 700, asset: 'assets/fonts/NotoNastaliqUrdu-Bold.ttf'),
  ],
  'Gulzar': [
    (weight: 400, asset: 'assets/fonts/Gulzar-Regular.ttf'),
  ],
  'NotoNaskhArabic': [
    (weight: 400, asset: 'assets/fonts/NotoNaskhArabic-Regular.ttf'),
    (weight: 700, asset: 'assets/fonts/NotoNaskhArabic-Bold.ttf'),
  ],
  'PlusJakartaSans': [
    (weight: 400, asset: 'assets/fonts/PlusJakartaSans-Regular.ttf'),
    (weight: 600, asset: 'assets/fonts/PlusJakartaSans-SemiBold.ttf'),
    (weight: 700, asset: 'assets/fonts/PlusJakartaSans-Bold.ttf'),
  ],
  'PlayfairDisplay': [
    (weight: 400, asset: 'assets/fonts/PlayfairDisplay-Regular.ttf'),
    (weight: 700, asset: 'assets/fonts/PlayfairDisplay-Bold.ttf'),
  ],
  'IBMPlexSansArabicSemiBold': [
    (weight: 600, asset: 'assets/fonts/IBMPlexSansArabic-SemiBold.ttf'),
  ],
  'Montserrat': [
    (weight: 400, asset: 'assets/fonts/Montserrat-Regular.ttf'),
  ],
  'Poppins': [
    (weight: 400, asset: 'assets/fonts/Poppins-Regular.ttf'),
    (weight: 600, asset: 'assets/fonts/Poppins-SemiBold.ttf'),
    (weight: 700, asset: 'assets/fonts/Poppins-Bold.ttf'),
  ],
  'BebasNeue': [
    (weight: 400, asset: 'assets/fonts/BebasNeue-Regular.ttf'),
  ],
  'Lora': [
    (weight: 400, asset: 'assets/fonts/Lora-Regular.ttf'),
  ],
  'Oswald': [
    (weight: 400, asset: 'assets/fonts/Oswald-Regular.ttf'),
  ],
  'GreatVibes': [
    (weight: 400, asset: 'assets/fonts/GreatVibes-Regular.ttf'),
  ],
  'AlexBrush': [
    (weight: 400, asset: 'assets/fonts/AlexBrush-Regular.ttf'),
  ],
  'Allura': [
    (weight: 400, asset: 'assets/fonts/Allura-Regular.ttf'),
  ],
  'Sacramento': [
    (weight: 400, asset: 'assets/fonts/Sacramento-Regular.ttf'),
  ],
  'Parisienne': [
    (weight: 400, asset: 'assets/fonts/Parisienne-Regular.ttf'),
  ],
  'PinyonScript': [
    (weight: 400, asset: 'assets/fonts/PinyonScript-Regular.ttf'),
  ],
  'Pacifico': [
    (weight: 400, asset: 'assets/fonts/Pacifico-Regular.ttf'),
  ],
  'Satisfy': [
    (weight: 400, asset: 'assets/fonts/Satisfy-Regular.ttf'),
  ],
  'DancingScript': [
    (weight: 400, asset: 'assets/fonts/DancingScript-Regular.ttf'),
  ],
  'Caveat': [
    (weight: 400, asset: 'assets/fonts/Caveat-Regular.ttf'),
  ],
  'HerrVonMuellerhoff': [
    (weight: 400, asset: 'assets/fonts/HerrVonMuellerhoff-Regular.ttf'),
  ],
  'HomemadeApple': [
    (weight: 400, asset: 'assets/fonts/HomemadeApple-Regular.ttf'),
  ],
  'MrDafoe': [
    (weight: 400, asset: 'assets/fonts/MrDafoe-Regular.ttf'),
  ],
  'Yesteryear': [
    (weight: 400, asset: 'assets/fonts/Yesteryear-Regular.ttf'),
  ],
  'MarckScript': [
    (weight: 400, asset: 'assets/fonts/MarckScript-Regular.ttf'),
  ],
  'ReenieBeanie': [
    (weight: 400, asset: 'assets/fonts/ReenieBeanie.ttf'),
  ],
};

/// Loaded font files, cached by asset path across exports.
final Map<String, pw.Font> _fontCache = <String, pw.Font>{};

/// Resolves [family] + [weight] to the bundled TTF the canvas uses, or
/// null when the family is unknown (e.g. a hand-edited import) or the
/// asset fails to load — the caller then keeps that layer in the raster.
Future<pw.Font?> _fontFor(String family, int weight) async {
  final files = _fontFiles[family];
  if (files == null || files.isEmpty) return null;
  var best = files.first;
  for (final f in files) {
    final bestDiff = (best.weight - weight).abs();
    final diff = (f.weight - weight).abs();
    if (diff < bestDiff || (diff == bestDiff && f.weight > best.weight)) {
      best = f;
    }
  }
  final cached = _fontCache[best.asset];
  if (cached != null) return cached;
  try {
    final font = pw.Font.ttf(await rootBundle.load(best.asset));
    _fontCache[best.asset] = font;
    return font;
  } catch (_) {
    return null;
  }
}

/// Whether [layer] can be drawn as vector text without changing how it
/// looks. Stroke and shadow have no PDF equivalent, and a non-srcOver
/// blend only composites correctly inside its own raster layer — those
/// layers stay in the raster. Font availability is checked separately
/// (async) by the caller.
bool _vectorEligible(DesignLayer layer) {
  if (layer.type != LayerType.text) return false;
  if (!layer.visible || layer.opacity <= 0.001) return false;
  if (layer.text.trim().isEmpty) return false;
  if (layer.blendMode != BlendMode.srcOver) return false;
  if (layer.textStrokeWidth > 0.05 && layer.textStrokeColor.alpha > 0) {
    return false;
  }
  final hasShadow = (layer.textShadowBlur > 0.05 ||
          layer.textShadowOffsetX.abs() > 0.1 ||
          layer.textShadowOffsetY.abs() > 0.1) &&
      layer.textShadowColor.alpha > 0;
  if (hasShadow) return false;
  return true;
}

/// Builds the project's PDF: raster image for photos/shapes (and any
/// text that cannot go vector) + real selectable vector text on top.
/// [scale] is the raster scale (1.0 / 2.0); vector text is
/// scale-independent. Throws when a page cannot be rendered — never
/// hands back a silently incomplete PDF.
Future<Uint8List> buildProjectPdfBytes(
  DesignProject project,
  double scale,
) async {
  final doc = pw.Document();
  final failedPages = <int>[];
  for (var i = 0; i < project.pages.length; i++) {
    final pg = project.pages[i];

    // Partition: vector text layers first (fonts load async; a layer
    // whose font is unavailable falls back to the raster).
    final vectorLayers = <DesignLayer>[];
    final vectorFonts = <String, pw.Font>{};
    for (final layer in pg.layers) {
      if (!_vectorEligible(layer)) continue;
      final font = await _fontFor(layer.fontFamily, layer.fontWeight);
      if (font == null) continue;
      vectorLayers.add(layer);
      vectorFonts[layer.id] = font;
    }
    final vectorIds = vectorLayers.map((l) => l.id).toSet();
    final rasterLayers = pg.layers
        .where(
            (l) => l.visible && l.opacity > 0.001 && !vectorIds.contains(l.id))
        .toList();

    // Raster only when something needs it — a text-only page is pure
    // vector (no PNG render, no encode: the fast path).
    Uint8List? pgBytes;
    if (rasterLayers.isNotEmpty) {
      final rasterPage = DocumentPage(
        id: pg.id,
        title: pg.title,
        width: pg.width,
        height: pg.height,
        backgroundColor: pg.backgroundColor,
        layers: rasterLayers,
      );
      pgBytes = await renderPagePngBytes(
        rasterPage,
        pixelRatio: scale,
        forceTransparentBackground: false,
        maxLongestSide: 3200,
      );
      if (pgBytes == null || pgBytes.isEmpty) {
        failedPages.add(i + 1);
        continue;
      }
    }

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(pg.width, pg.height),
        margin: pw.EdgeInsets.zero,
        build: (_) {
          final children = <pw.Widget>[];
          if (pgBytes != null) {
            // The raster is rendered at the page's own aspect, so an
            // exact fill keeps every pixel where the canvas put it.
            children.add(pw.Image(
              pw.MemoryImage(pgBytes),
              width: pg.width,
              height: pg.height,
              fit: pw.BoxFit.fill,
            ));
          } else if (pg.backgroundColor.alpha > 0) {
            // Pure-vector page: paint the canvas background ourselves
            // (the raster normally carries it).
            children.add(pw.Container(
              width: pg.width,
              height: pg.height,
              color: PdfColor.fromInt(pg.backgroundColor.value),
            ));
          }
          for (final layer in vectorLayers) {
            children.add(_vectorTextWidget(layer, vectorFonts[layer.id]!));
          }
          return pw.Stack(children: children);
        },
      ),
    );
  }
  // Never hand back a silently incomplete (or empty) PDF as a success.
  if (failedPages.isNotEmpty) {
    throw Exception('Could not render page(s): ${failedPages.join(', ')}');
  }
  if (project.pages.isEmpty) {
    throw Exception('Could not render page(s): project has no pages');
  }
  return doc.save();
}

/// Flutter's `TextAlign` → the `pdf` package's `TextAlign` (different
/// enums, same names). Unset alignment follows the canvas rule: RTL
/// text right-aligns, LTR left-aligns.
pw.TextAlign _pdfAlign(DesignLayer layer) {
  switch (layer.textAlign) {
    case TextAlign.left:
      return pw.TextAlign.left;
    case TextAlign.right:
      return pw.TextAlign.right;
    case TextAlign.center:
      return pw.TextAlign.center;
    case TextAlign.justify:
      return pw.TextAlign.justify;
    case TextAlign.start:
      return pw.TextAlign.start;
    case TextAlign.end:
      return pw.TextAlign.end;
    case null:
      return layer.isRtl ? pw.TextAlign.right : pw.TextAlign.left;
  }
}

/// One text layer as selectable vector text, positioned exactly where
/// the canvas paints it: the layer box at (x, y), text top-aligned
/// inside it, rotated around the layer centre — the same geometry as
/// [_ArtboardPainter]. The highlight background is the same rounded
/// rect the canvas draws (full box, radius = borderRadius or 12, with
/// the canvas's 14/8 padding).
pw.Widget _vectorTextWidget(DesignLayer layer, pw.Font font) {
  final hasBg = layer.textBgColor.alpha > 0;
  final padX = hasBg ? 14.0 : 0.0;
  final padY = hasBg ? 8.0 : 0.0;
  final innerW = math.max(1.0, layer.width - padX * 2);
  final effectiveAlign = _pdfAlign(layer);
  final text = pw.Text(
    layer.text,
    textDirection: layer.isRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
    textAlign: effectiveAlign,
    style: pw.TextStyle(
      // fontWeight stays normal: the resolved file IS the weight —
      // passing bold would move it to the fontBold slot instead.
      font: font,
      fontSize: layer.fontSize,
      height: layer.lineHeight,
      letterSpacing:
          layer.letterSpacing.abs() < 0.01 ? null : layer.letterSpacing,
      color: PdfColor.fromInt(layer.textColor.value),
    ),
  );

  // The box is always the full layer box (even with no background),
  // so rotation around its centre matches the canvas exactly.
  pw.Widget box;
  if (hasBg) {
    final bgR = layer.borderRadius > 0 ? layer.borderRadius : 12.0;
    box = pw.Container(
      width: layer.width,
      height: layer.height,
      decoration: pw.BoxDecoration(
        color: PdfColor.fromInt(layer.textBgColor.value),
        borderRadius: pw.BorderRadius.circular(bgR),
      ),
      padding: pw.EdgeInsets.only(left: padX, top: padY, right: padX),
      child: pw.Container(width: innerW, child: text),
    );
  } else {
    box = pw.Container(
      width: layer.width,
      height: layer.height,
      padding: pw.EdgeInsets.only(left: padX, top: padY, right: padX),
      child: pw.Container(width: innerW, child: text),
    );
  }

  // Rotation (around the layer centre, like the canvas) and opacity
  // compose inside the positioned box — the box itself never moves.
  pw.Widget inner = box;
  if (layer.rotation.abs() > 0.0001) {
    inner = pw.Transform.rotate(
      angle: layer.rotation * math.pi / 180,
      child: box,
    );
  }
  if (layer.opacity < 0.999) {
    inner = pw.Opacity(
      opacity: layer.opacity.clamp(0.0, 1.0),
      child: inner,
    );
  }
  return pw.Positioned(
    left: layer.x,
    top: layer.y,
    child: inner,
  );
}
