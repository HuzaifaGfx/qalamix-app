import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Quick Fill half-sheet (research plan §4, decision D3).
///
/// The "Fill" button inside the Studio (floating layer pill / More
/// sheet) opens this form docked at the bottom: peek shows the drag
/// handle + the first fields, drag to half shows the full form, and
/// the design stays visible — and live — behind the sheet (the scrim
/// is transparent on purpose, so the preview is actually visible
/// while filling). Edits apply to the layers in place; layout and
/// coordinates are never touched. A small live preview of the page
/// (29 Nov 2026, Huzaifa) sits at the top of the sheet and refreshes
/// as the user types — fed by the caller's [ValueNotifier].
///
/// Form rules (D3): at most 5 fields, one per row, labels ABOVE the
/// inputs (never placeholder-only), an amber Done button pinned at the
/// sheet bottom, a "Skip — edit on canvas" link. Close = swipe down /
/// ✕ / Done / Skip — edits are already applied, so no state is lost.
///
/// The sheet is UI + value reporting only. It never touches a layer, a
/// file or the engine itself — the coordinator (studio_screen.dart)
/// applies what it reports, exactly like `LooksSheet`.
/// No new packages, no new assets, amber #F59E0B.

const _amber = Color(0xFFF59E0B);

/// One fillable layer, as the sheet sees it.
class QuickFillField {
  const QuickFillField({
    required this.layerId,
    required this.name,
    required this.isImage,
    required this.text,
    required this.isRtl,
    this.fontFamily,
    this.fontWeight = 400,
  });

  /// Id of the layer in the coordinator's project.
  final String layerId;

  /// Layer name — shown as the label above the input.
  final String name;

  /// True for image layers (photo swap), false for text layers.
  final bool isImage;

  /// Current text (text layers only).
  final String text;

  /// True when the layer's text is RTL (Urdu/Arabic).
  final bool isRtl;

  /// Font family of the layer, so the input previews in the same face.
  final String? fontFamily;

  /// Font weight of the layer.
  final int fontWeight;
}

Future<void> showQuickFillSheet(
  BuildContext context, {
  required String projectName,
  required List<QuickFillField> fields,
  required int totalFieldCount,
  required Widget Function(QuickFillField field) thumbBuilder,
  required void Function(String layerId, String value) onTextChanged,
  required Future<void> Function(String layerId) onReplaceImage,
  ValueNotifier<Uint8List?>? previewListenable,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    // Transparent scrim: the design behind the sheet stays bright so
    // the live preview is visible while the form is open. Tapping
    // outside still dismisses the sheet.
    barrierColor: Colors.transparent,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => QuickFillSheet(
      projectName: projectName,
      fields: fields,
      totalFieldCount: totalFieldCount,
      thumbBuilder: thumbBuilder,
      onTextChanged: onTextChanged,
      onReplaceImage: onReplaceImage,
      previewListenable: previewListenable,
    ),
  );
}

/// The Quick Fill sheet itself: drag handle, title, live preview,
/// up to 5 fields, pinned Done + Skip.
class QuickFillSheet extends StatefulWidget {
  const QuickFillSheet({
    super.key,
    required this.projectName,
    required this.fields,
    required this.totalFieldCount,
    required this.thumbBuilder,
    required this.onTextChanged,
    required this.onReplaceImage,
    this.previewListenable,
  });

  final String projectName;
  final List<QuickFillField> fields;

  /// How many fillable layers the page has in total (fields is capped
  /// at 5, so this can be larger — the sheet says so).
  final int totalFieldCount;

  /// Thumbnail for an image field, built from the coordinator's live
  /// layer data — re-invoked on rebuild, so it refreshes after a
  /// photo is replaced.
  final Widget Function(QuickFillField field) thumbBuilder;

  final void Function(String layerId, String value) onTextChanged;
  final Future<void> Function(String layerId) onReplaceImage;

  /// Live preview bytes, fed by the coordinator's [ValueNotifier]
  /// (debounced re-render). Null until the first render lands.
  final ValueNotifier<Uint8List?>? previewListenable;

  @override
  State<QuickFillSheet> createState() => _QuickFillSheetState();
}

class _QuickFillSheetState extends State<QuickFillSheet> {
  late final List<TextEditingController> _controllers;
  final Set<String> _replacingIds = <String>{};

  @override
  void initState() {
    super.initState();
    _controllers = widget.fields
        .map((f) => TextEditingController(text: f.isImage ? '' : f.text))
        .toList();
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  // --- Live preview ---------------------------------------------------
  // A small thumbnail of the current page, fed by the coordinator's
  // [ValueNotifier] (debounced re-render in the studio). It sits
  // above the fields so the user sees the design change as they type.
  // Null bytes while the first render is still running show a quiet
  // placeholder — the sheet never waits on the preview.
  Widget _buildPreview() {
    final listenable = widget.previewListenable;
    if (listenable == null) return const SizedBox.shrink();
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        height: 132,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withOpacity(0.5),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: ValueListenableBuilder<Uint8List?>(
          valueListenable: listenable,
          builder: (context, bytes, _) {
            if (bytes == null || bytes.isEmpty) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _amber,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Loading preview…',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              );
            }
            return ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                bytes,
                height: 120,
                fit: BoxFit.contain,
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DraggableScrollableSheet(
      initialChildSize: 0.45,
      minChildSize: 0.32,
      maxChildSize: 0.85,
      snap: true,
      snapSizes: const [0.32, 0.45, 0.65, 0.85],
      expand: false,
      builder: (context, scrollController) {
        return SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.onSurfaceVariant.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Fill details',
                            style: TextStyle(
                                fontSize: 17, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${widget.projectName} · Layout stays the same',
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
                    IconButton(
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  children: [
                    // Live preview of the current page (updates as
                    // you type).
                    _buildPreview(),
                    if (widget.fields.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHighest
                              .withOpacity(0.5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'No text or photo fields on this page yet. '
                          'Add text or photo layers in Studio and name '
                          'them (e.g. Name, Phone, Photo) — Fill will '
                          'list them here.',
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < widget.fields.length; i++)
                        widget.fields[i].isImage
                            ? _imageFieldRow(widget.fields[i])
                            : _textFieldRow(widget.fields[i], _controllers[i]),
                    if (widget.totalFieldCount > widget.fields.length) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Showing ${widget.fields.length} of '
                        '${widget.totalFieldCount} fields — edit the rest '
                        'on canvas.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 48,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: _amber,
                          foregroundColor: const Color(0xFF1C1917),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text(
                          'Done',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Skip — edit on canvas',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _textFieldRow(QuickFillField field, TextEditingController controller) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            field.name,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: controller,
            textDirection: field.isRtl ? TextDirection.rtl : TextDirection.ltr,
            maxLines: null,
            style: TextStyle(
              fontFamily: field.fontFamily,
              fontSize: 16,
              fontVariations: [
                ui.FontVariation('wght', field.fontWeight.toDouble()),
              ],
            ),
            decoration: InputDecoration(
              hintText: 'Enter ${field.name}…',
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onChanged: (value) => widget.onTextChanged(field.layerId, value),
          ),
        ],
      ),
    );
  }

  Widget _imageFieldRow(QuickFillField field) {
    final colorScheme = Theme.of(context).colorScheme;
    final replacing = _replacingIds.contains(field.layerId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            field.name,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: widget.thumbBuilder(field),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Same position & size kept',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: colorScheme.inverseSurface,
                        foregroundColor: colorScheme.onInverseSurface,
                      ),
                      onPressed: replacing
                          ? null
                          : () async {
                              setState(() => _replacingIds.add(field.layerId));
                              await widget.onReplaceImage(field.layerId);
                              if (mounted) {
                                setState(
                                    () => _replacingIds.remove(field.layerId));
                              }
                            },
                      icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                      label: Text(replacing ? 'Updating…' : 'Replace photo'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
