import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import '../models/design_project.dart';
import 'filter_matrix.dart';

/// Shared canvas zoom state (Option A). Owned by the studio and rendered
/// in the top bar — the floating zoom pill over the canvas is gone.
/// The canvas listens to it and applies external changes around the
/// canvas centre; pinch and pan push their zoom back out to it, so the
/// top bar always shows the same value.
class CanvasZoomController extends ValueNotifier<double> {
  CanvasZoomController() : super(1.0);

  /// Current zoom, 0.4–4.0 (matches the canvas clamp).
  double get zoom => value;

  void setZoom(double v) {
    value = v.clamp(0.4, 4.0).toDouble();
  }

  void reset() => setZoom(1.0);
}

class LayerCanvas extends StatefulWidget {
  final DocumentPage page;
  final String? selectedLayerId;
  final GlobalKey? exportBoundaryKey;
  final bool showSelectionHandles;
  final bool showGuides;
  final bool hideOverlaysForExport;
  final bool forceTransparentBackground;
  final ValueChanged<String?> onSelectLayer;
  final ValueChanged<DesignLayer> onUpdateLayer;
  final VoidCallback? onInteractionStart;
  final CanvasZoomController? zoomController;

  /// L1: bumped by the studio on every slider tick. The artboard
  /// painter listens to it and repaints without rebuilding any widget
  /// (the studio never calls setState for a tick). Null = repaint only
  /// when the widget rebuilds.
  final Listenable? repaintListenable;

  /// L2: true while a canvas-affecting slider is being dragged in the
  /// studio — the painter then renders effects at preview quality
  /// (blur stack skipped). The canvas also treats its own drags and
  /// pinches as preview. Null = never preview from the studio side.
  final ValueListenable<bool>? previewQuality;

  const LayerCanvas({
    super.key,
    required this.page,
    required this.selectedLayerId,
    this.exportBoundaryKey,
    this.showSelectionHandles = true,
    this.showGuides = true,
    this.hideOverlaysForExport = false,
    this.forceTransparentBackground = false,
    required this.onSelectLayer,
    required this.onUpdateLayer,
    this.onInteractionStart,
    this.zoomController,
    this.repaintListenable,
    this.previewQuality,
  });

  @override
  State<LayerCanvas> createState() => _LayerCanvasState();
}

class _LayerCanvasState extends State<LayerCanvas> {
  final TransformationController _transformController =
      TransformationController();
  final GlobalKey _canvasStackKey = GlobalKey();

  final Map<String, ui.Image> _decodedImages = {};
  final Set<String> _loadingImageKeys = {};
  final Map<String, String> _fileMtimeCache = {};

  // L2: cached TextPainters (layout is the expensive part; paint is
  // cheap) and a pre-composed vector Picture of the whole artboard,
  // re-recorded only when the layer fingerprint changes while idle.
  // The Picture records vector ops, so it re-rasters sharply at any
  // zoom / DPR — it is not a bitmap snapshot.
  final _TextPainterCache _textCache = _TextPainterCache();
  ui.Picture? _staticPicture;
  int _staticPictureVersion = -1;

  final Map<int, Offset> _activePointers = {};
  bool _isPinching = false;
  double _currentZoom = 1.0;
  // Last laid-out viewport size, for applying external zoom changes
  // around the canvas centre.
  double _lastVw = 360.0;
  double _lastVh = 800.0;
  DateTime _lastMultiTouchAt = DateTime.fromMillisecondsSinceEpoch(0);
  double _pinchStartDistance = 1.0;
  Offset _pinchStartFocal = Offset.zero;
  Matrix4 _pinchStartMatrix = Matrix4.identity();

  DesignLayer? _preDragLayer;
  double _preDragX = 0.0;
  double _preDragY = 0.0;
  double _preDragW = 0.0;
  double _preDragH = 0.0;
  double _preDragFontSize = 0.0;
  double _preDragRot = 0.0;
  DateTime _preDragAt = DateTime.fromMillisecondsSinceEpoch(0);

  double _rotateStartAngle = 0.0;
  double _rotateStartDeg = 0.0;
  Offset _rotateCenterGlobal = Offset.zero;
  Offset _panStartCanvas = Offset.zero;
  bool _snapX = false;
  bool _snapY = false;

  @override
  void initState() {
    super.initState();
    _syncDecodedImages();
    widget.zoomController?.addListener(_onExternalZoom);
    if (widget.zoomController != null) {
      _currentZoom = widget.zoomController!.zoom;
    }
  }

  @override
  void didUpdateWidget(covariant LayerCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDecodedImages();
    if (oldWidget.zoomController != widget.zoomController) {
      oldWidget.zoomController?.removeListener(_onExternalZoom);
      widget.zoomController?.addListener(_onExternalZoom);
    }
  }

  /// An external zoom change (top-bar buttons): apply it around the
  /// canvas centre using the last laid-out viewport size.
  void _onExternalZoom() {
    final c = widget.zoomController;
    if (c == null) return;
    if ((c.zoom - _currentZoom).abs() < 0.001) return;
    _setZoomAroundCenter(c.zoom, _lastVw, _lastVh);
  }

  /// Push an internal zoom change (pinch / pan) out to the controller
  /// so the top bar shows the same value. No loop: _onExternalZoom
  /// returns early when the values already match.
  void _syncZoomToController() {
    final c = widget.zoomController;
    if (c == null) return;
    if ((c.zoom - _currentZoom).abs() < 0.001) return;
    c.setZoom(_currentZoom);
  }

  @override
  void dispose() {
    widget.zoomController?.removeListener(_onExternalZoom);
    _transformController.dispose();
    _staticPicture?.dispose();
    _staticPicture = null;
    _textCache.dispose();
    for (final img in _decodedImages.values) {
      img.dispose();
    }
    _decodedImages.clear();
    super.dispose();
  }

  /// L2: a cheap fingerprint of everything the artboard painter reads.
  /// Layers are mutated in place (drag handlers, studio sliders), so
  /// object identity cannot tell us anything changed — this hash can.
  /// It is what [_ArtboardPainter.shouldRepaint] compares, and what
  /// decides whether the pre-composed Picture is still current.
  int _artboardFingerprint(
    DocumentPage page,
    Map<String, ui.Image> layerImages,
    bool forceTransparentBackground,
    bool previewQuality,
  ) {
    final parts = <Object?>[
      page.width,
      page.height,
      page.backgroundColor.value,
      forceTransparentBackground,
      previewQuality,
    ];
    for (final layer in page.layers) {
      parts.add(layer.type.index);
      parts.add(layer.visible);
      parts.add(layer.x);
      parts.add(layer.y);
      parts.add(layer.width);
      parts.add(layer.height);
      parts.add(layer.rotation);
      parts.add(layer.opacity);
      parts.add(layer.blendMode.index);
      if (layer.type == LayerType.text) {
        parts.add(layer.text);
        parts.add(layer.fontFamily);
        parts.add(layer.fontSize);
        parts.add(layer.fontWeight);
        parts.add(layer.lineHeight);
        parts.add(layer.textColor.value);
        parts.add(layer.textAlign?.index);
        parts.add(layer.isRtl);
        parts.add(layer.textBgColor.value);
        parts.add(layer.letterSpacing);
        parts.add(layer.textStrokeColor.value);
        parts.add(layer.textStrokeWidth);
        parts.add(layer.textShadowColor.value);
        parts.add(layer.textShadowBlur);
        parts.add(layer.textShadowOffsetX);
        parts.add(layer.textShadowOffsetY);
      } else if (layer.type == LayerType.image) {
        parts.add(_imageSourceKey(layer));
        parts.add(layerImages[layer.id]?.width);
        parts.add(layerImages[layer.id]?.height);
        parts.add(layer.borderRadius);
        parts.add(layer.flipX);
        parts.add(layer.flipY);
        parts.add(layer.aspectLocked);
        parts.add(layer.objectFit.index);
        final f = layer.filters;
        parts.add(f.brightness);
        parts.add(f.contrast);
        parts.add(f.saturate);
        parts.add(f.sepia);
        parts.add(f.grayscale);
        parts.add(f.removeWhite);
        parts.add(f.blackAndWhite);
        parts.add(f.guilloche);
        parts.add(f.guillocheContrast);
        parts.add(f.guillocheBend);
        parts.add(f.guillocheOpacity);
        parts.add(f.guillochePattern);
        parts.add(f.softGlow);
        parts.add(f.rosyTint);
        parts.add(f.skinSmooth);
        parts.add(f.portraitBlur);
        parts.add(layer.processedWhiteRemovedBytes == null
            ? null
            : identityHashCode(layer.processedWhiteRemovedBytes));
        parts.add(layer.processedWhiteRemovedBytes?.length);
        parts.add(layer.processedGuillocheBytes == null
            ? null
            : identityHashCode(layer.processedGuillocheBytes));
        parts.add(layer.processedGuillocheBytes?.length);
      } else {
        parts.add(layer.shapeKind);
        parts.add(layer.textColor.value);
        parts.add(layer.shapeStrokeColor.value);
        parts.add(layer.shapeStrokeWidth);
        parts.add(layer.borderRadius);
        parts.add(layer.shapeGradientDirection);
        for (final c in layer.shapeGradientColors) {
          parts.add(c.value);
        }
      }
    }
    return Object.hashAll(parts);
  }

  /// Effective display source for an image layer, highest priority first:
  /// AI background-removed file -> enhanced file -> guilloche bytes ->
  /// white-removed bytes -> original file. A file tier whose file is missing
  /// (deleted from storage) falls through to the next tier. Keep in sync
  /// with the top-level [_effectiveLayerImageSource] used by export.
  String _imageSourceKey(DesignLayer layer) {
    String? fileKey(String tier, String path) {
      var stamp = _fileMtimeCache[path];
      if (stamp == null) {
        try {
          final f = File(path);
          if (f.existsSync()) {
            stamp =
                '${f.lengthSync()}_${f.lastModifiedSync().millisecondsSinceEpoch}';
          } else {
            stamp = 'missing';
          }
        } catch (_) {
          stamp = 'err';
        }
        _fileMtimeCache[path] = stamp;
      }
      if (stamp == 'missing' || stamp == 'err') return null;
      return '$tier:$path:$stamp';
    }

    final bg = layer.backgroundRemovedPath;
    if (bg != null) {
      final k = fileKey('b', bg);
      if (k != null) return k;
    }
    final enh = layer.enhancedPath;
    if (enh != null) {
      final k = fileKey('e', enh);
      if (k != null) return k;
    }
    if (layer.filters.guilloche && layer.processedGuillocheBytes != null) {
      final b = layer.processedGuillocheBytes!;
      return 'g:${layer.id}:${identityHashCode(b)}:${b.length}';
    }
    if (layer.processedWhiteRemovedBytes != null) {
      final b = layer.processedWhiteRemovedBytes!;
      return 'w:${layer.id}:${identityHashCode(b)}:${b.length}';
    }
    if (layer.localImagePath != null) {
      final k = fileKey('f', layer.localImagePath!);
      if (k != null) return k;
    }
    return '';
  }

  void _syncDecodedImages() {
    final activeKeys = <String>{};
    for (final layer in widget.page.layers) {
      if (!layer.visible || layer.type != LayerType.image) continue;
      final key = _imageSourceKey(layer);
      if (key.isEmpty) continue;
      activeKeys.add(key);
      if (!_decodedImages.containsKey(key) &&
          !_loadingImageKeys.contains(key)) {
        _loadingImageKeys.add(key);
        unawaited(_decodeLayerImage(layer, key));
      }
    }

    final staleKeys =
        _decodedImages.keys.where((k) => !activeKeys.contains(k)).toList();
    if (staleKeys.isNotEmpty) {
      final toDispose = <ui.Image>[];
      for (final k in staleKeys) {
        final removed = _decodedImages.remove(k);
        if (removed != null) toDispose.add(removed);
      }
      if (toDispose.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final img in toDispose) {
            img.dispose();
          }
        });
      }
    }
  }

  Future<void> _decodeLayerImage(DesignLayer layer, String key) async {
    try {
      Uint8List? bytes;
      final src = _effectiveLayerImageSource(layer);
      if (src.bytes != null) {
        bytes = src.bytes;
      } else if (src.filePath != null) {
        final file = File(src.filePath!);
        if (await file.exists()) {
          bytes = await file.readAsBytes();
        }
      }
      if (bytes == null || bytes.isEmpty) {
        _loadingImageKeys.remove(key);
        return;
      }
      // L3: decode at most 2048 px on the longest side. A 48 MP photo
      // is ~8000 px / ~48 MB decoded, but the canvas never shows more
      // than 2048 px of it. Export decodes separately at export size
      // (see renderPagePngBytes), so export quality is unaffected.
      final decoded = await (() async {
        final codec = await ui.instantiateImageCodec(
          bytes!,
          targetWidth: 2048,
          targetHeight: 2048,
        );
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      })()
          .timeout(const Duration(seconds: 10));
      if (!mounted) {
        _loadingImageKeys.remove(key);
        decoded.dispose();
        return;
      }
      setState(() {
        _loadingImageKeys.remove(key);
        final prev = _decodedImages[key];
        _decodedImages[key] = decoded;
        if (prev != null && !identical(prev, decoded)) {
          WidgetsBinding.instance.addPostFrameCallback((_) => prev.dispose());
        }
      });
    } catch (_) {
      _loadingImageKeys.remove(key);
    }
  }

  Offset _globalToCanvas(Offset globalPos) {
    final box =
        _canvasStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return Offset.zero;
    return box.globalToLocal(globalPos);
  }

  bool get _blockLayerInteraction =>
      _activePointers.length > 1 ||
      _isPinching ||
      DateTime.now().difference(_lastMultiTouchAt).inMilliseconds < 300;

  void _capturePreDrag(DesignLayer layer) {
    _preDragLayer = layer;
    _preDragX = layer.x;
    _preDragY = layer.y;
    _preDragW = layer.width;
    _preDragH = layer.height;
    _preDragFontSize = layer.fontSize;
    _preDragRot = layer.rotation;
    _preDragAt = DateTime.now();
  }

  void _restorePreDragIfRecent() {
    final l = _preDragLayer;
    if (l != null &&
        DateTime.now().difference(_preDragAt).inMilliseconds < 420) {
      l.x = _preDragX;
      l.y = _preDragY;
      l.width = _preDragW;
      l.height = _preDragH;
      l.fontSize = _preDragFontSize;
      l.rotation = _preDragRot;
      widget.onUpdateLayer(l);
    }
    _preDragLayer = null;
  }

  void _setZoomAroundCenter(double nextZoom, double vw, double vh) {
    final clamped = nextZoom.clamp(0.4, 4.0).toDouble();
    final cur = _transformController.value.clone();
    final curScale = cur.getMaxScaleOnAxis();
    final ratio = clamped / (curScale <= 0 ? 1.0 : curScale);
    final cx = vw / 2.0;
    final cy = vh / 2.0;
    final nextMatrix = Matrix4.identity()
      ..translate(cx, cy)
      ..scale(ratio)
      ..translate(-cx, -cy)
      ..multiply(cur);
    setState(() {
      _currentZoom = clamped;
      _transformController.value = nextMatrix;
    });
    _syncZoomToController();
  }

  Offset _layerCenterGlobal(DesignLayer layer) {
    final box =
        _canvasStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return Offset.zero;
    return box.localToGlobal(
        Offset(layer.x + layer.width / 2, layer.y + layer.height / 2));
  }

  @override
  Widget build(BuildContext context) {
    _syncDecodedImages();
    final page = widget.page;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final layerImages = <String, ui.Image>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.type != LayerType.image) continue;
      final key = _imageSourceKey(layer);
      final img = _decodedImages[key];
      if (img != null) {
        layerImages[layer.id] = img;
      }
    }

    // L2: preview quality while the user is dragging something — a
    // canvas drag/pinch, or a slider drag in the studio (via the
    // notifier). The painter then skips the blur stack; the full stack
    // is re-applied when the interaction ends (see _ArtboardPainter).
    final previewQuality = (widget.previewQuality?.value ?? false) ||
        _isPinching ||
        _activePointers.isNotEmpty;
    final fingerprint = _artboardFingerprint(
      page,
      layerImages,
      widget.forceTransparentBackground,
      previewQuality,
    );
    // L2 pre-compose: while idle, re-record the whole artboard into one
    // vector Picture when the layers changed. During an interaction we
    // paint live at preview quality instead — no re-record per frame.
    // The Picture is rebuilt from the same painter, so what it shows is
    // exactly what a live paint shows.
    if (!previewQuality && fingerprint != _staticPictureVersion) {
      final recorder = ui.PictureRecorder();
      final recordCanvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, page.width, page.height),
      );
      _ArtboardPainter(
        page: page,
        layerImages: layerImages,
        forceTransparentBackground: widget.forceTransparentBackground,
        layersVersion: fingerprint,
        textCache: _textCache,
      ).paint(recordCanvas, Size(page.width, page.height));
      final nextPicture = recorder.endRecording();
      _staticPicture?.dispose();
      _staticPicture = nextPicture;
      _staticPictureVersion = fingerprint;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = math.max(1.0, constraints.maxWidth - 12.0);
        final availH = math.max(1.0, constraints.maxHeight - 12.0);
        _lastVw = constraints.maxWidth;
        _lastVh = constraints.maxHeight;
        final fitScale = math.min(
          availW / math.max(1.0, page.width),
          availH / math.max(1.0, page.height),
        );
        final displayScale = (fitScale * _currentZoom).clamp(0.08, 4.0);
        final invScale = (1.0 / displayScale).clamp(0.35, 14.0);

        DesignLayer? selectedLayer;
        if (widget.showSelectionHandles && widget.selectedLayerId != null) {
          for (final l in page.layers) {
            if (l.visible &&
                !l.isCanvasBackground &&
                l.id == widget.selectedLayerId) {
              selectedLayer = l;
              break;
            }
          }
        }

        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _StudioStageDotGridPainter(isDark: isDark),
                ),
              ),
            ),
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (e) {
                _activePointers[e.pointer] = e.localPosition;
                if (_activePointers.length >= 2) {
                  _restorePreDragIfRecent();
                  final pts = _activePointers.values.take(2).toList();
                  _pinchStartDistance =
                      math.max(12.0, (pts[1] - pts[0]).distance);
                  _pinchStartFocal = (pts[0] + pts[1]) / 2.0;
                  _pinchStartMatrix = _transformController.value.clone();
                  setState(() {
                    _isPinching = true;
                    _lastMultiTouchAt = DateTime.now();
                  });
                }
              },
              onPointerMove: (e) {
                if (!_activePointers.containsKey(e.pointer)) return;
                _activePointers[e.pointer] = e.localPosition;
                if (_activePointers.length >= 2 && _isPinching) {
                  final pts = _activePointers.values.take(2).toList();
                  final dist = math.max(12.0, (pts[1] - pts[0]).distance);
                  final focal = (pts[0] + pts[1]) / 2.0;
                  final startScale = _pinchStartMatrix.getMaxScaleOnAxis();
                  final safeStartScale = startScale <= 0 ? 1.0 : startScale;
                  final targetScale =
                      (safeStartScale * (dist / _pinchStartDistance))
                          .clamp(0.4, 4.0)
                          .toDouble();
                  final appliedRatio = targetScale / safeStartScale;
                  final nextMatrix = Matrix4.identity()
                    ..translate(focal.dx, focal.dy)
                    ..scale(appliedRatio)
                    ..translate(-_pinchStartFocal.dx, -_pinchStartFocal.dy)
                    ..multiply(_pinchStartMatrix);
                  _transformController.value = nextMatrix;
                  _lastMultiTouchAt = DateTime.now();
                  if ((targetScale - _currentZoom).abs() > 0.01) {
                    setState(() => _currentZoom = targetScale);
                    _syncZoomToController();
                  }
                }
              },
              onPointerUp: (e) {
                _activePointers.remove(e.pointer);
                if (_activePointers.length <= 1 && _isPinching) {
                  setState(() {
                    _lastMultiTouchAt = DateTime.now();
                    _isPinching = false;
                  });
                }
              },
              onPointerCancel: (e) {
                _activePointers.remove(e.pointer);
                if (_activePointers.length <= 1 && _isPinching) {
                  setState(() {
                    _lastMultiTouchAt = DateTime.now();
                    _isPinching = false;
                  });
                }
              },
              child: InteractiveViewer(
                transformationController: _transformController,
                panEnabled: _activePointers.length <= 1 &&
                    !_isPinching &&
                    _currentZoom > 1.02,
                scaleEnabled: false,
                minScale: 0.4,
                maxScale: 4.0,
                boundaryMargin: const EdgeInsets.all(220),
                onInteractionUpdate: (_) {
                  if (_isPinching) return;
                  final nextZoom =
                      _transformController.value.getMaxScaleOnAxis();
                  if ((nextZoom - _currentZoom).abs() > 0.02) {
                    setState(() => _currentZoom = nextZoom);
                    _syncZoomToController();
                  }
                },
                onInteractionEnd: (_) {
                  final nextZoom =
                      _transformController.value.getMaxScaleOnAxis();
                  setState(() {
                    _currentZoom = nextZoom;
                    if (_isPinching && _activePointers.length <= 1) {
                      _lastMultiTouchAt = DateTime.now();
                      _isPinching = false;
                    }
                  });
                },
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: AspectRatio(
                      aspectRatio: page.width / math.max(1, page.height),
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: Container(
                          decoration: widget.forceTransparentBackground
                              ? null
                              : BoxDecoration(
                                  border: Border.all(
                                    color: isDark
                                        ? const Color(0xFF2B313D)
                                        : const Color(0xFFCBD5E1),
                                    width: 1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      blurRadius: 32,
                                      spreadRadius: 2,
                                      offset: const Offset(0, 10),
                                      color: isDark
                                          ? Colors.black.withOpacity(0.65)
                                          : Colors.black.withOpacity(0.18),
                                    ),
                                  ],
                                ),
                          child: RepaintBoundary(
                            key: widget.exportBoundaryKey,
                            child: SizedBox(
                              width: page.width,
                              height: page.height,
                              child: Stack(
                                key: _canvasStackKey,
                                clipBehavior: Clip.none,
                                children: [
                                  // Single unified Canvas Picture: guarantees all 12 BlendModes and 0..100% Opacity
                                  // composite accurately against page background & lower layers in both Impeller & Skia.
                                  Positioned.fill(
                                    child: _buildArtboardPaint(
                                      page: page,
                                      layerImages: layerImages,
                                      fingerprint: fingerprint,
                                      previewQuality: previewQuality,
                                    ),
                                  ),
                                  // Interactive gesture hit-targets & clipped selection box (pure hit layer, zero artwork)
                                  Positioned.fill(
                                    child: ClipRect(
                                      clipBehavior: Clip.hardEdge,
                                      child: Stack(
                                        clipBehavior: Clip.hardEdge,
                                        children: [
                                          Positioned.fill(
                                            child: GestureDetector(
                                              behavior:
                                                  HitTestBehavior.translucent,
                                              onTap: () {
                                                if (_blockLayerInteraction)
                                                  return;
                                                widget.onSelectLayer(null);
                                              },
                                            ),
                                          ),
                                          ...page.layers
                                              .where((l) => l.visible)
                                              .map((layer) {
                                            final selected = !widget
                                                    .hideOverlaysForExport &&
                                                widget.showSelectionHandles &&
                                                !layer.isCanvasBackground &&
                                                layer.id ==
                                                    widget.selectedLayerId;

                                            final hitChild = Transform.rotate(
                                              angle: layer.rotation *
                                                  math.pi /
                                                  180.0,
                                              child: selected
                                                  ? IgnorePointer(
                                                      child: Container(
                                                        decoration:
                                                            BoxDecoration(
                                                          border: Border.all(
                                                            color: const Color(
                                                                0xFF111317),
                                                            width: (2.5 *
                                                                    invScale)
                                                                .clamp(
                                                                    2.0, 20.0),
                                                          ),
                                                          boxShadow: [
                                                            BoxShadow(
                                                              color: Colors
                                                                  .white
                                                                  .withOpacity(
                                                                      0.55),
                                                              blurRadius: 0,
                                                              spreadRadius: (1.0 *
                                                                      invScale)
                                                                  .clamp(
                                                                      0.8, 4.0),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    )
                                                  : const SizedBox.expand(),
                                            );

                                            return Positioned(
                                              left: layer.x,
                                              top: layer.y,
                                              width: layer.width,
                                              height: layer.height,
                                              child: layer.isCanvasBackground
                                                  ? IgnorePointer(
                                                      ignoring: true,
                                                      child: hitChild)
                                                  : GestureDetector(
                                                      behavior: HitTestBehavior
                                                          .opaque,
                                                      onTap: () {
                                                        if (_blockLayerInteraction)
                                                          return;
                                                        widget.onSelectLayer(
                                                            layer.id);
                                                      },
                                                      onPanStart: (d) {
                                                        if (_blockLayerInteraction)
                                                          return;
                                                        _capturePreDrag(layer);
                                                        _panStartCanvas =
                                                            _globalToCanvas(d
                                                                .globalPosition);
                                                        widget.onSelectLayer(
                                                            layer.id);
                                                        if (!layer.locked)
                                                          widget
                                                              .onInteractionStart
                                                              ?.call();
                                                      },
                                                      onPanUpdate: layer.locked
                                                          ? null
                                                          : (d) {
                                                              if (_blockLayerInteraction)
                                                                return;
                                                              final curCanvas =
                                                                  _globalToCanvas(
                                                                      d.globalPosition);
                                                              final totalDelta =
                                                                  curCanvas -
                                                                      _panStartCanvas;
                                                              const minOverlap =
                                                                  24.0;
                                                              final minX = -(layer
                                                                      .width -
                                                                  minOverlap);
                                                              final maxX = page
                                                                      .width -
                                                                  minOverlap;
                                                              final minY = -(layer
                                                                      .height -
                                                                  minOverlap);
                                                              final maxY = page
                                                                      .height -
                                                                  minOverlap;
                                                              var nextX = (_preDragX +
                                                                      totalDelta
                                                                          .dx)
                                                                  .clamp(minX,
                                                                      maxX)
                                                                  .toDouble();
                                                              var nextY = (_preDragY +
                                                                      totalDelta
                                                                          .dy)
                                                                  .clamp(minY,
                                                                      maxY)
                                                                  .toDouble();
                                                              final cx = nextX +
                                                                  layer.width /
                                                                      2;
                                                              final cy = nextY +
                                                                  layer.height /
                                                                      2;
                                                              const snapTol =
                                                                  10.0;
                                                              final hitX = (cx -
                                                                          page.width /
                                                                              2)
                                                                      .abs() <=
                                                                  snapTol;
                                                              final hitY = (cy -
                                                                          page.height /
                                                                              2)
                                                                      .abs() <=
                                                                  snapTol;
                                                              if (hitX)
                                                                nextX = (page.width /
                                                                            2 -
                                                                        layer.width /
                                                                            2)
                                                                    .clamp(minX,
                                                                        maxX)
                                                                    .toDouble();
                                                              if (hitY)
                                                                nextY = (page.height /
                                                                            2 -
                                                                        layer.height /
                                                                            2)
                                                                    .clamp(minY,
                                                                        maxY)
                                                                    .toDouble();
                                                              setState(() {
                                                                layer.x = nextX;
                                                                layer.y = nextY;
                                                                _snapX = hitX;
                                                                _snapY = hitY;
                                                              });
                                                            },
                                                      onPanEnd: (_) {
                                                        if (_snapX || _snapY) {
                                                          setState(() {
                                                            _snapX = false;
                                                            _snapY = false;
                                                          });
                                                        }
                                                        widget.onUpdateLayer(
                                                            layer);
                                                      },
                                                      onPanCancel: () {
                                                        if (_snapX || _snapY) {
                                                          setState(() {
                                                            _snapX = false;
                                                            _snapY = false;
                                                          });
                                                        }
                                                        widget.onUpdateLayer(
                                                            layer);
                                                      },
                                                      child: hitChild,
                                                    ),
                                            );
                                          }),
                                          if (widget.showGuides &&
                                              !widget.hideOverlaysForExport)
                                            Positioned.fill(
                                              child: IgnorePointer(
                                                child: CustomPaint(
                                                  painter: _MarginGuidesPainter(
                                                      invScale: invScale),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (_snapX && !widget.hideOverlaysForExport)
                                    Positioned(
                                      left: page.width / 2 - (1.0 * invScale),
                                      top: 0,
                                      bottom: 0,
                                      width: 2.0 * invScale,
                                      child: IgnorePointer(
                                        child: Container(
                                            color: const Color(0xFFF59E0B)
                                                .withOpacity(0.85)),
                                      ),
                                    ),
                                  if (_snapY && !widget.hideOverlaysForExport)
                                    Positioned(
                                      top: page.height / 2 - (1.0 * invScale),
                                      left: 0,
                                      right: 0,
                                      height: 2.0 * invScale,
                                      child: IgnorePointer(
                                        child: Container(
                                            color: const Color(0xFFF59E0B)
                                                .withOpacity(0.85)),
                                      ),
                                    ),
                                  if (!widget.hideOverlaysForExport &&
                                      selectedLayer != null &&
                                      !selectedLayer.locked)
                                    _buildSelectionHandlesOverlay(
                                        selectedLayer, invScale),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// L2: the artboard CustomPaint. `willChange` follows the live
  /// preview state: a canvas drag/pinch flips it via the canvas state's
  /// own rebuilds, and a studio slider drag flips it via [previewQuality]
  /// (which changes without a widget rebuild, so it gets its own
  /// listener here). The painter repaints through the studio's tick
  /// notifier, not through rebuilds.
  Widget _buildArtboardPaint({
    required DocumentPage page,
    required Map<String, ui.Image> layerImages,
    required int fingerprint,
    required bool previewQuality,
  }) {
    Widget paint(bool preview) => CustomPaint(
          // Mostly static canvas — hint the rasterizer to cache it;
          // only an active drag/pinch/slider move is "changing".
          isComplex: true,
          willChange: preview,
          painter: _ArtboardPainter(
            page: page,
            layerImages: layerImages,
            forceTransparentBackground: widget.forceTransparentBackground,
            layersVersion: fingerprint,
            previewQuality: preview,
            textCache: _textCache,
            staticPicture: _staticPicture,
            staticPictureVersion: _staticPictureVersion,
            repaint: widget.repaintListenable,
          ),
        );
    final studioPreview = widget.previewQuality;
    if (studioPreview == null) return paint(previewQuality);
    return ValueListenableBuilder<bool>(
      valueListenable: studioPreview,
      builder: (context, studioValue, _) => paint(
        studioValue || _isPinching || _activePointers.isNotEmpty,
      ),
    );
  }

  Widget _buildSelectionHandlesOverlay(DesignLayer layer, double invScale) {
    final page = widget.page;
    final badgeSize = (28.0 * invScale).clamp(24.0, 200.0);
    final hitSize = (46.0 * invScale).clamp(40.0, 280.0);
    final iconSize = (15.0 * invScale).clamp(13.0, 110.0);
    final ringWidth = (2.2 * invScale).clamp(1.8, 12.0);
    final pad = hitSize * 0.5;

    final minVis = math.max(16.0, 16.0 * invScale);
    final isUnrotated = layer.rotation.abs() < 0.5;
    final visLeft = isUnrotated
        ? layer.x.clamp(0.0, math.max(0.0, page.width - minVis)).toDouble()
        : layer.x
            .clamp(-page.width * 0.35, math.max(0.0, page.width - minVis))
            .toDouble();
    final visTop = isUnrotated
        ? layer.y.clamp(0.0, math.max(0.0, page.height - minVis)).toDouble()
        : layer.y
            .clamp(-page.height * 0.35, math.max(0.0, page.height - minVis))
            .toDouble();
    final visRight = isUnrotated
        ? (layer.x + layer.width).clamp(visLeft + minVis, page.width).toDouble()
        : (layer.x + layer.width)
            .clamp(visLeft + minVis, page.width * 1.35)
            .toDouble();
    final visBottom = isUnrotated
        ? (layer.y + layer.height)
            .clamp(visTop + minVis, page.height)
            .toDouble()
        : (layer.y + layer.height)
            .clamp(visTop + minVis, page.height * 1.35)
            .toDouble();
    final visW = math.max(minVis, visRight - visLeft);
    final visH = math.max(minVis, visBottom - visTop);

    return Positioned(
      left: visLeft - pad,
      top: visTop - pad,
      width: visW + pad * 2,
      height: visH + pad * 2,
      child: Transform.rotate(
        angle: layer.rotation * math.pi / 180.0,
        alignment: Alignment.center,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // 1. TOP-RIGHT: Big Rotate Handle (Text, Image & Shape)
            Align(
              alignment: Alignment.topRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) {
                  if (_blockLayerInteraction) return;
                  _capturePreDrag(layer);
                  widget.onInteractionStart?.call();
                  _rotateCenterGlobal = _layerCenterGlobal(layer);
                  _rotateStartAngle = math.atan2(
                    d.globalPosition.dy - _rotateCenterGlobal.dy,
                    d.globalPosition.dx - _rotateCenterGlobal.dx,
                  );
                  _rotateStartDeg = layer.rotation;
                },
                onPanUpdate: (d) {
                  if (_blockLayerInteraction) return;
                  final curAngle = math.atan2(
                    d.globalPosition.dy - _rotateCenterGlobal.dy,
                    d.globalPosition.dx - _rotateCenterGlobal.dx,
                  );
                  var deg = _rotateStartDeg +
                      (curAngle - _rotateStartAngle) * 180.0 / math.pi;
                  while (deg > 180.0) {
                    deg -= 360.0;
                  }
                  while (deg < -180.0) {
                    deg += 360.0;
                  }
                  final nearest90 = (deg / 90.0).round() * 90.0;
                  if ((deg - nearest90).abs() <= 3.0) {
                    deg = nearest90;
                  }
                  setState(() => layer.rotation = deg);
                },
                onPanEnd: (_) => widget.onUpdateLayer(layer),
                onPanCancel: () => widget.onUpdateLayer(layer),
                child: SizedBox(
                  width: hitSize,
                  height: hitSize,
                  child: Center(
                    child: Container(
                      width: badgeSize,
                      height: badgeSize,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0EA5E9),
                        shape: BoxShape.circle,
                        border:
                            Border.all(color: Colors.white, width: ringWidth),
                        boxShadow: [
                          BoxShadow(
                            blurRadius: 6.0 * invScale,
                            offset: Offset(0, 2.0 * invScale),
                            color: Colors.black38,
                          ),
                        ],
                      ),
                      child: Icon(Icons.rotate_right_rounded,
                          size: iconSize, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),

            // 2. BOTTOM-LEFT: Big Text Box Resize Handle (adjust W & H without scaling font size)
            if (layer.type == LayerType.text)
              Align(
                alignment: Alignment.bottomLeft,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) {
                    if (_blockLayerInteraction) return;
                    _capturePreDrag(layer);
                    _panStartCanvas = _globalToCanvas(d.globalPosition);
                    widget.onInteractionStart?.call();
                  },
                  onPanUpdate: (d) {
                    if (_blockLayerInteraction) return;
                    final total =
                        _globalToCanvas(d.globalPosition) - _panStartCanvas;
                    final rad = _preDragRot * math.pi / 180.0;
                    final localDx =
                        total.dx * math.cos(-rad) - total.dy * math.sin(-rad);
                    final localDy =
                        total.dx * math.sin(-rad) + total.dy * math.cos(-rad);

                    final nextW = (_preDragW - localDx)
                        .clamp(60.0, page.width * 2.5)
                        .toDouble();
                    final nextH = (_preDragH + localDy)
                        .clamp(40.0, page.height * 2.5)
                        .toDouble();
                    final shiftLeft = _preDragW - nextW;
                    const minOverlap = 24.0;
                    setState(() {
                      layer.x = (_preDragX + shiftLeft * math.cos(rad))
                          .clamp(-(nextW - minOverlap), page.width - minOverlap)
                          .toDouble();
                      layer.y = (_preDragY + shiftLeft * math.sin(rad))
                          .clamp(
                              -(nextH - minOverlap), page.height - minOverlap)
                          .toDouble();
                      layer.width = nextW;
                      layer.height = nextH;
                    });
                  },
                  onPanEnd: (_) => widget.onUpdateLayer(layer),
                  onPanCancel: () => widget.onUpdateLayer(layer),
                  child: SizedBox(
                    width: hitSize,
                    height: hitSize,
                    child: Center(
                      child: Container(
                        width: badgeSize,
                        height: badgeSize,
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981),
                          shape: BoxShape.circle,
                          border:
                              Border.all(color: Colors.white, width: ringWidth),
                          boxShadow: [
                            BoxShadow(
                              blurRadius: 6.0 * invScale,
                              offset: Offset(0, 2.0 * invScale),
                              color: Colors.black38,
                            ),
                          ],
                        ),
                        child: Icon(Icons.aspect_ratio_rounded,
                            size: iconSize * 0.92, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),

            // 3. BOTTOM-RIGHT: Big Proportional Scale Size (+/-) Handle
            Align(
              alignment: Alignment.bottomRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) {
                  if (_blockLayerInteraction) return;
                  _capturePreDrag(layer);
                  _panStartCanvas = _globalToCanvas(d.globalPosition);
                  widget.onInteractionStart?.call();
                },
                onPanUpdate: (d) {
                  if (_blockLayerInteraction) return;
                  final total =
                      _globalToCanvas(d.globalPosition) - _panStartCanvas;
                  final rad = -_preDragRot * math.pi / 180.0;
                  final dx =
                      total.dx * math.cos(rad) - total.dy * math.sin(rad);
                  final dy =
                      total.dx * math.sin(rad) + total.dy * math.cos(rad);

                  final availW = page.width * 3.0;
                  final availH = page.height * 3.0;
                  setState(() {
                    if (layer.type == LayerType.image && layer.aspectLocked) {
                      final ratio = _preDragW / math.max(1.0, _preDragH);
                      final delta =
                          dx.abs() >= (dy * ratio).abs() ? dx : dy * ratio;
                      final maxW = math.min(availW, availH * ratio);
                      final nextW = (_preDragW + delta)
                          .clamp(20.0, math.max(20.0, maxW))
                          .toDouble();
                      final nextH = (nextW / ratio)
                          .clamp(20.0, math.max(20.0, availH))
                          .toDouble();
                      layer.width = nextW;
                      layer.height = nextH;
                    } else if (layer.type == LayerType.text) {
                      final ratio = _preDragW / math.max(1.0, _preDragH);
                      final delta =
                          dx.abs() >= (dy * ratio).abs() ? dx : dy * ratio;
                      final prevW = math.max(1.0, _preDragW);
                      final maxW = math.min(availW, availH * ratio);
                      final nextW = (_preDragW + delta)
                          .clamp(40.0, math.max(40.0, maxW))
                          .toDouble();
                      final nextH = (nextW / ratio)
                          .clamp(24.0, math.max(24.0, availH))
                          .toDouble();
                      layer.fontSize = (_preDragFontSize * (nextW / prevW))
                          .clamp(8.0, 600.0)
                          .toDouble();
                      layer.width = nextW;
                      layer.height = nextH;
                    } else {
                      layer.width =
                          (_preDragW + dx).clamp(20.0, availW).toDouble();
                      layer.height =
                          (_preDragH + dy).clamp(20.0, availH).toDouble();
                    }
                  });
                },
                onPanEnd: (_) => widget.onUpdateLayer(layer),
                onPanCancel: () => widget.onUpdateLayer(layer),
                child: SizedBox(
                  width: hitSize,
                  height: hitSize,
                  child: Center(
                    child: Container(
                      width: badgeSize,
                      height: badgeSize,
                      decoration: BoxDecoration(
                        color: const Color(0xFF111317),
                        shape: BoxShape.circle,
                        border:
                            Border.all(color: Colors.white, width: ringWidth),
                        boxShadow: [
                          BoxShadow(
                            blurRadius: 6.0 * invScale,
                            offset: Offset(0, 2.0 * invScale),
                            color: Colors.black38,
                          ),
                        ],
                      ),
                      child: Icon(Icons.open_in_full_rounded,
                          size: iconSize * 0.92, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Unified single-Picture artboard painter.
/// Paints page background and all layers sequentially into the same Canvas pass
/// so every BlendMode (Multiply, Screen, Overlay, Soft Light, etc.) and Opacity (0..100%)
/// blends reliably across Images (with Filters/Blur/Glow/Rounded/Flip), Text, and Shapes
/// on both Impeller and Skia as well as PNG/PDF exports.
///
/// L2: the painter never allocates a Paint/Path inside paint() (all paints
/// are fields, reset before each use), TextPainter layout is cached in
/// [textCache] (layout is the expensive part; paint is cheap), and when
/// [staticPicture] holds a pre-composed Picture of this exact layer state
/// paint() is a single drawPicture. [previewQuality] renders effects at
/// preview quality (blur stack skipped) during a drag/slider move; the
/// full stack is re-applied when the interaction ends.
class _ArtboardPainter extends CustomPainter {
  final DocumentPage page;
  final Map<String, ui.Image> layerImages;
  final bool forceTransparentBackground;

  /// Fingerprint of everything paint() reads (see
  /// _LayerCanvasState._artboardFingerprint). What shouldRepaint
  /// compares — layers are mutated in place, so identity is useless.
  final int layersVersion;

  /// True while a drag/slider move is in progress: skip the blur stack.
  final bool previewQuality;

  /// TextPainter layout cache owned by the canvas state. Null on the
  /// export path (single paint, nothing to reuse).
  final _TextPainterCache? textCache;

  /// Pre-composed Picture of the whole artboard at [layersVersion],
  /// recorded by the canvas state while idle. Null on the export path.
  final ui.Picture? staticPicture;
  final int staticPictureVersion;

  // Reused paints — set every field before each use; never allocate in
  // paint(). (Fresh Paint() defaults to opaque black, so the colour is
  // reset to black wherever the original code used a fresh Paint.)
  final Paint _bgPaint = Paint();
  final Paint _blendPaint = Paint();
  final Paint _alphaPaint = Paint();
  final Paint _gradeLayerPaint = Paint();
  final Paint _imagePaint = Paint()..filterQuality = FilterQuality.medium;
  final Paint _plainLayerPaint = Paint();
  final Paint _blurLayerPaint = Paint();
  final Paint _tintedBlurPaint = Paint();
  final Paint _maskPaint = Paint();
  final Paint _rosyPaint = Paint();
  final Paint _textBgPaint = Paint();
  final Path _shapePath = Path();
  final Paint _shapeFillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _shapeStrokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round;

  // Soft-glow "plus" filter: white at 24% opacity (0.24 * 255 = 61).
  // A const, so the blur pass does not allocate a ColorFilter per frame.
  static const ColorFilter _softGlowPlusFilter =
      ColorFilter.mode(Color(0x3DFFFFFF), ui.BlendMode.plus);

  _ArtboardPainter({
    required this.page,
    required this.layerImages,
    required this.forceTransparentBackground,
    this.layersVersion = 0,
    this.previewQuality = false,
    this.textCache,
    this.staticPicture,
    this.staticPictureVersion = -1,
    super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // L2 fast path: the pre-composed Picture of this exact layer state
    // (background + all layers). A single drawPicture replaces the
    // whole live paint.
    if (staticPicture != null &&
        staticPictureVersion == layersVersion &&
        !previewQuality) {
      canvas.drawPicture(staticPicture!);
      return;
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    if (!forceTransparentBackground && page.backgroundColor.alpha > 0) {
      if (page.hasBackgroundGradient) {
        // Gradient background (AI Chat changeBackground, audit F6):
        // a LinearGradient over the page rect. The paint colour is
        // white so it does not modulate the gradient stops.
        final begin = switch (page.backgroundGradientDirection) {
          'horizontal' => Alignment.centerLeft,
          'diagonal' => Alignment.topLeft,
          _ => Alignment.topCenter,
        };
        final end = switch (page.backgroundGradientDirection) {
          'horizontal' => Alignment.centerRight,
          'diagonal' => Alignment.bottomRight,
          _ => Alignment.bottomCenter,
        };
        _bgPaint
          ..color = const Color(0xFFFFFFFF)
          ..shader = LinearGradient(
            colors: page.backgroundGradientColors,
            begin: begin,
            end: end,
          ).createShader(Offset.zero & size);
      } else {
        _bgPaint
          ..shader = null
          ..color = page.backgroundColor;
      }
      canvas.drawRect(Offset.zero & size, _bgPaint);
    }

    for (final layer in page.layers) {
      if (!layer.visible) continue;
      final layerOpacity = layer.opacity.clamp(0.0, 1.0);
      if (layerOpacity <= 0.001) continue;

      final needsBlend = layer.blendMode != BlendMode.srcOver;
      final needsAlpha = layerOpacity < 0.999;

      TextPainter? preparedTextPainter;
      TextPainter? preparedStrokePainter;
      double textPadX = 0.0;
      double textPadY = 0.0;
      Rect localBounds;

      if (layer.type == LayerType.text) {
        final hasBg = layer.textBgColor.alpha > 0;
        textPadX = hasBg ? 14.0 : 0.0;
        textPadY = hasBg ? 8.0 : 0.0;
        final innerW = math.max(1.0, layer.width - textPadX * 2);
        final hasStroke =
            layer.textStrokeWidth > 0.05 && layer.textStrokeColor.alpha > 0;

        // L2: layout() (shaping + measuring, incl. expensive Nastaliq
        // shaping) runs once per unique text/style/width, not once per
        // frame. The cache key covers every field _buildTextPainter
        // reads; a miss rebuilds and re-layouts.
        final cache = textCache;
        if (cache != null) {
          preparedTextPainter = cache.getOrBuild(
            _textPainterKey(layer, innerW,
                isStrokePass: false, includeShadow: !hasStroke),
            () => _buildTextPainter(
              layer,
              innerW,
              isStrokePass: false,
              includeShadow: !hasStroke,
            ),
          );
          if (hasStroke) {
            preparedStrokePainter = cache.getOrBuild(
              _textPainterKey(layer, innerW,
                  isStrokePass: true, includeShadow: true),
              () => _buildTextPainter(
                layer,
                innerW,
                isStrokePass: true,
                includeShadow: true,
              ),
            );
          }
        } else {
          preparedTextPainter = _buildTextPainter(
            layer,
            innerW,
            isStrokePass: false,
            includeShadow: !hasStroke,
          );
          if (hasStroke) {
            preparedStrokePainter = _buildTextPainter(
              layer,
              innerW,
              isStrokePass: true,
              includeShadow: true,
            );
          }
        }

        final effectPad = 16.0 +
            layer.textStrokeWidth +
            layer.textShadowBlur * 2.0 +
            math.max(
                layer.textShadowOffsetX.abs(), layer.textShadowOffsetY.abs());
        final maxH =
            math.max(layer.height, preparedTextPainter.height + textPadY * 2);
        localBounds = Rect.fromLTWH(
          -layer.width / 2 - effectPad,
          -layer.height / 2 - effectPad,
          layer.width + effectPad * 2,
          maxH + effectPad * 2,
        );
      } else if (layer.type == LayerType.shape) {
        final strokePad = math.max(4.0, layer.shapeStrokeWidth / 2 + 4.0);
        localBounds = Rect.fromLTWH(
          -layer.width / 2 - strokePad,
          -layer.height / 2 - strokePad,
          layer.width + strokePad * 2,
          layer.height + strokePad * 2,
        );
      } else {
        localBounds = Rect.fromLTWH(
          -layer.width / 2 - 2.0,
          -layer.height / 2 - 2.0,
          layer.width + 4.0,
          layer.height + 4.0,
        );
      }

      canvas.save();
      canvas.translate(
          layer.x + layer.width / 2.0, layer.y + layer.height / 2.0);
      if (layer.rotation.abs() > 0.0001) {
        canvas.rotate(layer.rotation * math.pi / 180.0);
      }

      if (needsBlend) {
        // Kept (not killed): a non-srcOver blend mode only composites
        // correctly inside its own layer. It is conditional, and the
        // pre-composed Picture + versioned shouldRepaint mean it no
        // longer runs on frames where nothing changed.
        _blendPaint.color = const Color(0xFF000000);
        _blendPaint.colorFilter = null;
        _blendPaint.imageFilter = null;
        _blendPaint.blendMode = layer.blendMode;
        canvas.saveLayer(localBounds, _blendPaint);
      }
      if (needsAlpha) {
        final alpha = (layerOpacity * 255).round().clamp(0, 255);
        _alphaPaint.color = Color.fromARGB(alpha, 255, 255, 255);
        _alphaPaint.colorFilter = null;
        _alphaPaint.imageFilter = null;
        _alphaPaint.blendMode = BlendMode.srcOver;
        canvas.saveLayer(localBounds, _alphaPaint);
      }

      if (layer.type == LayerType.image) {
        _paintImageLayer(canvas, layer, layerImages[layer.id]);
      } else if (layer.type == LayerType.text) {
        _paintTextLayer(
          canvas,
          layer,
          preparedTextPainter!,
          preparedStrokePainter,
          textPadX,
          textPadY,
        );
      } else {
        _paintShapeLayer(canvas, layer);
      }

      if (needsAlpha) {
        canvas.restore();
      }
      if (needsBlend) {
        canvas.restore();
      }
      canvas.restore();
    }

    canvas.restore();
  }

  void _paintImageLayer(Canvas canvas, DesignLayer layer, ui.Image? uiImg) {
    final rect = Rect.fromLTWH(
        -layer.width / 2.0, -layer.height / 2.0, layer.width, layer.height);
    canvas.save();
    if (layer.borderRadius > 0) {
      canvas.clipRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(layer.borderRadius)));
    } else {
      canvas.clipRect(rect);
    }

    if (uiImg == null) {
      canvas.drawRect(rect, Paint()..color = const Color(0xFF262B35));
      canvas.restore();
      return;
    }

    if (layer.flipX || layer.flipY) {
      canvas.scale(layer.flipX ? -1.0 : 1.0, layer.flipY ? -1.0 : 1.0);
    }

    final fit = layer.aspectLocked ? layer.objectFit : BoxFit.fill;
    final imgW = math.max(1.0, uiImg.width.toDouble());
    final imgH = math.max(1.0, uiImg.height.toDouble());
    final fitted =
        applyBoxFit(fit, Size(imgW, imgH), Size(layer.width, layer.height));
    final srcRect = Alignment.center
        .inscribe(fitted.source, Rect.fromLTWH(0, 0, imgW, imgH));
    final dstRect = Alignment.center.inscribe(fitted.destination, rect);

    final f = layer.filters;
    // Raw guilloche bytes already carry their grade baked in — but only
    // when they are actually the displayed source. If an AI output
    // (background-removed / enhanced) wins the decode priority above, the
    // live colour grade still applies to it.
    final useRawGuilloche = f.guilloche &&
        layer.processedGuillocheBytes != null &&
        layer.backgroundRemovedPath == null &&
        layer.enhancedPath == null;
    final hasColorGrade = !useRawGuilloche &&
        ((f.brightness - 1.0).abs() >= 0.005 ||
            (f.contrast - 1.0).abs() >= 0.005 ||
            (f.saturate - 1.0).abs() >= 0.005 ||
            f.sepia >= 0.005 ||
            f.grayscale >= 0.005 ||
            f.blackAndWhite);
    final ColorFilter? gradeFilter =
        hasColorGrade ? buildLayerColorFilter(f) : null;

    void drawGraded({ColorFilter? extraFilter}) {
      if (extraFilter != null && gradeFilter != null) {
        _gradeLayerPaint.color = const Color(0xFF000000);
        _gradeLayerPaint.imageFilter = null;
        _gradeLayerPaint.blendMode = BlendMode.srcOver;
        _gradeLayerPaint.colorFilter = extraFilter;
        canvas.saveLayer(rect, _gradeLayerPaint);
        _imagePaint.colorFilter = gradeFilter;
        canvas.drawImageRect(uiImg, srcRect, dstRect, _imagePaint);
        canvas.restore();
        return;
      }
      _imagePaint.colorFilter = extraFilter ?? gradeFilter;
      canvas.drawImageRect(uiImg, srcRect, dstRect, _imagePaint);
    }

    // 1. Sharp graded base image
    drawGraded();

    if (!useRawGuilloche) {
      final pBlur = f.guilloche ? 0.0 : f.portraitBlur.clamp(0.0, 100.0);
      final skinSmooth = f.guilloche ? 0.0 : f.skinSmooth.clamp(0.0, 100.0);
      final softGlow = f.guilloche ? 0.0 : f.softGlow.clamp(0.0, 100.0);
      final rosyTint = f.guilloche ? 0.0 : f.rosyTint.clamp(0.0, 100.0);

      // L2 preview quality: during a drag/slider move the blur stack
      // (up to 4 saveLayers + blurs per image per frame) is skipped and
      // only the sharp base image paints. The full stack comes back on
      // the next idle paint (see the pre-composed Picture).
      final skipBlurStack = previewQuality;

      // 2. Portrait Blur V3 (peripheral bokeh with sharp center cutout)
      if (!skipBlurStack && pBlur > 0.5) {
        _plainLayerPaint.color = const Color(0xFF000000);
        _plainLayerPaint.colorFilter = null;
        _plainLayerPaint.imageFilter = null;
        _plainLayerPaint.blendMode = BlendMode.srcOver;
        canvas.saveLayer(rect, _plainLayerPaint);
        _blurLayerPaint.color = const Color(0xFF000000);
        _blurLayerPaint.colorFilter = null;
        _blurLayerPaint.blendMode = BlendMode.srcOver;
        _blurLayerPaint.imageFilter = ui.ImageFilter.blur(
          sigmaX: (pBlur / 100.0) * 12.0,
          sigmaY: (pBlur / 100.0) * 12.0,
          tileMode: TileMode.clamp,
        );
        canvas.saveLayer(rect, _blurLayerPaint);
        drawGraded();
        canvas.restore();

        final maskShader = RadialGradient(
          center: const Alignment(0.0, -0.16),
          radius: 0.72,
          colors: [
            Colors.black,
            Colors.black.withOpacity(0.86),
            Colors.transparent,
          ],
          stops: const [0.0, 0.44, 0.94],
        ).createShader(rect);
        _maskPaint.color = const Color(0xFF000000);
        _maskPaint.colorFilter = null;
        _maskPaint.imageFilter = null;
        _maskPaint.blendMode = ui.BlendMode.dstOut;
        _maskPaint.shader = maskShader;
        canvas.drawRect(rect, _maskPaint);
        _maskPaint.shader = null;
        canvas.restore();
      }

      // 3. Skin & Freckle Clarity Smoothing
      if (!skipBlurStack && skinSmooth > 0.5) {
        final alpha = ((skinSmooth / 100.0) * 0.36 * 255).round().clamp(0, 255);
        _tintedBlurPaint.color = Color.fromARGB(alpha, 255, 255, 255);
        _tintedBlurPaint.colorFilter = null;
        _tintedBlurPaint.blendMode = BlendMode.srcOver;
        _tintedBlurPaint.imageFilter = ui.ImageFilter.blur(
          sigmaX: (skinSmooth / 100.0) * 3.8,
          sigmaY: (skinSmooth / 100.0) * 3.8,
          tileMode: TileMode.clamp,
        );
        canvas.saveLayer(rect, _tintedBlurPaint);
        drawGraded();
        canvas.restore();
      }

      // 4. Radiant Soft Glow Bloom
      if (!skipBlurStack && softGlow > 0.5) {
        final alpha = ((softGlow / 100.0) * 0.32 * 255).round().clamp(0, 255);
        _tintedBlurPaint.color = Color.fromARGB(alpha, 255, 255, 255);
        _tintedBlurPaint.colorFilter = null;
        _tintedBlurPaint.blendMode = BlendMode.srcOver;
        _tintedBlurPaint.imageFilter = ui.ImageFilter.blur(
          sigmaX: 3.0 + (softGlow / 100.0) * 9.0,
          sigmaY: 3.0 + (softGlow / 100.0) * 9.0,
          tileMode: TileMode.clamp,
        );
        canvas.saveLayer(rect, _tintedBlurPaint);
        drawGraded(extraFilter: _softGlowPlusFilter);
        canvas.restore();
      }

      // 5. PinkHaze / Rosy Silk Veil
      if (rosyTint > 0.5) {
        _rosyPaint.color = const Color(0xFF000000);
        _rosyPaint.colorFilter = null;
        _rosyPaint.imageFilter = null;
        _rosyPaint.blendMode = BlendMode.srcOver;
        _rosyPaint.shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFFFFB6CE).withOpacity((rosyTint / 100.0) * 0.24),
            const Color(0xFFFCA5C0).withOpacity((rosyTint / 100.0) * 0.18),
            const Color(0xFFFED7AA).withOpacity((rosyTint / 100.0) * 0.16),
          ],
        ).createShader(rect);
        canvas.drawRect(rect, _rosyPaint);
        _rosyPaint.shader = RadialGradient(
          center: const Alignment(0.0, -0.10),
          radius: 0.65,
          colors: [
            const Color(0xFFF47298).withOpacity((rosyTint / 100.0) * 0.14),
            Colors.transparent,
          ],
        ).createShader(rect);
        canvas.drawRect(rect, _rosyPaint);
        _rosyPaint.shader = null;
      }
    }

    canvas.restore();
  }

  TextPainter _buildTextPainter(
    DesignLayer layer,
    double innerW, {
    required bool isStrokePass,
    required bool includeShadow,
  }) {
    final weightIndex = ((layer.fontWeight / 100).round() - 1).clamp(0, 8);
    final effectiveAlign =
        layer.textAlign ?? (layer.isRtl ? TextAlign.right : TextAlign.left);
    final hasShadow = includeShadow &&
        (layer.textShadowBlur > 0.05 ||
            layer.textShadowOffsetX.abs() > 0.1 ||
            layer.textShadowOffsetY.abs() > 0.1) &&
        layer.textShadowColor.alpha > 0;
    final shadows = hasShadow
        ? [
            Shadow(
              color: layer.textShadowColor,
              blurRadius: layer.textShadowBlur.clamp(0.0, 48.0),
              offset: Offset(layer.textShadowOffsetX, layer.textShadowOffsetY),
            ),
          ]
        : null;
    final strokePaint = isStrokePass
        ? (Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer.textStrokeWidth
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = layer.textStrokeColor)
        : null;
    return TextPainter(
      text: TextSpan(
        text: layer.text,
        style: TextStyle(
          fontFamily: layer.fontFamily,
          fontSize: layer.fontSize,
          fontWeight: FontWeight.values[weightIndex],
          fontVariations: [
            ui.FontVariation('wght', layer.fontWeight.toDouble())
          ],
          height: layer.lineHeight,
          letterSpacing:
              layer.letterSpacing.abs() < 0.01 ? null : layer.letterSpacing,
          color: isStrokePass ? null : layer.textColor,
          foreground: strokePaint,
          shadows: shadows,
        ),
      ),
      textDirection: layer.isRtl ? TextDirection.rtl : TextDirection.ltr,
      textAlign: effectiveAlign,
    )..layout(minWidth: innerW, maxWidth: innerW);
  }

  void _paintTextLayer(
    Canvas canvas,
    DesignLayer layer,
    TextPainter fillTp,
    TextPainter? strokeTp,
    double padX,
    double padY,
  ) {
    final left = -layer.width / 2.0;
    final top = -layer.height / 2.0;
    if (layer.textBgColor.alpha > 0) {
      final bgR = layer.borderRadius > 0 ? layer.borderRadius : 12.0;
      _textBgPaint.color = layer.textBgColor;
      _textBgPaint.colorFilter = null;
      _textBgPaint.imageFilter = null;
      _textBgPaint.blendMode = BlendMode.srcOver;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, layer.width, layer.height),
          Radius.circular(bgR),
        ),
        _textBgPaint,
      );
    }
    final offset = Offset(left + padX, top + padY);
    if (strokeTp != null) {
      strokeTp.paint(canvas, offset);
    }
    fillTp.paint(canvas, offset);
  }

  void _paintShapeLayer(Canvas canvas, DesignLayer layer) {
    canvas.save();
    canvas.translate(-layer.width / 2.0, -layer.height / 2.0);
    final w = math.max(2.0, layer.width);
    final h = math.max(2.0, layer.height);
    _buildShapePath(_shapePath, layer.shapeKind, w, h, layer.borderRadius);
    // Reused paint: a gradient run leaves a shader behind — clear it
    // up front, or a later solid shape would paint with the stale
    // gradient.
    _shapeFillPaint.shader = null;
    if (layer.hasShapeGradient) {
      // Round-3 pro posters (research §8 #1): gradient fill —
      // backgrounds, gold foil, glows and scrims are gradients, never
      // one flat colour. The shader is created against the layer's own
      // rect in local space (after the translate above), so it tracks
      // the shape, not the page.
      final Alignment begin;
      final Alignment end;
      if (layer.shapeGradientDirection == 'horizontal') {
        begin = Alignment.centerLeft;
        end = Alignment.centerRight;
      } else if (layer.shapeGradientDirection == 'diagonal') {
        begin = Alignment.topLeft;
        end = Alignment.bottomRight;
      } else {
        begin = Alignment.topCenter;
        end = Alignment.bottomCenter;
      }
      _shapeFillPaint.shader = LinearGradient(
        colors: layer.shapeGradientColors,
        begin: begin,
        end: end,
      ).createShader(Rect.fromLTWH(0, 0, w, h));
      // With a shader the paint colour is ignored; white keeps the
      // gradient stops exact.
      _shapeFillPaint.color = const Color(0xFFFFFFFF);
      _shapeFillPaint.colorFilter = null;
      _shapeFillPaint.imageFilter = null;
      _shapeFillPaint.blendMode = BlendMode.srcOver;
      canvas.drawPath(_shapePath, _shapeFillPaint);
    } else if (layer.textColor.alpha > 0) {
      _shapeFillPaint.color = layer.textColor;
      _shapeFillPaint.colorFilter = null;
      _shapeFillPaint.imageFilter = null;
      _shapeFillPaint.blendMode = BlendMode.srcOver;
      canvas.drawPath(_shapePath, _shapeFillPaint);
    }
    if (layer.shapeStrokeWidth > 0 && layer.shapeStrokeColor.alpha > 0) {
      _shapeStrokePaint.color = layer.shapeStrokeColor;
      _shapeStrokePaint.colorFilter = null;
      _shapeStrokePaint.imageFilter = null;
      _shapeStrokePaint.blendMode = BlendMode.srcOver;
      _shapeStrokePaint.strokeWidth = layer.shapeStrokeWidth;
      canvas.drawPath(_shapePath, _shapeStrokePaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ArtboardPainter oldDelegate) =>
      oldDelegate.layersVersion != layersVersion ||
      oldDelegate.previewQuality != previewQuality ||
      oldDelegate.forceTransparentBackground != forceTransparentBackground;
}

/// Builds the outline of a shape layer into [path] (reset first).
/// Same geometry as the old _ShapeLayerPainter, but reusing one Path
/// instead of allocating one per shape per frame.
void _buildShapePath(
    Path path, String shapeKind, double w, double h, double borderRadius) {
  path.reset();
  if (shapeKind == 'circle') {
    path.addOval(Rect.fromLTWH(0, 0, w, h));
  } else if (shapeKind == 'arrow') {
    final headW = math.min(w * 0.44, h * 0.85);
    final sx = w - headW;
    path
      ..moveTo(0, h * 0.28)
      ..lineTo(sx, h * 0.28)
      ..lineTo(sx, 0)
      ..lineTo(w, h / 2)
      ..lineTo(sx, h)
      ..lineTo(sx, h * 0.72)
      ..lineTo(0, h * 0.72)
      ..close();
  } else if (shapeKind == 'double_arrow') {
    final headW = math.min(w * 0.3, h * 0.65);
    final lx = headW;
    final rx = w - headW;
    path
      ..moveTo(0, h / 2)
      ..lineTo(lx, 0)
      ..lineTo(lx, h * 0.30)
      ..lineTo(rx, h * 0.30)
      ..lineTo(rx, 0)
      ..lineTo(w, h / 2)
      ..lineTo(rx, h)
      ..lineTo(rx, h * 0.70)
      ..lineTo(lx, h * 0.70)
      ..lineTo(lx, h)
      ..close();
  } else if (shapeKind == 'triangle') {
    path
      ..moveTo(w / 2, 0)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
  } else if (shapeKind == 'star') {
    final cx = w / 2;
    final cy = h / 2;
    final ox = w / 2;
    final oy = h / 2;
    final ix = ox * 0.42;
    final iy = oy * 0.42;
    for (int i = 0; i < 10; i++) {
      final a = -math.pi / 2 + (i * math.pi) / 5;
      final rx = i.isEven ? ox : ix;
      final ry = i.isEven ? oy : iy;
      final px = cx + math.cos(a) * rx;
      final py = cy + math.sin(a) * ry;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
    path.close();
  } else if (shapeKind == 'line') {
    final r =
        math.min(h / 2, math.max(4.0, borderRadius > 0 ? borderRadius : h / 2));
    path.addRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), Radius.circular(r)));
  } else if (shapeKind == 'rounded') {
    final r = math.max(24.0, borderRadius);
    path.addRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), Radius.circular(r)));
  } else {
    path.addRRect(RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, w, h), Radius.circular(borderRadius)));
  }
}

/// L2: cache key for a laid-out TextPainter — every field
/// [_ArtboardPainter._buildTextPainter] reads, plus the stroke pass,
/// the shadow flag and the layout width. Two entries that share a key
/// paint identically.
String _textPainterKey(
  DesignLayer layer,
  double innerW, {
  required bool isStrokePass,
  required bool includeShadow,
}) {
  return '${layer.id}|${isStrokePass ? 's' : 'f'}|'
      '${includeShadow ? 'h' : 'n'}|$innerW|${layer.text}|'
      '${layer.fontFamily}|${layer.fontSize}|${layer.fontWeight}|'
      '${layer.lineHeight}|${layer.textColor.value}|'
      '${layer.textAlign?.index}|${layer.isRtl}|'
      '${layer.textBgColor.value}|${layer.letterSpacing}|'
      '${layer.textStrokeColor.value}|${layer.textStrokeWidth}|'
      '${layer.textShadowColor.value}|${layer.textShadowBlur}|'
      '${layer.textShadowOffsetX}|${layer.textShadowOffsetY}';
}

/// L2: bounded cache of laid-out TextPainters. layout() (shaping +
/// measuring, including expensive Nastaliq shaping) is the expensive
/// part; paint() is cheap. A layer whose text/style/size did not change
/// reuses its painter across frames. Oldest entry is evicted past 64.
class _TextPainterCache {
  static const int _maxEntries = 64;
  final Map<String, TextPainter> _entries = {};

  TextPainter getOrBuild(String key, TextPainter Function() build) {
    final hit = _entries.remove(key);
    if (hit != null) {
      // Re-insert: marks it most-recently used.
      _entries[key] = hit;
      return hit;
    }
    final built = build();
    _entries[key] = built;
    while (_entries.length > _maxEntries) {
      final evicted = _entries.remove(_entries.keys.first);
      evicted?.dispose();
    }
    return built;
  }

  void dispose() {
    for (final tp in _entries.values) {
      tp.dispose();
    }
    _entries.clear();
  }
}

class _StudioStageDotGridPainter extends CustomPainter {
  final bool isDark;
  const _StudioStageDotGridPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = isDark
          ? const Color(0xFF94A3B8).withOpacity(0.12)
          : const Color(0xFF64748B).withOpacity(0.20);
    const step = 20.0;
    for (double y = step / 2; y < size.height; y += step) {
      for (double x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StudioStageDotGridPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

class _MarginGuidesPainter extends CustomPainter {
  final double invScale;
  const _MarginGuidesPainter({required this.invScale});

  @override
  void paint(Canvas canvas, Size size) {
    final margin = math.min(size.width, size.height) * 0.06;
    if (margin <= 2) return;
    final strokeW = (1.15 * invScale).clamp(0.75, 2.5);
    final paint = Paint()
      ..color = const Color(0xFF06B6D4).withOpacity(0.55)
      ..strokeWidth = strokeW
      ..style = PaintingStyle.stroke;

    final rect = Rect.fromLTWH(
      margin,
      margin,
      size.width - margin * 2,
      size.height - margin * 2,
    );

    final dash = 8.0 * invScale.clamp(0.5, 2.5);
    final gap = 6.0 * invScale.clamp(0.5, 2.5);
    _drawDashedLine(canvas, rect.topLeft, rect.topRight, paint, dash, gap);
    _drawDashedLine(canvas, rect.topRight, rect.bottomRight, paint, dash, gap);
    _drawDashedLine(
        canvas, rect.bottomRight, rect.bottomLeft, paint, dash, gap);
    _drawDashedLine(canvas, rect.bottomLeft, rect.topLeft, paint, dash, gap);

    final thirdsPaint = Paint()
      ..color = const Color(0xFF06B6D4).withOpacity(0.18)
      ..strokeWidth = (0.85 * invScale).clamp(0.5, 1.8)
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(size.width / 3, 0),
        Offset(size.width / 3, size.height), thirdsPaint);
    canvas.drawLine(Offset(size.width * 2 / 3, 0),
        Offset(size.width * 2 / 3, size.height), thirdsPaint);
    canvas.drawLine(Offset(0, size.height / 3),
        Offset(size.width, size.height / 3), thirdsPaint);
    canvas.drawLine(Offset(0, size.height * 2 / 3),
        Offset(size.width, size.height * 2 / 3), thirdsPaint);

    final crossPaint = Paint()
      ..color = const Color(0xFFF59E0B).withOpacity(0.55)
      ..strokeWidth = (1.1 * invScale).clamp(0.7, 2.2);
    final cx = size.width / 2;
    final cy = size.height / 2;
    final tick = 10.0 * invScale.clamp(0.6, 2.4);
    canvas.drawLine(Offset(cx - tick, cy), Offset(cx + tick, cy), crossPaint);
    canvas.drawLine(Offset(cx, cy - tick), Offset(cx, cy + tick), crossPaint);
  }

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint,
      double dash, double gap) {
    final delta = end - start;
    final dist = delta.distance;
    if (dist <= 0) return;
    final dir = delta / dist;
    double d = 0;
    while (d < dist) {
      final segEnd = math.min(dist, d + dash);
      canvas.drawLine(start + dir * d, start + dir * segEnd, paint);
      d += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _MarginGuidesPainter oldDelegate) =>
      oldDelegate.invScale != invScale;
}

/// The effective image source for a layer, in the same priority order as
/// [_LayerCanvasState._imageSourceKey]: AI background-removed file ->
/// enhanced file -> guilloche bytes -> white-removed bytes -> original file.
/// A file tier whose file is missing falls through to the next tier, so a
/// deleted `qalamix_images` file degrades to the original instead of a
/// blank layer. Exactly one of [filePath]/[bytes] is non-null when a source
/// exists.
({String? filePath, Uint8List? bytes}) _effectiveLayerImageSource(
  DesignLayer layer,
) {
  final bg = layer.backgroundRemovedPath;
  if (bg != null && bg.isNotEmpty && File(bg).existsSync()) {
    return (filePath: bg, bytes: null);
  }
  final enh = layer.enhancedPath;
  if (enh != null && enh.isNotEmpty && File(enh).existsSync()) {
    return (filePath: enh, bytes: null);
  }
  if (layer.filters.guilloche && layer.processedGuillocheBytes != null) {
    return (filePath: null, bytes: layer.processedGuillocheBytes);
  }
  if (layer.processedWhiteRemovedBytes != null) {
    return (filePath: null, bytes: layer.processedWhiteRemovedBytes);
  }
  if (layer.localImagePath != null && layer.localImagePath!.isNotEmpty) {
    return (filePath: layer.localImagePath, bytes: null);
  }
  return (filePath: null, bytes: null);
}

Future<Uint8List?> renderPageThumbnailBytes(
  DocumentPage page, {
  double maxSide = 180,
}) async {
  final decodedImages = <String, ui.Image>{};
  try {
    for (final layer in page.layers) {
      if (!layer.visible || layer.type != LayerType.image) continue;
      Uint8List? bytes;
      final src = _effectiveLayerImageSource(layer);
      if (src.bytes != null) {
        bytes = src.bytes;
      } else if (src.filePath != null) {
        final f = File(src.filePath!);
        if (await f.exists()) {
          bytes = await f.readAsBytes();
        }
      }
      if (bytes == null || bytes.isEmpty) continue;
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 260);
      final frame = await codec.getNextFrame();
      decodedImages[layer.id] = frame.image;
      codec.dispose();
    }

    final safeW = math.max(1.0, page.width);
    final safeH = math.max(1.0, page.height);
    final aspect = safeW / safeH;
    final double outW =
        aspect >= 1.0 ? maxSide : math.max(24.0, maxSide * aspect);
    final double outH =
        aspect >= 1.0 ? math.max(24.0, maxSide / aspect) : maxSide;
    final scale = outW / safeW;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, outW, outH));
    if (page.backgroundColor.alpha == 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, outW, outH),
        Paint()..color = const Color(0xFFFFFFFF),
      );
    }
    canvas.save();
    canvas.scale(scale, scale);
    _ArtboardPainter(
      page: page,
      layerImages: decodedImages,
      forceTransparentBackground: false,
    ).paint(canvas, Size(safeW, safeH));
    canvas.restore();

    final picture = recorder.endRecording();
    final imgOut = await picture.toImage(
      outW.round().clamp(1, 512),
      outH.round().clamp(1, 512),
    );
    final bd = await imgOut.toByteData(format: ui.ImageByteFormat.png);
    imgOut.dispose();
    picture.dispose();
    return bd?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    for (final im in decodedImages.values) {
      im.dispose();
    }
  }
}

/// L4: PNG encode worker — runs in an isolate via compute(). The main
/// isolate hands over raw RGBA bytes as a TransferableTypedData (no copy
/// for multi-MB buffers); the pure-Dart `image` package encodes the PNG.
/// Nothing from dart:ui crosses the isolate boundary.
class _PngEncodeRequest {
  const _PngEncodeRequest(this.data, this.width, this.height);
  final TransferableTypedData data;
  final int width;
  final int height;
}

Uint8List _encodePngIsolate(_PngEncodeRequest request) {
  final image = img.Image.fromBytes(
    width: request.width,
    height: request.height,
    bytes: request.data.materialize(),
    numChannels: 4,
  );
  return Uint8List.fromList(img.encodePng(image));
}

/// Renders [page] to PNG bytes.
///
/// L4 (hybrid export): the output size is worked out FIRST so every layer
/// image decodes at (at most) the size it is actually drawn at — never
/// full-res. The raster (PictureRecorder → toImage) is the only step that
/// must run on the main isolate; the PNG encode runs in an isolate via
/// compute() so a big export no longer blocks the UI.
Future<Uint8List?> renderPagePngBytes(
  DocumentPage page, {
  double pixelRatio = 1.0,
  bool forceTransparentBackground = false,
  int? maxLongestSide,
}) async {
  final safeW = math.max(1.0, page.width);
  final safeH = math.max(1.0, page.height);
  var targetW = safeW * pixelRatio;
  var targetH = safeH * pixelRatio;
  if (maxLongestSide != null && maxLongestSide > 0) {
    final longest = math.max(targetW, targetH);
    if (longest > maxLongestSide) {
      final factor = maxLongestSide / longest;
      targetW *= factor;
      targetH *= factor;
    }
  }
  final int outW = math.max(1, targetW.round());
  final int outH = math.max(1, targetH.round());
  final scaleX = outW / safeW;
  final scaleY = outH / safeH;

  final uniqueImages = <ui.Image>[];
  final pathCache = <String, ui.Image>{};
  final decodedImages = <String, ui.Image>{};
  try {
    for (final layer in page.layers) {
      if (!layer.visible || layer.type != LayerType.image) continue;
      // Decode at the layer's drawn pixel size (clamped to the output).
      // A 48 MP source drawn at 1080 px decodes at ~1080 px, not 8000.
      final drawW = (layer.width * scaleX).ceil().clamp(1, outW);
      final drawH = (layer.height * scaleY).ceil().clamp(1, outH);
      final src = _effectiveLayerImageSource(layer);
      if (src.bytes != null) {
        final bytes = src.bytes!;
        if (bytes.isEmpty) continue;
        final codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: drawW,
          targetHeight: drawH,
        );
        final frame = await codec.getNextFrame();
        codec.dispose();
        uniqueImages.add(frame.image);
        decodedImages[layer.id] = frame.image;
      } else if (src.filePath != null && src.filePath!.isNotEmpty) {
        final path = src.filePath!;
        final cacheKey = '$path|${drawW}x$drawH';
        final cached = pathCache[cacheKey];
        if (cached != null) {
          decodedImages[layer.id] = cached;
        } else {
          final f = File(path);
          if (!await f.exists()) continue;
          final bytes = await f.readAsBytes();
          if (bytes.isEmpty) continue;
          final codec = await ui.instantiateImageCodec(
            bytes,
            targetWidth: drawW,
            targetHeight: drawH,
          );
          final frame = await codec.getNextFrame();
          codec.dispose();
          uniqueImages.add(frame.image);
          pathCache[cacheKey] = frame.image;
          decodedImages[layer.id] = frame.image;
        }
      }
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );
    canvas.save();
    canvas.scale(scaleX, scaleY);
    _ArtboardPainter(
      page: page,
      layerImages: decodedImages,
      forceTransparentBackground: forceTransparentBackground,
    ).paint(canvas, Size(safeW, safeH));
    canvas.restore();

    final picture = recorder.endRecording();
    final imgOut = await picture.toImage(outW, outH);
    final rgba = await imgOut.toByteData(format: ui.ImageByteFormat.rawRgba);
    imgOut.dispose();
    picture.dispose();
    if (rgba == null) return null;
    final transferable = TransferableTypedData.fromList(
      <Uint8List>[
        rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes)
      ],
    );
    return await compute(
      _encodePngIsolate,
      _PngEncodeRequest(transferable, outW, outH),
    );
  } catch (_) {
    return null;
  } finally {
    for (final im in uniqueImages) {
      im.dispose();
    }
  }
}
