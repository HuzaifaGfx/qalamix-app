/// Draw / doodle brush panel (mockup watch-list item, for the editor
/// rail's Draw tool).
///
/// Freehand drawing canvas: finger strokes, colour picker, brush-size
/// slider, undo stroke, clear. Strokes are drawn live in the panel and
/// reported via [onStrokesDone] as a [StoredDrawStrokes] — fractional
/// points plus the draw-area size, so the coordinator can persist them
/// in the `.qalamix.json` project file under the optional `paths` field
/// and draw them onto the export (see `draw_strokes.dart` for the model,
/// the JSON schema and [renderStrokesOntoImage]).
///
/// Strokes are NOT lost on save any more: the coordinator stores the
/// returned [StoredDrawStrokes] on the project (optional `paths` field —
/// old project files without it still load) and composites them onto the
/// exported image. Until the export step lands, the coordinator also
/// keeps its existing fallback of baking strokes into a PNG image layer.
///
/// Wiring (coordinator):
/// ```dart
/// DrawPanel(
///   imageBytes: photoBytes, // optional background photo to draw on
///   initialStrokes: project.drawStrokes, // null when the project has none
///   onStrokesDone: (stored) {
///     project.drawStrokes = stored; // persist via the `paths` field
///     saveProject();
///   },
///   onClose: () => closeDrawTool(),
/// )
/// ```
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'design_system.dart';
import 'draw_strokes.dart';

export 'draw_strokes.dart' show DrawStrokesPainter, StoredDrawStrokes, Stroke;

const Color _amber = Color(0xFFF59E0B);

const List<Color> _kBrushColors = [
  Color(0xFF1C1917),
  Color(0xFFFFFFFF),
  Color(0xFFF59E0B),
  Color(0xFFDC2626),
  Color(0xFF2563EB),
  Color(0xFF16A34A),
  Color(0xFFDB2777),
  Color(0xFF7C3AED),
];

class DrawPanel extends StatefulWidget {
  const DrawPanel({
    super.key,
    this.imageBytes,
    this.initialStrokes,
    required this.onStrokesDone,
    this.onClose,
  });

  /// Optional background photo to draw on; null draws on a blank canvas.
  final Uint8List? imageBytes;

  /// Strokes already saved on the project (from the `paths` field).
  /// Null (or empty) starts a blank drawing.
  final StoredDrawStrokes? initialStrokes;

  /// Fires with the session's strokes plus the draw-area size when Done
  /// is tapped. The coordinator persists the result on the project
  /// (optional `paths` field) — strokes are no longer session-only.
  final void Function(StoredDrawStrokes strokes) onStrokesDone;

  final VoidCallback? onClose;

  @override
  State<DrawPanel> createState() => _DrawPanelState();
}

class _DrawPanelState extends State<DrawPanel> {
  late final List<Stroke> _strokes;
  List<Offset> _currentPoints = [];
  Color _color = _kBrushColors[0];
  double _width = 6;

  /// Logical size of the draw area, reported back with the strokes so
  /// the export renderer can scale brush widths correctly.
  Size _canvasSize = Size.zero;

  /// True once saved strokes were rescaled to this panel's width
  /// (only needed when reopening a drawing made at another size).
  bool _didRescaleInitial = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialStrokes;
    _strokes = initial == null
        ? <Stroke>[]
        : initial.strokes
            .map(
              (s) => Stroke(
                points: List<Offset>.from(s.points),
                color: s.color,
                width: s.width,
              ),
            )
            .toList();
    if (_strokes.isNotEmpty) {
      _color = _strokes.last.color;
      _width = _strokes.last.width;
    }
  }

  Offset _fractional(Offset local, Size size) {
    return Offset(
      (local.dx / size.width).clamp(0.0, 1.0),
      (local.dy / size.height).clamp(0.0, 1.0),
    );
  }

  /// Rescales saved stroke widths once, the first time the draw area's
  /// real size is known, so a drawing reopened at a different panel
  /// width keeps its visual brush weight.
  void _maybeRescaleInitial(Size size) {
    if (_didRescaleInitial) return;
    final initial = widget.initialStrokes;
    if (initial == null || initial.isEmpty || initial.canvasWidth <= 0) {
      _didRescaleInitial = true;
      return;
    }
    final scale = size.width / initial.canvasWidth;
    if ((scale - 1).abs() < 0.01) {
      _didRescaleInitial = true;
      return;
    }
    _didRescaleInitial = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _strokes.length; i++) {
          final s = _strokes[i];
          _strokes[i] = Stroke(
            points: s.points,
            color: s.color,
            width: s.width * scale,
          );
        }
      });
    });
  }

  StoredDrawStrokes get _stored => StoredDrawStrokes(
        canvasWidth: _canvasSize.width,
        canvasHeight: _canvasSize.height,
        strokes: List<Stroke>.unmodifiable(_strokes),
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Text(
              'Draw',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const Spacer(),
            TextButton(
              onPressed: _strokes.isEmpty
                  ? null
                  : () => setState(() => _strokes.removeLast()),
              child: const Text(
                'Undo stroke',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: _strokes.isEmpty && _currentPoints.isEmpty
                  ? null
                  : () => setState(() {
                        _strokes.clear();
                        _currentPoints = [];
                      }),
              child: const Text(
                'Clear',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB91C1C),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        AspectRatio(
          aspectRatio: 4 / 3,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              _canvasSize = size;
              _maybeRescaleInitial(size);
              return Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (widget.imageBytes != null)
                      Image.memory(widget.imageBytes!,
                          fit: BoxFit.cover,
                          cacheWidth: 1080,
                          cacheHeight: 1440),
                    GestureDetector(
                      onPanStart: (details) {
                        setState(() {
                          _currentPoints = [
                            _fractional(details.localPosition, size),
                          ];
                        });
                      },
                      onPanUpdate: (details) {
                        setState(() {
                          _currentPoints = [
                            ..._currentPoints,
                            _fractional(details.localPosition, size),
                          ];
                        });
                      },
                      onPanEnd: (_) {
                        if (_currentPoints.isEmpty) return;
                        setState(() {
                          _strokes.add(
                            Stroke(
                              points: List<Offset>.from(_currentPoints),
                              color: _color,
                              width: _width,
                            ),
                          );
                          _currentPoints = [];
                        });
                      },
                      child: CustomPaint(
                        painter: DrawStrokesPainter(
                          strokes: _strokes,
                          current: _currentPoints.isEmpty
                              ? null
                              : Stroke(
                                  points: _currentPoints,
                                  color: _color,
                                  width: _width,
                                ),
                        ),
                      ),
                    ),
                    if (_strokes.isEmpty && _currentPoints.isEmpty)
                      Center(
                        child: Text(
                          'Draw with your finger',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: QalamDesign.muted(context),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final color in _kBrushColors)
              GestureDetector(
                onTap: () => setState(() => _color = color),
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  color: Colors.transparent,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _color == color
                            ? _amber
                            : Theme.of(context).colorScheme.outlineVariant,
                        width: _color == color ? 2.5 : 1,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const SizedBox(
              width: 76,
              child: Text(
                'Brush size',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: Slider(
                value: _width,
                min: 1,
                max: 32,
                activeColor: _amber,
                onChanged: (value) => setState(() => _width = value),
              ),
            ),
            SizedBox(
              width: 40,
              child: Text(
                '${_width.round()}',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Strokes are saved with the project and drawn onto the export — '
          'they no longer vanish on save.',
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 12,
            color: QalamDesign.muted(context),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed:
                    widget.onClose ?? () => Navigator.of(context).maybePop(),
                child: const Text(
                  'Cancel',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: () => widget.onStrokesDone(_stored),
                style: FilledButton.styleFrom(backgroundColor: _amber),
                child: Text(
                  'Done (${_strokes.length} stroke${_strokes.length == 1 ? '' : 's'})',
                  style: const TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
