/// Edit background screen.
///
/// Shown right after the BG remover finishes. The teacher previews the
/// cut-out on a chosen background (Transparent / White / Amber tint /
/// Gradient / Photo), picks a shadow preset (None / Soft / Floor /
/// Floating) and an intensity, then taps Done.
///
/// This widget is selection state + callbacks only. The actual compositing
/// uses the existing export/canvas pipeline: the coordinator takes the
/// [BackgroundFinish] from [onFinishChanged] and composites the cutout
/// (transparent PNG from the AI remover) onto the chosen
/// background when exporting. Nothing here writes pixels.
///
/// Wiring (coordinator):
/// ```dart
/// backgroundFinishBuilder: (ctx, cutoutBytes) => BackgroundFinishStrip(
///   cutoutBytes: cutoutBytes,
///   initialFinish: _bgFinish,
///   onFinishChanged: (finish) => _bgFinish = finish,
/// ),
/// ```
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'design_system.dart';

enum BackgroundChoice { transparent, white, amberTint, gradient, photo }

enum ShadowPreset { none, soft, floor, floating }

String _backgroundLabel(BackgroundChoice choice) {
  switch (choice) {
    case BackgroundChoice.transparent:
      return 'Transparent';
    case BackgroundChoice.white:
      return 'White';
    case BackgroundChoice.amberTint:
      return 'Amber tint';
    case BackgroundChoice.gradient:
      return 'Gradient';
    case BackgroundChoice.photo:
      return 'Photo';
  }
}

/// The coordinator's compositing input: which background, which shadow,
/// and how strong (0..100).
class BackgroundFinish {
  const BackgroundFinish({
    this.background = BackgroundChoice.transparent,
    this.shadow = ShadowPreset.soft,
    this.intensity = 55,
  });

  final BackgroundChoice background;
  final ShadowPreset shadow;
  final double intensity;

  BackgroundFinish copyWith({
    BackgroundChoice? background,
    ShadowPreset? shadow,
    double? intensity,
  }) {
    return BackgroundFinish(
      background: background ?? this.background,
      shadow: shadow ?? this.shadow,
      intensity: intensity ?? this.intensity,
    );
  }
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter({this.isDark = false});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    const cell = 12.0;
    final light = Paint()
      ..color =
          isDark ? const Color(0xFF292524) : const Color(0xFFFFFFFF);
    final dark = Paint()
      ..color =
          isDark ? const Color(0xFF1C1917) : const Color(0xFFE7E5E4);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      light,
    );
    var row = 0;
    for (var y = 0.0; y < size.height; y += cell, row++) {
      for (var x = (row.isEven ? 0.0 : cell); x < size.width; x += cell * 2) {
        canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), dark);
      }
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter oldDelegate) => false;
}

class BackgroundFinishStrip extends StatefulWidget {
  const BackgroundFinishStrip({
    super.key,
    this.cutoutBytes,
    this.initialFinish = const BackgroundFinish(),
    required this.onFinishChanged,
  });

  /// Transparent PNG bytes from the AI remover; null shows a
  /// placeholder cutout.
  final Uint8List? cutoutBytes;

  final BackgroundFinish initialFinish;

  /// Fires on every selection change. The coordinator composites at export.
  final void Function(BackgroundFinish choice) onFinishChanged;

  @override
  State<BackgroundFinishStrip> createState() => _BackgroundFinishStripState();
}

class _BackgroundFinishStripState extends State<BackgroundFinishStrip> {
  late BackgroundFinish _finish;

  @override
  void initState() {
    super.initState();
    _finish = widget.initialFinish;
  }

  void _update(BackgroundFinish next) {
    setState(() => _finish = next);
    widget.onFinishChanged(next);
  }

  Widget _backgroundSwatch(BackgroundChoice choice) {
    switch (choice) {
      case BackgroundChoice.transparent:
        return CustomPaint(
          painter: _CheckerPainter(
            isDark: Theme.of(context).brightness == Brightness.dark,
          ),
        );
      case BackgroundChoice.white:
        return Container(color: Colors.white);
      case BackgroundChoice.amberTint:
        return Container(color: const Color(0xFFFEF3C7));
      case BackgroundChoice.gradient:
        return Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFF59E0B), Color(0xFFBE123C)],
            ),
          ),
        );
      case BackgroundChoice.photo:
        return Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0EA5E9), Color(0xFF134E4A)],
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit background'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(QalamDesign.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 10,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      QalamDesign.radiusXLarge,
                    ),
                    border: Border.all(
                      color: colorScheme.outlineVariant,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _backgroundSwatch(_finish.background),
                      Padding(
                        padding: const EdgeInsets.all(
                          QalamDesign.space16,
                        ),
                        child: widget.cutoutBytes == null
                              ? Container(
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Color(0xFFF59E0B),
                                        Color(0xFFB45309),
                                      ],
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.person,
                                    size: 36,
                                    color: Color(0xFF1C1917),
                                  ),
                                )
                              : Image.memory(
                                  widget.cutoutBytes!,
                                  fit: BoxFit.contain,
                                  cacheWidth: 600,
                                  cacheHeight: 600,
                                ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QalamDesign.space12),
              Center(
                child: Text(
                  'Cutout — ready to finish',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: QalamDesign.muted(context),
                  ),
                ),
              ),
              const SizedBox(height: QalamDesign.space16),
              const Text(
                'Background',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: QalamDesign.space8),
              Wrap(
                spacing: QalamDesign.space8,
                runSpacing: QalamDesign.space8,
                children: [
                  // Only finishes the export pipeline actually applies.
                  // Gradient / Photo are hidden until compositing lands:
                  // offering them would promise a background the saved
                  // photo never gets.
                  for (final choice in BackgroundChoice.values.where(
                    (c) =>
                        c != BackgroundChoice.gradient &&
                        c != BackgroundChoice.photo,
                  ))
                    GestureDetector(
                      onTap: () => _update(
                        _finish.copyWith(background: choice),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 80,
                            height: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                QalamDesign.radiusMedium,
                              ),
                              border: Border.all(
                                color: _finish.background == choice
                                    ? QalamDesign.accent
                                    : colorScheme.outlineVariant,
                                width: _finish.background == choice
                                    ? 2.5
                                    : 1,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: _backgroundSwatch(choice),
                          ),
                          const SizedBox(height: QalamDesign.space4),
                          SizedBox(
                            width: 80,
                            child: Text(
                              _backgroundLabel(choice),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _finish.background == choice
                                    ? QalamDesign.accentText(context)
                                    : QalamDesign.muted(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              // Shadow + Intensity are hidden, not wired: the export
              // pipeline never reads them, so the controls would promise
              // an effect the saved photo never gets. BackgroundFinish
              // keeps the fields (soft / 55 defaults) for when shadow
              // compositing lands.
              const SizedBox(height: QalamDesign.space16),
              QalamPrimaryButton(
                label: 'Done',
                onPressed: () => Navigator.of(context).pop(),
              ),
              const SizedBox(height: QalamDesign.space8),
            ],
          ),
        ),
      ),
    );
  }
}
