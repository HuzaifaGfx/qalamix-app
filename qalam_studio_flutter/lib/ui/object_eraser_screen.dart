/// Object eraser screen — UI shell only (Track E).
///
/// Full-screen editor for the eraser: photo display, a brush to paint
/// over the object to remove (brush-size slider, undo stroke, clear mask),
/// an "Erase" button, and an honest model-status area.
///
/// HONEST LIMIT: no eraser model is bundled in the app (the MI-GAN model
/// integration is 3 Dec work). This screen never pretends an erase
/// happened — there is no fake "erased" preview and no fake progress.
/// The Erase button reports the painted mask via [onMaskDone] and tells
/// the user the model arrives on 3 Dec; the mask is kept in memory until
/// then.
///
/// Mask coordinates are NORMALISED: every point in [onMaskDone] is an
/// [Offset] in 0..1 relative to the image (x = fraction of image width,
/// y = fraction of image height), so the mask is resolution-independent.
/// [onMaskDone]'s `brushSize` is likewise a fraction of the image width
/// (0.02–0.20), matching the brush slider. The coordinator can hand both
/// straight to the model on 3 Dec; to get display pixels, multiply by
/// the displayed image width.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'design_system.dart';

/// Object eraser editor (UI shell). The model plugs in on 3 Dec via
/// [onMaskDone].
class ObjectEraserScreen extends StatefulWidget {
  /// Creates the eraser screen for [imageBytes].
  const ObjectEraserScreen({
    super.key,
    required this.imageBytes,
    this.initialBrushSize = 0.08,
    required this.onMaskDone,
    required this.onCancel,
  });

  /// Photo bytes to paint the mask over.
  final Uint8List imageBytes;

  /// Starting brush size as a fraction of the image width (0.02–0.20).
  final double initialBrushSize;

  /// Called when the user taps "Erase" with a painted mask. Receives
  /// the flattened mask points (normalised 0..1, see the file doc
  /// comment) and the brush size (fraction of image width).
  final void Function(List<Offset> maskPoints, double brushSize) onMaskDone;

  /// Called when the user closes the screen without erasing.
  final VoidCallback onCancel;

  @override
  State<ObjectEraserScreen> createState() => _ObjectEraserScreenState();
}

class _ObjectEraserScreenState extends State<ObjectEraserScreen> {
  ui.Image? _decoded;
  bool _loadFailed = false;

  final List<List<Offset>> _strokes = <List<Offset>>[];
  final List<Offset> _currentStroke = <Offset>[];
  late double _brushSize;
  bool _maskSaved = false;

  @override
  void initState() {
    super.initState();
    _brushSize = widget.initialBrushSize.clamp(0.02, 0.20);
    _decodeImage();
  }

  Future<void> _decodeImage() async {
    try {
      final image = await decodeImageFromList(widget.imageBytes);
      if (!mounted) {
        return;
      }
      setState(() {
        _decoded = image;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loadFailed = true;
      });
    }
  }

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  Color get _amber =>
      _isDark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B);

  Color get _cardBg => Theme.of(context).colorScheme.surface;

  Color get _borderColor => Theme.of(context).colorScheme.outlineVariant;

  Color get _subColor => Theme.of(context).colorScheme.onSurfaceVariant;

  int get _maskPointCount {
    var count = _currentStroke.length;
    for (final stroke in _strokes) {
      count += stroke.length;
    }
    return count;
  }

  bool get _hasMask => _strokes.isNotEmpty || _currentStroke.isNotEmpty;

  /// Contain-fit rect of the image inside the paint [area].
  Rect _displayRect(Size area, Size image) {
    final scale = math.min(
      area.width / image.width,
      area.height / image.height,
    );
    final width = image.width * scale;
    final height = image.height * scale;
    return Rect.fromLTWH(
      (area.width - width) / 2,
      (area.height - height) / 2,
      width,
      height,
    );
  }

  /// Converts a pointer position in the paint area to a normalised
  /// image point, or null when the pointer is outside the photo.
  Offset? _toNormalized(Offset local, Size area) {
    final image = _decoded;
    if (image == null) {
      return null;
    }
    final rect = _displayRect(
      area,
      Size(image.width.toDouble(), image.height.toDouble()),
    );
    if (!rect.contains(local)) {
      return null;
    }
    final x = (local.dx - rect.left) / rect.width;
    final y = (local.dy - rect.top) / rect.height;
    return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
  }

  void _onPanStart(DragStartDetails details, Size area) {
    final point = _toNormalized(details.localPosition, area);
    if (point == null) {
      return;
    }
    setState(() {
      _currentStroke.add(point);
      _maskSaved = false;
    });
  }

  void _onPanUpdate(DragUpdateDetails details, Size area) {
    final point = _toNormalized(details.localPosition, area);
    if (point == null) {
      return;
    }
    setState(() {
      _currentStroke.add(point);
      _maskSaved = false;
    });
  }

  void _onPanEnd(DragEndDetails details) {
    if (_currentStroke.isEmpty) {
      return;
    }
    setState(() {
      _strokes.add(List<Offset>.of(_currentStroke));
      _currentStroke.clear();
    });
  }

  void _undoStroke() {
    if (_strokes.isEmpty) {
      return;
    }
    setState(() {
      _strokes.removeLast();
      _maskSaved = false;
    });
  }

  void _clearMask() {
    if (!_hasMask) {
      return;
    }
    setState(() {
      _strokes.clear();
      _currentStroke.clear();
      _maskSaved = false;
    });
  }

  void _handleErase() {
    if (!_hasMask) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Paint over the object first — drag across what you want '
            'to remove.',
          ),
        ),
      );
      return;
    }
    final points = <Offset>[
      for (final stroke in _strokes) ...stroke,
      ..._currentStroke,
    ];
    widget.onMaskDone(points, _brushSize);
    setState(() {
      _maskSaved = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Mask saved — the eraser model arrives on 3 Dec and will '
          'use it.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: widget.onCancel,
        ),
        title: const Text(
          'Object eraser',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(child: _paintArea()),
            _controlsCard(),
          ],
        ),
      ),
    );
  }

  Widget _paintArea() {
    if (_loadFailed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Could not load this photo.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: _subColor),
          ),
        ),
      );
    }
    final image = _decoded;
    if (image == null) {
      return Center(
        child: CircularProgressIndicator(color: _amber),
      );
    }
    final imageSize = Size(
      image.width.toDouble(),
      image.height.toDouble(),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = Size(constraints.maxWidth, constraints.maxHeight);
        final rect = _displayRect(area, imageSize);
        return GestureDetector(
          onPanStart: (details) => _onPanStart(details, area),
          onPanUpdate: (details) => _onPanUpdate(details, area),
          onPanEnd: _onPanEnd,
          child: Container(
            color: Colors.transparent,
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: Image.memory(
                    widget.imageBytes,
                    fit: BoxFit.contain,
                    cacheWidth: 1080,
                    cacheHeight: 1440,
                  ),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _MaskPainter(
                      strokes: <List<Offset>>[
                        ..._strokes,
                        _currentStroke,
                      ],
                      displayRect: rect,
                      brushSize: _brushSize,
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.65),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Paint over the object to remove it',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _controlsCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border(top: BorderSide(color: _borderColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Brush size',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${(_brushSize * 100).round()}% of width',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: QalamDesign.accentText(context),
                ),
              ),
            ],
          ),
          Slider(
            value: _brushSize,
            min: 0.02,
            max: 0.20,
            divisions: 18,
            label: '${(_brushSize * 100).round()}%',
            activeColor: _amber,
            onChanged: (value) {
              setState(() {
                _brushSize = value;
              });
            },
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _strokes.isEmpty ? null : _undoStroke,
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text(
                    'Undo stroke',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _hasMask ? _clearMask : null,
                  icon: const Icon(Icons.clear_rounded, size: 18),
                  label: const Text(
                    'Clear mask',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_hasMask)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Mask: $_maskPointCount points painted.',
                style: TextStyle(fontSize: 13, color: _subColor),
              ),
            ),
          const SizedBox(height: 12),
          _modelStatusCard(),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  onPressed: _handleErase,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: const Text(
                    'Erase',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: widget.onCancel,
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _modelStatusCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _amber.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _amber.withOpacity(0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.cloud_download_outlined,
              size: 20, color: QalamDesign.accentText(context)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Eraser model — coming 3 Dec',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Object eraser model downloads on first use (about '
                  '16 MB) — coming on 3 Dec. Nothing is erased yet: '
                  'paint your mask now and it will be used when the '
                  'model arrives.',
                  style: TextStyle(fontSize: 13, height: 1.5),
                ),
                if (_maskSaved)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Mask saved ✓ — $_maskPointCount points, ready for '
                      'the model.',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: QalamDesign.accentText(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints the painted mask strokes over the photo.
///
/// Strokes are normalised (0..1) image coordinates; they are mapped onto
/// [displayRect], the contain-fit rect of the image in the paint area.
/// [brushSize] is a fraction of the image width.
class _MaskPainter extends CustomPainter {
  /// Creates a mask painter for the given strokes.
  const _MaskPainter({
    required this.strokes,
    required this.displayRect,
    required this.brushSize,
  });

  /// Mask strokes, each a list of normalised points.
  final List<List<Offset>> strokes;

  /// Contain-fit rect of the image in the paint area.
  final Rect displayRect;

  /// Brush size as a fraction of the image width.
  final double brushSize;

  Offset _toDisplay(Offset normalized) {
    return Offset(
      displayRect.left + normalized.dx * displayRect.width,
      displayRect.top + normalized.dy * displayRect.height,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final width = brushSize * displayRect.width;
    final strokePaint = Paint()
      ..color = const Color(0xFFF59E0B).withOpacity(0.45)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    final dotPaint = Paint()
      ..color = const Color(0xFFF59E0B).withOpacity(0.45)
      ..style = PaintingStyle.fill;
    for (final stroke in strokes) {
      if (stroke.isEmpty) {
        continue;
      }
      final first = _toDisplay(stroke.first);
      if (stroke.length == 1) {
        canvas.drawCircle(first, width / 2, dotPaint);
        continue;
      }
      final path = Path()..moveTo(first.dx, first.dy);
      for (final point in stroke.skip(1)) {
        final p = _toDisplay(point);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MaskPainter oldDelegate) {
    return strokes != oldDelegate.strokes ||
        displayRect != oldDelegate.displayRect ||
        brushSize != oldDelegate.brushSize;
  }
}
