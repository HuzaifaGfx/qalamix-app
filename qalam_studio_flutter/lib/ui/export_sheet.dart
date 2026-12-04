import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'design_system.dart';

const _amber = Color(0xFFF59E0B);

/// One size preset in the export sheet.
class ExportPreset {
  const ExportPreset({
    required this.id,
    required this.label,
    required this.width,
    required this.height,
    required this.note,
  });

  /// 'original' | 'whatsapp-status' | 'ig-post' | 'ig-story'
  final String id;
  final String label;

  /// Output pixel size used for the live size estimate.
  final int width;
  final int height;

  /// Small caption under the label, e.g. "1080 × 1920 • 9:16".
  final String note;

}

/// The export choices the sheet reports back to the coordinator.
class ExportRequest {
  const ExportRequest({
    required this.preset,
    required this.format,
    required this.scale,
    required this.jpgQuality,
  });

  final ExportPreset preset;

  /// 'jpg' | 'png'
  final String format;

  /// Resolution scale (1.0 / 2.0 / 3.0 in the existing sheet).
  final double scale;

  /// JPG quality 40…100. Ignored for PNG.
  final int jpgQuality;
}

/// Export sheet — mockup screen ⑲.
///
/// Size presets (Original / WhatsApp Status 9:16 / IG Post 1:1 / IG Story
/// 9:16), JPG/PNG toggle, quality slider with a LIVE size estimate, a smart
/// suggestion line, a "Save & Share" button and a "No watermark — free"
/// line.
///
/// **Defaults are NOT changed:** the sheet opens on format `png`, scale
/// 2.0 and JPG quality 85 — exactly the defaults of the existing
/// `_showExportOptionsSheet` in `studio_screen.dart`. PDF stays in the
/// existing sheet; this sheet is the JPG/PNG quick path from the mockup.
///
/// **Size estimate reuses the existing formula** from `_exportSizeEstimate`:
/// PNG ≈ pixels × 4 bytes; JPG ≈ pixels × 0.9 × (quality / 85). The pixel
/// count comes from the selected preset's output size × the scale.
///
/// The preset only chooses the output size/aspect — the actual crop/reframe
/// of the canvas is the coordinator's job (same as the existing export
/// flow). The sheet never writes files itself.
///
/// [footer] is an optional extra section shown under the main export
/// button — the coordinator uses it for the transparent-background
/// toggle and the PDF / Print buttons.
class ExportSheet extends StatefulWidget {
  const ExportSheet({
    super.key,
    required this.canvasWidth,
    required this.canvasHeight,
    this.initialFormat = 'png',
    this.initialScale = 2.0,
    this.initialJpgQuality = 85,
    required this.onExport,
    this.footer,
  });

  /// Canvas size in px, used for the "Original" preset and the estimate.
  final double canvasWidth;
  final double canvasHeight;

  /// Existing defaults: 'png', 2.0, 85. Do not change them.
  final String initialFormat;
  final double initialScale;
  final int initialJpgQuality;

  final ValueChanged<ExportRequest> onExport;

  /// Optional extra section under the main export button — the
  /// coordinator passes its footer (transparent-background toggle,
  /// PDF / Print buttons) here.
  final Widget? footer;

  static Future<void> show(
    BuildContext context, {
    required double canvasWidth,
    required double canvasHeight,
    String initialFormat = 'png',
    double initialScale = 2.0,
    int initialJpgQuality = 85,
    required ValueChanged<ExportRequest> onExport,
    Widget? footer,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => ExportSheet(
        canvasWidth: canvasWidth,
        canvasHeight: canvasHeight,
        initialFormat: initialFormat,
        initialScale: initialScale,
        initialJpgQuality: initialJpgQuality,
        onExport: onExport,
        footer: footer,
      ),
    );
  }

  /// The existing `_exportSizeEstimate` formula, extracted so the sheet
  /// and the coordinator estimate identically.
  /// [pixels] is the output pixel count (width × height × scale²).
  static double estimateBytes({
    required double pixels,
    required String format,
    required int jpgQuality,
  }) {
    if (format == 'png') {
      return pixels * 4;
    }
    return pixels * 0.9 * (jpgQuality / 85);
  }

  static String formatBytes(double bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${bytes.toStringAsFixed(0)} B';
  }

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  late List<ExportPreset> _presets;
  late ExportPreset _preset;
  late String _format;
  late double _scale;
  late int _jpgQuality;

  @override
  void initState() {
    super.initState();
    _presets = <ExportPreset>[
      ExportPreset(
        id: 'original',
        label: 'Original',
        width: math.max(1, widget.canvasWidth.round()),
        height: math.max(1, widget.canvasHeight.round()),
        note:
            '${math.max(1, widget.canvasWidth.round())} × ${math.max(1, widget.canvasHeight.round())}',
      ),
      const ExportPreset(
        id: 'whatsapp-status',
        label: 'WhatsApp Status',
        width: 1080,
        height: 1920,
        note: '1080 × 1920 • 9:16',
      ),
      const ExportPreset(
        id: 'ig-post',
        label: 'IG Post',
        width: 1080,
        height: 1080,
        note: '1080 × 1080 • 1:1',
      ),
      const ExportPreset(
        id: 'ig-story',
        label: 'IG Story',
        width: 1080,
        height: 1920,
        note: '1080 × 1920 • 9:16',
      ),
    ];
    _preset = _presets.first;
    _format = const <String>{'jpg', 'png'}.contains(widget.initialFormat)
        ? widget.initialFormat
        : 'jpg';
    _scale = widget.initialScale;
    _jpgQuality = widget.initialJpgQuality;
  }

  double get _outputPixels =>
      (_preset.width * _scale) * (_preset.height * _scale);

  String get _estimate => ExportSheet.formatBytes(
        ExportSheet.estimateBytes(
          pixels: _outputPixels,
          format: _format,
          jpgQuality: _jpgQuality,
        ),
      );

  String get _smartSuggestion {
    switch (_preset.id) {
      case 'whatsapp-status':
        return 'For WhatsApp Status: 9:16 · JPG 85%';
      case 'ig-post':
        return 'For Instagram Post: 1:1 · JPG 85%';
      case 'ig-story':
        return 'For Instagram Story: 9:16 · JPG 85%';
      case 'original':
      default:
        return 'Original size keeps every pixel — best for printing';
    }
  }

  void _export() {
    try {
      widget.onExport(ExportRequest(
        preset: _preset,
        format: _format,
        scale: _scale,
        jpgQuality: _jpgQuality,
      ));
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Export failed — please try again.')),
      );
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.onSurfaceVariant.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const Text(
                  'Export',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669).withOpacity(0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'No watermark — free',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF047857),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 2.2,
              ),
              itemCount: _presets.length,
              itemBuilder: (context, index) {
                final preset = _presets[index];
                final selected = preset.id == _preset.id;
                return InkWell(
                  onTap: () => setState(() => _preset = preset),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected ? _amber : colorScheme.outline,
                        width: selected ? 1.5 : 1,
                      ),
                      color: selected
                          ? _amber.withOpacity(0.10)
                          : colorScheme.surface,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          preset.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                selected ? FontWeight.w800 : FontWeight.w600,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          preset.note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<String>(
                    segments: const <ButtonSegment<String>>[
                      ButtonSegment<String>(value: 'jpg', label: Text('JPG')),
                      ButtonSegment<String>(value: 'png', label: Text('PNG')),
                    ],
                    selected: <String>{_format},
                    onSelectionChanged: (selection) =>
                        setState(() => _format = selection.first),
                    style: ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      side: WidgetStatePropertyAll(
                        BorderSide(color: colorScheme.outline),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'Quality',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: _amber.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _format == 'jpg' ? '$_jpgQuality%' : '—',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: QalamDesign.accentText(context),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Slider(
                    value: _jpgQuality.toDouble(),
                    min: 40,
                    max: 100,
                    divisions: 60,
                    activeColor: _amber,
                    onChanged: _format == 'jpg'
                        ? (v) => setState(() => _jpgQuality = v.round())
                        : null,
                  ),
                ),
                Text(
                  'Size ≈ $_estimate',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _smartSuggestion,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _export,
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Save & Share'),
                style: FilledButton.styleFrom(
                  backgroundColor: _amber,
                  foregroundColor: const Color(0xFF1C1917),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                'No watermark — free, forever',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF4ADE80)
                      : const Color(0xFF047857),
                ),
              ),
            ),
            if (widget.footer != null) ...[
              const SizedBox(height: 16),
              Divider(color: colorScheme.outline),
              const SizedBox(height: 12),
              widget.footer!,
            ],
          ],
        ),
      ),
    );
  }
}
