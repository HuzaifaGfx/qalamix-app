/// Freehand draw strokes: model, persistence and rendering.
///
/// This file owns everything about draw strokes EXCEPT the panel UI
/// (see [DrawPanel] in `draw_panel.dart`):
///
/// * [Stroke] — one freehand stroke. Points are fractional (0..1) across
///   the drawing area, so strokes survive a canvas resize. [Stroke.width]
///   is in logical px at the draw-area size the stroke was made at.
/// * [StoredDrawStrokes] — the whole drawing for one project, JSON-safe.
///   This is the value stored in the `.qalamix.json` project file under
///   the OPTIONAL top-level `paths` field (see the integration note
///   below). Old project files without `paths` still load — the field is
///   simply absent.
/// * [DrawStrokesPainter] — draws strokes on screen (used by the panel
///   and by the studio canvas overlay).
/// * [renderStrokesOntoImage] — draws stored strokes onto exported image
///   bytes with dart:ui, so strokes survive export instead of vanishing.
///
/// Integration (integration worker — `design_project.dart` +
/// `studio_screen.dart`, NOT this file):
/// ```dart
/// // 1. DesignProject gains an optional field:
/// //      StoredDrawStrokes? drawStrokes;
/// //    DesignProject.encode() adds, ONLY when non-null:
/// //      'paths': drawStrokes!.toJson(),
/// //    DesignProject.decode() reads tolerantly:
/// //      drawStrokes: StoredDrawStrokes.fromJson(map['paths']),
/// //    (fromJson returns null for a missing / malformed value, so old
/// //    files without `paths` decode exactly as before.)
/// // 2. studio_screen _openDrawPanel passes the project's stored
/// //    strokes into DrawPanel(initialStrokes: ...) and stores the
/// //    result back on the project, then autosaves.
/// // 3. The export pipeline calls renderStrokesOntoImage() on the
/// //    exported bytes with the project's stored strokes before
/// //    writing the file (see the function's doc comment).
/// //    Until step 3 lands, strokes ALSO survive today as a baked PNG
/// //    image layer via _addStrokesAsImageLayer — that path stays as the
/// //    fallback; it is not removed by this change.
/// ```
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// One freehand stroke. [points] are fractional (0..1) across the drawing
/// area, so strokes survive a canvas resize.
class Stroke {
  const Stroke({
    required this.points,
    required this.color,
    required this.width,
  });

  final List<Offset> points;
  final Color color;
  final double width;

  Map<String, dynamic> toJson() => {
        'points': points
            .map((p) => <double>[p.dx, p.dy])
            .toList(growable: false),
        'color': color.value,
        'width': width,
      };

  factory Stroke.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['points'] as List? ?? const [];
    final points = <Offset>[];
    for (final raw in rawPoints) {
      if (raw is List && raw.length >= 2) {
        final x = (raw[0] as num?)?.toDouble();
        final y = (raw[1] as num?)?.toDouble();
        if (x != null && y != null) {
          points.add(Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0)));
        }
      }
    }
    final colorValue = json['color'];
    final color = colorValue is int
        ? Color(colorValue)
        : const Color(0xFF1C1917);
    final width = (json['width'] as num?)?.toDouble() ?? 6.0;
    return Stroke(points: points, color: color, width: width);
  }
}

/// The whole freehand drawing for one project, JSON-safe.
///
/// [canvasWidth]/[canvasHeight] are the logical px size of the draw area
/// the strokes were made at; they let the export renderer scale the brush
/// width to the exported image. Strokes are stored even when the list is
/// empty only if the caller chooses to — an absent `paths` field means
/// "no drawing", exactly like an old project file.
class StoredDrawStrokes {
  const StoredDrawStrokes({
    required this.canvasWidth,
    required this.canvasHeight,
    required this.strokes,
  });

  const StoredDrawStrokes.empty()
      : canvasWidth = 0,
        canvasHeight = 0,
        strokes = const [];

  final double canvasWidth;
  final double canvasHeight;
  final List<Stroke> strokes;

  bool get isEmpty => strokes.isEmpty;

  Map<String, dynamic> toJson() => {
        'canvasWidth': canvasWidth,
        'canvasHeight': canvasHeight,
        'strokes': strokes.map((s) => s.toJson()).toList(growable: false),
      };

  /// Tolerant decode: returns null for a missing, non-map or malformed
  /// value, so old `.qalamix.json` files without `paths` keep loading.
  static StoredDrawStrokes? fromJson(dynamic json) {
    if (json is! Map) return null;
    try {
      final rawStrokes = json['strokes'] as List? ?? const [];
      final strokes = rawStrokes
          .whereType<Map>()
          .map(
            (e) => Stroke.fromJson(Map<String, dynamic>.from(e)),
          )
          .where((s) => s.points.isNotEmpty)
          .toList();
      return StoredDrawStrokes(
        canvasWidth: (json['canvasWidth'] as num?)?.toDouble() ?? 0,
        canvasHeight: (json['canvasHeight'] as num?)?.toDouble() ?? 0,
        strokes: strokes,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Draws [strokes] onto [canvas] at [size]. Points are fractional, so
/// they scale to any size; brush width is used as-is (logical px).
void paintStrokes(Canvas canvas, Size size, List<Stroke> strokes) {
  for (final stroke in strokes) {
    if (stroke.points.isEmpty) continue;
    final paint = Paint()
      ..color = stroke.color
      ..strokeWidth = stroke.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (stroke.points.length == 1) {
      canvas.drawCircle(
        Offset(
          stroke.points.first.dx * size.width,
          stroke.points.first.dy * size.height,
        ),
        stroke.width / 2,
        Paint()..color = stroke.color,
      );
      continue;
    }
    final path = Path()
      ..moveTo(
        stroke.points.first.dx * size.width,
        stroke.points.first.dy * size.height,
      );
    for (final point in stroke.points.skip(1)) {
      path.lineTo(point.dx * size.width, point.dy * size.height);
    }
    canvas.drawPath(path, paint);
  }
}

/// On-screen painter for draw strokes. Points are fractional, so the
/// same strokes render at any widget size.
class DrawStrokesPainter extends CustomPainter {
  const DrawStrokesPainter({required this.strokes, this.current});

  final List<Stroke> strokes;
  final Stroke? current;

  @override
  void paint(Canvas canvas, Size size) {
    paintStrokes(canvas, size, strokes);
    final currentStroke = current;
    if (currentStroke != null) {
      paintStrokes(canvas, size, [currentStroke]);
    }
  }

  @override
  bool shouldRepaint(DrawStrokesPainter oldDelegate) {
    return oldDelegate.strokes != strokes || oldDelegate.current != current;
  }
}

/// Draws [strokes] onto [imageBytes] and returns the composited PNG
/// bytes, or null when there is nothing to draw / the image cannot be
/// decoded.
///
/// [canvasSize] is the logical draw-area size the strokes were made at
/// ([StoredDrawStrokes.canvasWidth]/`canvasHeight`); brush widths are
/// scaled by `imageWidth / canvasSize.width` so a stroke keeps the
/// visual weight it had on screen. Pass the size the panel reported —
/// if it is unknown, pass the image's own aspect at a 400px-wide
/// reference (the panel is ~400 logical px wide on most phones).
///
/// Integration — call in the export pipeline (studio_screen's export
/// path, after the canvas is rasterised to bytes and before the file is
/// written):
/// ```dart
/// final stored = project.drawStrokes; // from the `paths` field
/// if (stored != null && !stored.isEmpty) {
///   final composited = await renderStrokesOntoImage(
///     imageBytes: exportedBytes,
///     strokes: stored.strokes,
///     canvasSize: Size(stored.canvasWidth, stored.canvasHeight),
///   );
///   if (composited != null) exportedBytes = composited;
/// }
/// ```
Future<Uint8List?> renderStrokesOntoImage({
  required Uint8List imageBytes,
  required List<Stroke> strokes,
  required Size canvasSize,
}) async {
  if (strokes.isEmpty) return null;
  final image = await _decodeImage(imageBytes);
  if (image == null) return null;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImage(image, Offset.zero, ui.Paint());
    final widthScale = canvasSize.width > 0
        ? image.width / canvasSize.width
        : 1.0;
    final scaled = strokes
        .map(
          (s) => Stroke(
            points: s.points,
            color: s.color,
            width: s.width * widthScale,
          ),
        )
        .toList();
    paintStrokes(
      canvas,
      Size(image.width.toDouble(), image.height.toDouble()),
      scaled,
    );
    final picture = recorder.endRecording();
    final rendered = await picture.toImage(image.width, image.height);
    final bytes = await rendered.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Future<ui.Image?> _decodeImage(Uint8List bytes) async {
  final completer = Completer<ui.Image?>();
  ui.decodeImageFromList(bytes, (image) {
    if (!completer.isCompleted) completer.complete(image);
  });
  try {
    return await completer.future;
  } catch (_) {
    return null;
  }
}
