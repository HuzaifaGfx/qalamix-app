/// Batch edit sheet + export queue row (mockup fix #7, screen ㉘).
///
/// [BatchEditSheet]: "Batch edit (n)" — one preset picker, one resize
/// picker, a watermark toggle, a thumbnail checklist of the selected
/// photos, and an "Apply to N photos" button. v1 cap is 10 photos: the
/// sheet only ever takes the first 10 and shows
/// "Batch is limited to 10 photos" when more were selected.
///
/// BG-remover batch is Pro-only: when the chosen preset is the background
/// remover and [isPro] is false, Apply calls [onNeedsPro] (open the Pro
/// paywall) instead of [onApply]. Note: no Pro flag exists in the app yet,
/// so the coordinator passes `isPro: false` until the paywall lands.
///
/// The sheet only collects the choices and reports them via [onApply] —
/// and the batch itself is REAL, not a stub: the coordinator
/// (`_applyBatchEdit` / `_applyBatchRequestToProject` in
/// `studio_screen.dart`) applies the chosen preset's real
/// [FilterSettings] to every image layer, resizes the page to the chosen
/// dimensions, runs the real AI background remover for the
/// 'Remove BG' preset, saves each project, and reports honest per-photo
/// progress. It runs in the FOREGROUND, sequentially, one project at a
/// time — there is no background queue, and the sheet does not pretend
/// there is one. The watermark toggle has no feature to apply to yet;
/// the coordinator reports it as skipped in its completion message,
/// never as applied.
///
/// [ExportQueueRow]: "Exporting 3 of 5 — keep editing" with a progress bar
/// and a smart suggestion line. Pure display — the coordinator feeds it
/// [done]/[total] from the real foreground batch above, so the progress
/// it shows is honest.
///
/// Wiring (coordinator, from the Projects multi-select bar):
/// ```dart
/// showModalBottomSheet(
///   context: context,
///   builder: (_) => BatchEditSheet(
///     photos: selectedPhotos, // List<BatchPhotoItem>
///     isPro: false, // wire to the Pro paywall state when it lands
///     onApply: (request) => queueBatch(request), // real foreground batch
///     onNeedsPro: () => showProPaywall(),
///   ),
/// )
/// ```
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'design_system.dart';

const Color _amber = Color(0xFFF59E0B);

/// v1 batch cap from the mockup.
const int kBatchPhotoCap = 10;

/// The name of the background-remover preset. When this preset is picked
/// and the user is not Pro, Apply routes to [BatchEditSheet.onNeedsPro].
const String kBgRemoverPresetName = 'Remove BG';

/// One photo in the batch checklist.
class BatchPhotoItem {
  const BatchPhotoItem({
    required this.id,
    required this.name,
    this.thumbnailBytes,
    this.placeholderColor = _amber,
  });

  final String id;
  final String name;
  final Uint8List? thumbnailBytes;
  final Color placeholderColor;
}

/// The choices the sheet collects. The coordinator / engine applies them.
class BatchEditRequest {
  const BatchEditRequest({
    required this.preset,
    required this.resize,
    required this.watermark,
    required this.photoIds,
  });

  /// Preset / filter name, e.g. 'Warm Glow' or 'Remove BG'.
  final String preset;

  /// Resize target, e.g. '9:16 Story' or 'Original'.
  final String resize;

  final bool watermark;

  /// Ids of the photos to apply to (at most [kBatchPhotoCap]).
  final List<String> photoIds;
}

class BatchEditSheet extends StatefulWidget {
  const BatchEditSheet({
    super.key,
    required this.photos,
    this.presets = const [
      'Warm Glow',
      'Vivid',
      'Soft Light',
      kBgRemoverPresetName,
      'No preset',
    ],
    this.resizeOptions = const [
      'Original',
      '9:16 Story',
      '1:1 Post',
      '4:5',
    ],
    this.isPro = false,
    required this.onApply,
    required this.onNeedsPro,
  });

  /// Selected photos. Only the first [kBatchPhotoCap] are used.
  final List<BatchPhotoItem> photos;

  final List<String> presets;

  final List<String> resizeOptions;

  /// Whether the user has Pro. BG-remover batch needs Pro.
  final bool isPro;

  /// Fires with the collected choices. The coordinator runs the real
  /// foreground batch (preset + resize + optional AI BG removal,
  /// one project at a time, with honest progress).
  final void Function(BatchEditRequest request) onApply;

  /// Fires when Apply is tapped on the BG-remover preset without Pro.
  final VoidCallback onNeedsPro;

  @override
  State<BatchEditSheet> createState() => _BatchEditSheetState();
}

class _BatchEditSheetState extends State<BatchEditSheet> {
  late final List<BatchPhotoItem> _capped;
  late final Set<String> _selectedIds;
  late String _preset;
  late String _resize;
  bool _watermark = false;

  @override
  void initState() {
    super.initState();
    _capped = widget.photos.take(kBatchPhotoCap).toList();
    _selectedIds = _capped.map((p) => p.id).toSet();
    _preset = widget.presets.first;
    _resize = widget.resizeOptions.first;
  }

  bool get _isBgRemover => _preset == kBgRemoverPresetName;

  void _apply() {
    if (_isBgRemover && !widget.isPro) {
      widget.onNeedsPro();
      return;
    }
    widget.onApply(
      BatchEditRequest(
        preset: _preset,
        resize: _resize,
        watermark: _watermark,
        photoIds: _selectedIds.toList(),
      ),
    );
  }

  Widget _pickerRow(String label, List<String> options, String current,
      ValueChanged<String> onPicked) {
    return Row(
      children: [
        SizedBox(
          width: 96,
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
          child: Wrap(
            spacing: 6,
            children: [
              for (final option in options)
                ChoiceChip(
                  label: Text(option),
                  selected: current == option,
                  onSelected: (_) => onPicked(option),
                  selectedColor: _amber.withOpacity(0.18),
                  labelStyle: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    // Unselected used to be null, which rendered
                    // white-on-white in light theme.
                    color: current == option
                        ? QalamDesign.accentText(context)
                        : QalamDesign.muted(context),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = _selectedIds.length;
    final overCap = widget.photos.length > kBatchPhotoCap;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Batch edit ($count)',
              style: const TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (overCap)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Batch is limited to 10 photos',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: QalamDesign.accentText(context),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            _pickerRow(
              'Preset / filter',
              widget.presets,
              _preset,
              (v) => setState(() => _preset = v),
            ),
            const SizedBox(height: 10),
            _pickerRow(
              'Resize to',
              widget.resizeOptions,
              _resize,
              (v) => setState(() => _resize = v),
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Watermark',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                'Off by default',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  color: QalamDesign.muted(context),
                ),
              ),
              value: _watermark,
              activeColor: _amber,
              onChanged: (value) => setState(() => _watermark = value),
            ),
            const SizedBox(height: 4),
            const Text(
              'Applies to:',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _capped.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final photo = _capped[index];
                  final selected = _selectedIds.contains(photo.id);
                  return GestureDetector(
                    onTap: () => setState(() {
                      if (selected) {
                        _selectedIds.remove(photo.id);
                      } else {
                        _selectedIds.add(photo.id);
                      }
                    }),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Stack(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: photo.placeholderColor.withOpacity(0.25),
                                border: selected
                                    ? Border.all(color: _amber, width: 2)
                                    : null,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: photo.thumbnailBytes == null
                                  ? Icon(
                                      Icons.image,
                                      color: photo.placeholderColor,
                                    )
                                  : Image.memory(
                                      photo.thumbnailBytes!,
                                      fit: BoxFit.cover,
                                      cacheWidth: 360,
                                      cacheHeight: 360,
                                    ),
                            ),
                            if (selected)
                              const Positioned(
                                top: 2,
                                right: 2,
                                child: CircleAvatar(
                                  radius: 8,
                                  backgroundColor: _amber,
                                  child: Icon(
                                    Icons.check,
                                    size: 11,
                                    color: QalamDesign.ink,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        SizedBox(
                          width: 56,
                          child: Text(
                            photo.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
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
            FilledButton(
              onPressed: count == 0 ? null : _apply,
              style: FilledButton.styleFrom(
                backgroundColor: _amber,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              child: Text(
                'Apply to $count photo${count == 1 ? '' : 's'}',
                style: const TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'v1 cap: 10 photos • Filter + resize batch is free • '
              'BG-remover batch is PRO only',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                color: QalamDesign.muted(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Exporting 3 of 5 — keep editing" row for the Export sheet.
///
/// Pure display: the coordinator feeds [done]/[total] and a [suggestion]
/// line (e.g. "While you wait: try the Warm Glow look on Shop Photo 4").
class ExportQueueRow extends StatelessWidget {
  const ExportQueueRow({
    super.key,
    required this.done,
    required this.total,
    this.suggestion = '',
    this.onTap,
  });

  final int done;
  final int total;
  final String suggestion;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final progress = total <= 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    final finished = done >= total && total > 0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _amber.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  finished ? Icons.check_circle : Icons.cloud_upload,
                  size: 18,
                  color: QalamDesign.accentText(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    finished
                        ? 'Export finished — $total of $total'
                        : 'Exporting $done of $total — keep editing',
                    style: const TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: progress,
              backgroundColor: Theme.of(context).colorScheme.outlineVariant,
              color: _amber,
              borderRadius: BorderRadius.circular(999),
            ),
            if (suggestion.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                suggestion,
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  color: QalamDesign.muted(context),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
