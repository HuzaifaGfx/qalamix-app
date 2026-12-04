import 'package:flutter/material.dart';

import 'design_system.dart';
import '../models/design_project.dart';

const _amber = Color(0xFFF59E0B);

/// Compact Adjust panel — mockup screen ⑩.
///
/// Four chips (Brightness / Contrast / Saturation / Warmth) over one big
/// centre-zero slider (-100…+100) with a value badge ("+25"). A chip that
/// has been changed shows a dot under it. "↺ Reset" returns every value
/// to 0.
///
/// Highlights / Shadows / Sharpness are NOT shown: they have no field in
/// [FilterSettings] and no pixel-pipeline pass yet, so showing their
/// sliders would move a control that changes nothing (Fix #3). They come
/// back with the 3 Dec engine — add them to [keys]/[labels] then, no
/// other panel change needed.
///
/// The panel is UI + value mapping only. Pixel processing stays in the
/// existing pipeline (`FilterSettings` + `buildLayerColorFilter`).
///
/// Wiring — the existing Adjust inspector (tab 2 in `studio_screen.dart`)
/// already drives `targetImg.filters` (a [FilterSettings]). The coordinator
/// keeps a `Map<String, double>` of these four keys and, on change, applies
/// [AdjustPanel.toFilterSettings]:
///
/// ```dart
/// AdjustPanel(
///   values: _adjustValues, // Map<String, double>, keys below
///   onChanged: (values) {
///     setState(() {
///       _adjustValues = values;
///       targetImg.filters = AdjustPanel.toFilterSettings(values);
///     });
///     _scheduleAutosave();
///   },
///   onReset: () {
///     setState(() {
///       _adjustValues = AdjustPanel.defaultValues;
///       targetImg.filters = FilterSettings();
///     });
///     _scheduleAutosave();
///   },
/// )
/// ```
///
/// Mapping to the existing [FilterSettings] (ranges copied from the
/// inspector sliders in `studio_screen.dart`):
/// * brightness: -100…+100 → 0.5…1.6  (inspector: 50…160, ×100)
/// * contrast:   -100…+100 → 0.5…1.8  (inspector: 50…180, ×100)
/// * saturation: -100…+100 → 0.0…2.0  (inspector: 0…200, ×100)
/// * warmth:     0…+100   → sepia 0…1 (inspector: 0…100, ×100; negative
///   warmth has no sepia equivalent, so it clamps to 0)
class AdjustPanel extends StatefulWidget {
  const AdjustPanel({
    super.key,
    required this.values,
    required this.onChanged,
    required this.onReset,
  });

  /// Current values, -100…+100 per key. Missing keys count as 0.
  final Map<String, double> values;

  /// Called with the full new values map on every slider move.
  final ValueChanged<Map<String, double>> onChanged;

  /// Called when "↺ Reset" is tapped. The coordinator owns the reset
  /// (it must also reset the layer's [FilterSettings]).
  final VoidCallback onReset;

  static const List<String> keys = <String>[
    'brightness',
    'contrast',
    'saturation',
    'warmth',
  ];

  static const Map<String, String> labels = <String, String>{
    'brightness': 'Brightness',
    'contrast': 'Contrast',
    'saturation': 'Saturation',
    'warmth': 'Warmth',
  };

  /// All zeros — the neutral starting point.
  static Map<String, double> get defaultValues =>
      <String, double>{for (final k in keys) k: 0.0};

  /// Builds a values map from the layer's current [FilterSettings], so the
  /// panel can open showing what the inspector already has.
  static Map<String, double> fromFilterSettings(FilterSettings f) {
    return <String, double>{
      'brightness': ((f.brightness - 1.0) / 0.6 * 100).clamp(-100.0, 100.0),
      'contrast': ((f.contrast - 1.0) / 0.8 * 100).clamp(-100.0, 100.0),
      'saturation': ((f.saturate - 1.0) * 100).clamp(-100.0, 100.0),
      'warmth': (f.sepia * 100).clamp(0.0, 100.0),
    };
  }

  /// Maps a values map onto [FilterSettings] using the inspector's ranges.
  static FilterSettings toFilterSettings(Map<String, double> values) {
    final b = (values['brightness'] ?? 0.0).clamp(-100.0, 100.0);
    final c = (values['contrast'] ?? 0.0).clamp(-100.0, 100.0);
    final s = (values['saturation'] ?? 0.0).clamp(-100.0, 100.0);
    final w = (values['warmth'] ?? 0.0).clamp(-100.0, 100.0);
    return FilterSettings(
      brightness: (1.0 + b * 0.6 / 100).clamp(0.5, 1.6),
      contrast: (1.0 + c * 0.8 / 100).clamp(0.5, 1.8),
      saturate: (1.0 + s / 100).clamp(0.0, 2.0),
      sepia: (w < 0 ? 0.0 : w / 100).clamp(0.0, 1.0),
    );
  }

  @override
  State<AdjustPanel> createState() => _AdjustPanelState();
}

class _AdjustPanelState extends State<AdjustPanel> {
  String _selectedKey = 'brightness';

  double _value(String key) => widget.values[key] ?? 0.0;

  bool get _hasChanges => AdjustPanel.keys.any((k) => (_value(k)).abs() > 0.5);

  String _badge(double v) {
    if (v.abs() < 0.5) return '0';
    final sign = v > 0 ? '+' : '−';
    return '$sign${v.abs().round()}';
  }

  void _update(double v) {
    final next = Map<String, double>.of(widget.values);
    for (final k in AdjustPanel.keys) {
      next.putIfAbsent(k, () => 0.0);
    }
    next[_selectedKey] = v;
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selectedValue = _value(_selectedKey);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Text(
              'Adjust',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: _hasChanges ? widget.onReset : null,
              icon: const Icon(Icons.restart_alt_rounded, size: 16),
              label: const Text('Reset'),
              style: TextButton.styleFrom(
                foregroundColor: QalamDesign.accentText(context),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: AdjustPanel.keys.map((key) {
            final selected = key == _selectedKey;
            final changed = _value(key).abs() > 0.5;
            return ChoiceChip(
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(AdjustPanel.labels[key]!),
                  if (changed) ...[
                    const SizedBox(width: 4),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: _amber,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
              selected: selected,
              onSelected: (_) => setState(() => _selectedKey = key),
              selectedColor: _amber.withOpacity(0.2),
              backgroundColor: colorScheme.surface,
              side: BorderSide(
                color: selected ? _amber : colorScheme.outline,
              ),
              labelStyle: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                AdjustPanel.labels[_selectedKey]!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: Slider(
                value: selectedValue.clamp(-100.0, 100.0),
                min: -100,
                max: 100,
                divisions: 200,
                activeColor: _amber,
                onChanged: _update,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _amber.withOpacity(0.16),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                _badge(selectedValue),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: QalamDesign.accentText(context),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          '▲ 0 — centre is neutral; left is less, right is more',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
