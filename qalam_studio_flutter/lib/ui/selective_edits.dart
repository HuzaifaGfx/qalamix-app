/// Selective edits panel (mockup fix #3, screen ㉕).
///
/// Tap the photo to add an amber control point; drag a point to move it;
/// pinch (two fingers) changes the selected point's radius, and the Radius
/// slider does the same for users who find pinch fiddly. Three sliders
/// (Brightness / Contrast / Saturation) plus an Amount slider.
///
/// Honest limits (Fix #4 — the masked engine is 3 Dec work):
/// * The live preview is UNMASKED: it runs the existing Adjust pipeline
///   ([buildLayerColorFilter] from `lib/engine/filter_matrix.dart`, the
///   same colour grade `layer_canvas.dart` applies to layers) over the
///   whole photo. The sliders below genuinely adjust the whole photo —
///   nothing here edits only inside a point's radius yet.
/// * Control points are recorded and kept for the 3 Dec masked engine;
///   they do NOT change the photo today. The header says so instead of
///   calling them "active".
/// * NO one-tap mask chip is shown: Subject / Sky / Background masks do
///   not exist in the app yet — a chip would pretend a mask was computed.
///   The [SelectiveMaskKind] enum is kept for the 3 Dec engine.
/// * Structure has no field in [FilterSettings] and no engine pass, so
///   its slider is HIDDEN too. The [SelectiveValues.structure] field is
///   kept (default 0) for the 3 Dec engine; it no longer folds into the
///   preview contrast — a UI-only fake lift is worse than no slider.
///
/// Wiring (coordinator):
/// ```dart
/// SelectiveEditsPanel(
///   imageBytes: photoBytes,
///   onMaskChanged: (points) => _selectivePoints = points,
///   onValuesChanged: (values) => _selectiveValues = values,
/// )
/// ```
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'design_system.dart';

import '../engine/filter_matrix.dart';
import '../models/design_project.dart';

const Color _amber = Color(0xFFF59E0B);

/// Which one-tap mask the 3 Dec masked engine will compute (or none).
/// Unused until then — no chip in the panel records a mask today, so
/// nothing here may claim one was applied.
enum SelectiveMaskKind { none, subject, sky, background }

/// One control point. [position] is fractional (0..1) across the photo;
/// [radius] is the fractional radius of the dashed circle (0.05..0.5).
class SelectivePoint {
  const SelectivePoint({required this.position, this.radius = 0.12});

  final Offset position;
  final double radius;

  SelectivePoint copyWith({Offset? position, double? radius}) {
    return SelectivePoint(
      position: position ?? this.position,
      radius: radius ?? this.radius,
    );
  }
}

/// The four slider values (-100..100) plus the Amount (0..100).
class SelectiveValues {
  const SelectiveValues({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.structure = 0,
    this.amount = 70,
  });

  final double brightness;
  final double contrast;
  final double saturation;
  final double structure;
  final double amount;

  SelectiveValues copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? structure,
    double? amount,
  }) {
    return SelectiveValues(
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
      structure: structure ?? this.structure,
      amount: amount ?? this.amount,
    );
  }

  /// Maps the -100..100 sliders onto the existing [FilterSettings] the
  /// Adjust pipeline understands. Structure is NOT folded in (it has no
  /// engine pass — the slider is hidden until 3 Dec).
  FilterSettings toFilterSettings() {
    final amountScale = amount / 100;
    return FilterSettings(
      brightness: 1 + (brightness / 200) * amountScale,
      contrast: 1 + (contrast / 200) * amountScale,
      saturate: 1 + (saturation / 100) * amountScale,
    );
  }
}

class _PointsPainter extends CustomPainter {
  const _PointsPainter({required this.points, required this.selectedIndex});

  final List<SelectivePoint> points;
  final int selectedIndex;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      final center = Offset(
        point.position.dx * size.width,
        point.position.dy * size.height,
      );
      final radius = point.radius * size.width;
      final isSelected = i == selectedIndex;
      final circlePaint = Paint()
        ..color = _amber
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSelected ? 2 : 1.5;
      // Dashed circle, drawn as short arc segments.
      const segments = 24;
      for (var s = 0; s < segments; s += 2) {
        final start = (s / segments) * 6.283185307;
        final sweep = (1 / segments) * 6.283185307;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          start,
          sweep,
          false,
          circlePaint,
        );
      }
      final dotPaint = Paint()..color = _amber;
      canvas.drawCircle(center, isSelected ? 8 : 6, dotPaint);
      final ringPaint = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      canvas.drawCircle(center, isSelected ? 8 : 6, ringPaint);
    }
  }

  @override
  bool shouldRepaint(_PointsPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.selectedIndex != selectedIndex;
  }
}

class SelectiveEditsPanel extends StatefulWidget {
  const SelectiveEditsPanel({
    super.key,
    this.imageBytes,
    this.initialPoints = const [],
    this.initialValues = const SelectiveValues(),
    required this.onMaskChanged,
    required this.onValuesChanged,
  });

  /// Photo bytes for the preview; null shows a placeholder.
  final Uint8List? imageBytes;

  final List<SelectivePoint> initialPoints;

  final SelectiveValues initialValues;

  /// Fires whenever points are added, moved, removed or resized.
  final void Function(List<SelectivePoint> points) onMaskChanged;

  /// Fires on every slider change.
  final void Function(SelectiveValues values) onValuesChanged;

  @override
  State<SelectiveEditsPanel> createState() => _SelectiveEditsPanelState();
}

class _SelectiveEditsPanelState extends State<SelectiveEditsPanel> {
  late List<SelectivePoint> _points;
  late SelectiveValues _values;
  int _selectedIndex = -1;
  double _scaleStartRadius = 0.12;

  @override
  void initState() {
    super.initState();
    _points = List<SelectivePoint>.from(widget.initialPoints);
    _values = widget.initialValues;
    if (_points.isNotEmpty) _selectedIndex = 0;
  }

  void _emitMask() {
    widget.onMaskChanged(List<SelectivePoint>.unmodifiable(_points));
  }

  void _emitValues() {
    widget.onValuesChanged(_values);
  }

  int _nearestPoint(Offset fractional, Size size, double maxDistance) {
    var best = -1;
    var bestDistance = maxDistance;
    for (var i = 0; i < _points.length; i++) {
      final center = Offset(
        _points[i].position.dx * size.width,
        _points[i].position.dy * size.height,
      );
      final distance = (Offset(
                fractional.dx * size.width,
                fractional.dy * size.height,
              ) -
              center)
          .distance;
      if (distance < bestDistance) {
        bestDistance = distance;
        best = i;
      }
    }
    return best;
  }

  Widget _sliderRow(
    String label,
    double value,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(
            label,
            style: const TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: -100,
            max: 100,
            activeColor: _amber,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '${value > 0 ? '+' : ''}${value.round()}',
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = width * 9 / 16;
            final size = Size(width, height);
            final preview = widget.imageBytes == null
                ? Container(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFBAE6FD), Color(0xFFFDE68A)],
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Center(
                      child: Text(
                        'No photo — connect a photo to preview',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: QalamDesign.muted(context),
                        ),
                      ),
                    ),
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: ColorFiltered(
                      colorFilter: buildLayerColorFilter(
                        _values.toFilterSettings(),
                      ),
                      child: Image.memory(
                        widget.imageBytes!,
                        fit: BoxFit.cover,
                        width: width,
                        height: height,
                        cacheWidth: (width * 2).round(),
                        cacheHeight: (height * 2).round(),
                      ),
                    ),
                  );
            return SizedBox(
              width: width,
              height: height,
              child: Stack(
                children: [
                  preview,
                  Positioned.fill(
                    child: GestureDetector(
                      onTapDown: (details) {
                        final fractional = Offset(
                          (details.localPosition.dx / size.width)
                              .clamp(0.0, 1.0),
                          (details.localPosition.dy / size.height)
                              .clamp(0.0, 1.0),
                        );
                        final near = _nearestPoint(fractional, size, 28);
                        setState(() {
                          if (near >= 0) {
                            _selectedIndex = near;
                          } else if (_points.length < 8) {
                            _points.add(
                              SelectivePoint(position: fractional),
                            );
                            _selectedIndex = _points.length - 1;
                          }
                        });
                        _emitMask();
                      },
                      onScaleStart: (_) {
                        if (_selectedIndex >= 0) {
                          _scaleStartRadius = _points[_selectedIndex].radius;
                        }
                      },
                      onScaleUpdate: (details) {
                        if (_selectedIndex < 0) return;
                        setState(() {
                          if (details.pointerCount >= 2) {
                            // Pinch = radius.
                            final radius = (_scaleStartRadius * details.scale)
                                .clamp(0.05, 0.5);
                            _points[_selectedIndex] = _points[_selectedIndex]
                                .copyWith(radius: radius);
                          } else {
                            // One finger drag = move the point.
                            final fractional = Offset(
                              (details.localFocalPoint.dx / size.width)
                                  .clamp(0.0, 1.0),
                              (details.localFocalPoint.dy / size.height)
                                  .clamp(0.0, 1.0),
                            );
                            _points[_selectedIndex] =
                                _points[_selectedIndex].copyWith(
                              position: fractional,
                            );
                          }
                        });
                        _emitMask();
                      },
                      child: CustomPaint(
                        painter: _PointsPainter(
                          points: _points,
                          selectedIndex: _selectedIndex,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.8),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Tap photo = point • Pinch = radius',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text(
              'Selective',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _points.isEmpty
                  ? 'tap the photo to add a point'
                  : '${_points.length} point${_points.length == 1 ? '' : 's'} saved for the masked engine',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: QalamDesign.accentText(context),
              ),
            ),
            const Spacer(),
            if (_selectedIndex >= 0)
              TextButton(
                onPressed: () {
                  setState(() {
                    _points.removeAt(_selectedIndex);
                    _selectedIndex = _points.isEmpty ? -1 : 0;
                  });
                  _emitMask();
                },
                child: const Text(
                  'Delete point',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.red,
                  ),
                ),
              ),
          ],
        ),
        if (_selectedIndex >= 0)
          Row(
            children: [
              const SizedBox(
                width: 84,
                child: Text(
                  'Radius',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: Slider(
                  value: _points[_selectedIndex].radius,
                  min: 0.05,
                  max: 0.5,
                  activeColor: _amber,
                  onChanged: (value) {
                    setState(() {
                      _points[_selectedIndex] =
                          _points[_selectedIndex].copyWith(radius: value);
                    });
                    _emitMask();
                  },
                ),
              ),
            ],
          ),
        _sliderRow(
          'Brightness',
          _values.brightness,
          (v) => setState(() {
            _values = _values.copyWith(brightness: v);
            _emitValues();
          }),
        ),
        _sliderRow(
          'Contrast',
          _values.contrast,
          (v) => setState(() {
            _values = _values.copyWith(contrast: v);
            _emitValues();
          }),
        ),
        _sliderRow(
          'Saturation',
          _values.saturation,
          (v) => setState(() {
            _values = _values.copyWith(saturation: v);
            _emitValues();
          }),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const SizedBox(
              width: 84,
              child: Text(
                'Amount',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: Slider(
                value: _values.amount,
                min: 0,
                max: 100,
                activeColor: _amber,
                onChanged: (v) => setState(() {
                  _values = _values.copyWith(amount: v);
                  _emitValues();
                }),
              ),
            ),
            SizedBox(
              width: 44,
              child: Text(
                '${_values.amount.round()}%',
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
        Text(
          'Edits apply to the whole photo. Control points are saved for '
          'the masked engine — they don\'t change the photo yet. '
          'Subject / Sky / Background masks and Structure are hidden until '
          'the engine arrives.',
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 12,
            color: QalamDesign.muted(context),
          ),
        ),
      ],
    );
  }
}
