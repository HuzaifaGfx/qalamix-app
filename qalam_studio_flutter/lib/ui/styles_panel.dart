/// One-tap Styles + Shuffle (mockup fix #9, screen ㉚).
///
/// Preset font + palette combos as mini cards. Each card shows its heading
/// font and colour swatches; one tap calls [onStyleSelected] and the
/// coordinator applies the font + palette to every text layer at once.
/// The Shuffle button calls [onShuffle] — the coordinator picks a random
/// preset (or a random font/palette mix) and applies it.
///
/// This panel does NOT apply styles to layers itself.
///
/// Wiring (coordinator):
/// ```dart
/// StylesPanel(
///   selectedName: _activeStyle?.name,
///   onStyleSelected: (preset) => applyStyleToAllTextLayers(preset),
///   onShuffle: () => applyStyleToAllTextLayers(randomPreset()),
/// )
/// ```
library;

import 'package:flutter/material.dart';

import 'design_system.dart';

const Color _amber = Color(0xFFF59E0B);

/// One style preset: a heading font family plus a palette. [accent] is the
/// colour used for highlights; [palette] is shown as swatches on the card.
class StylePreset {
  const StylePreset({
    required this.name,
    required this.headingFontFamily,
    required this.palette,
    required this.accent,
  });

  final String name;
  final String headingFontFamily;
  final List<Color> palette;
  final Color accent;
}

/// The presets from the mockup (Shaadi Gold, Eid Green, Shop Clean,
/// Sunset Pop) plus two more from the same palette language.
const List<StylePreset> kStylePresets = [
  StylePreset(
    name: 'Shaadi Gold',
    headingFontFamily: 'PlayfairDisplay',
    palette: [
      Color(0xFFB45309),
      Color(0xFFF59E0B),
      Color(0xFFFDE68A),
      Color(0xFF7F1D1D),
    ],
    accent: Color(0xFFF59E0B),
  ),
  StylePreset(
    name: 'Eid Green',
    headingFontFamily: 'NotoNastaliqUrdu',
    palette: [
      Color(0xFF065F46),
      Color(0xFF10B981),
      Color(0xFFFDE68A),
      Color(0xFFFFFBEB),
    ],
    accent: Color(0xFF10B981),
  ),
  StylePreset(
    name: 'Shop Clean',
    headingFontFamily: 'PlusJakartaSans',
    palette: [
      Color(0xFFDC2626),
      Color(0xFF1C1917),
      Color(0xFFFFFFFF),
      Color(0xFFF59E0B),
    ],
    accent: Color(0xFFDC2626),
  ),
  StylePreset(
    name: 'Sunset Pop',
    headingFontFamily: 'BebasNeue',
    palette: [
      Color(0xFFF97316),
      Color(0xFFBE123C),
      Color(0xFF7C3AED),
      Color(0xFFFDE68A),
    ],
    accent: Color(0xFFF97316),
  ),
  StylePreset(
    name: 'Mehndi Night',
    headingFontFamily: 'NotoNastaliqUrdu',
    palette: [
      Color(0xFF166534),
      Color(0xFF84CC16),
      Color(0xFFFDE68A),
      Color(0xFF1C1917),
    ],
    accent: Color(0xFF84CC16),
  ),
  StylePreset(
    name: 'Birthday Pop',
    headingFontFamily: 'Poppins',
    palette: [
      Color(0xFFEC4899),
      Color(0xFF8B5CF6),
      Color(0xFFFDE68A),
      Color(0xFFFFFFFF),
    ],
    accent: Color(0xFFEC4899),
  ),
];

class StylesPanel extends StatelessWidget {
  const StylesPanel({
    super.key,
    this.presets = kStylePresets,
    this.selectedName,
    required this.onStyleSelected,
    required this.onShuffle,
  });

  final List<StylePreset> presets;

  final String? selectedName;

  /// One tap on a card. The coordinator applies the preset to every text
  /// layer.
  final void Function(StylePreset preset) onStyleSelected;

  /// Shuffle button. The coordinator picks a random preset and applies it.
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Text(
              'Text Styles',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: onShuffle,
              icon: const Icon(Icons.shuffle, size: 16),
              label: const Text(
                'Shuffle',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
              style: TextButton.styleFrom(
                foregroundColor: QalamDesign.accentText(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (presets.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No text styles yet.',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                color: QalamDesign.muted(context),
              ),
            ),
          )
        else
          GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.9,
          ),
          itemCount: presets.length,
          itemBuilder: (context, index) {
            final preset = presets[index];
            final selected = preset.name == selectedName;
            return InkWell(
              onTap: () => onStyleSelected(preset),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected
                        ? _amber
                        : Theme.of(context).colorScheme.outlineVariant,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: preset.headingFontFamily,
                        fontSize: preset.headingFontFamily == 'NotoNastaliqUrdu'
                            ? 15
                            : 16,
                        height: preset.headingFontFamily == 'NotoNastaliqUrdu'
                            ? 2.0
                            : 1.2,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        for (final color in preset.palette)
                          Container(
                            width: 16,
                            height: 16,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Text(
          'One tap sets the font + palette on every text layer at once.',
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
