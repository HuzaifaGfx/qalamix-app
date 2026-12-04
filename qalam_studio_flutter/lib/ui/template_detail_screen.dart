import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'design_system.dart';
import 'flag_store.dart';
import 'styles_panel.dart';

const _amber = Color(0xFFF59E0B);

/// Minimal template data the detail screen needs. The coordinator maps the
/// app's own template model to this — e.g. from the `_Template` in
/// `templates_screen.dart` (id / name / size / category / base / accent)
/// plus the extra detail fields (isPro, fontName, layerCount, description,
/// urduText, related).
class TemplateDetailData {
  const TemplateDetailData({
    required this.id,
    required this.name,
    required this.size,
    required this.category,
    required this.base,
    required this.accent,
    this.isPro = false,
    this.fontName = 'Nastaliq font',
    this.layerCount = 2,
    this.description =
        'Change the name and photo — the rest of the design is ready. '
            'Text, colour and font can all be changed in the editor.',
    this.urduText = 'عید مبارک',
    this.englishTitle = '',
    this.urduFontFamily = 'NotoNastaliqUrdu',
    this.related = const <TemplateDetailData>[],
  });

  final String id;
  final String name;

  /// e.g. '1080 × 1350'
  final String size;
  final String category;
  final Color base;
  final Color accent;
  final bool isPro;
  final String fontName;
  final int layerCount;
  final String description;

  /// Real Urdu sample text drawn on the big preview (Urdu templates).
  final String urduText;

  /// English line under the Urdu text on the preview ('' hides it).
  final String englishTitle;

  /// Font family for [urduText] — Nastaliq-safe rendering (height 2.0,
  /// no letter-spacing).
  final String urduFontFamily;

  /// "More in this style" thumbnails.
  final List<TemplateDetailData> related;
}

/// Template detail screen — mockup screen ⑭.
///
/// Back + title + heart (favourite toggle, persisted with the same
/// flag-file mechanism as `qalamix_true_black.txt`:
/// `qalamix_fav_template_<id>.txt`), big preview using the template's
/// gradient art + real Urdu sample text, FREE / PRO badge, info chips
/// (category / size / font / layer count), a "Styles:" row, description,
/// "More in this style" row (3 square thumbnails), and a sticky bottom
/// "Use this template →" amber button.
///
/// Tapping a style only reports it via [onStyleSelected] — the actual
/// restyling is another track's job. Tapping "⤨ Shuffle" picks a random
/// style from the same row and reports it the same way.
///
/// Wiring — the coordinator opens it from a template card and maps the
/// result back to the editor:
///
/// ```dart
/// Navigator.of(context).push(
///   MaterialPageRoute(
///     builder: (_) => TemplateDetailScreen(
///       data: TemplateDetailData(
///         id: template.id,
///         name: template.name,
///         size: template.size, // e.g. '9:16 · Story'
///         category: template.category,
///         base: template.base,
///         accent: template.accent,
///         isPro: templateIsPro(template.id),
///         related: relatedTemplates,
///       ),
///       onUseTemplate: (data) {
///         Navigator.of(context).pop();
///         onUseTemplate(data.id); // existing templates-screen callback
///       },
///       onStyleSelected: (styleName) {
///         // TODO (other track): restyle the template preview.
///       },
///     ),
///   ),
/// );
/// ```
class TemplateDetailScreen extends StatefulWidget {
  const TemplateDetailScreen({
    super.key,
    required this.data,
    required this.onUseTemplate,
    required this.onStyleSelected,
    this.onRelatedTap,
  });

  final TemplateDetailData data;
  final ValueChanged<TemplateDetailData> onUseTemplate;
  final ValueChanged<String> onStyleSelected;

  /// Tapping a "More in this style" thumbnail. Null → thumbnails are
  /// shown but not tappable.
  final ValueChanged<TemplateDetailData>? onRelatedTap;

  /// Style names — ONE name set (Phase 2, M10): derived from
  /// [kStylePresets] (the Styles panel's list), so the detail screen's
  /// "Styles:" row and the Styles panel can never drift apart.
  static List<String> get styleNames =>
      kStylePresets.map((preset) => preset.name).toList();

  /// Favourite flag for one template id (persisted flag file).
  static Future<bool> isFavourite(String templateId) =>
      QalamixFlagStore.readBool('qalamix_fav_template_$templateId.txt');

  static Future<void> setFavourite(String templateId, bool value) =>
      QalamixFlagStore.writeBool('qalamix_fav_template_$templateId.txt', value);

  @override
  State<TemplateDetailScreen> createState() => _TemplateDetailScreenState();
}

class _TemplateDetailScreenState extends State<TemplateDetailScreen> {
  String _selectedStyle = TemplateDetailScreen.styleNames.first;
  bool _isFavourite = false;

  @override
  void initState() {
    super.initState();
    _loadFavourite();
  }

  Future<void> _loadFavourite() async {
    final value = await TemplateDetailScreen.isFavourite(widget.data.id);
    if (mounted) setState(() => _isFavourite = value);
  }

  Future<void> _toggleFavourite() async {
    final next = !_isFavourite;
    setState(() => _isFavourite = next);
    try {
      await TemplateDetailScreen.setFavourite(widget.data.id, next);
    } catch (_) {
      if (!mounted) return;
      setState(() => _isFavourite = !next);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save favourite.')),
      );
    }
  }

  void _pickStyle(String name) {
    setState(() => _selectedStyle = name);
    widget.onStyleSelected(name);
  }

  void _shuffleStyle() {
    final others = TemplateDetailScreen.styleNames
        .where((name) => name != _selectedStyle)
        .toList();
    if (others.isEmpty) return;
    _pickStyle(others[math.Random().nextInt(others.length)]);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final colorScheme = Theme.of(context).colorScheme;
    StylePreset? preset;
    for (final candidate in kStylePresets) {
      if (candidate.name == _selectedStyle) {
        preset = candidate;
        break;
      }
    }
    final previewColors = preset == null
        ? <Color>[data.base, data.accent]
        : preset.palette.take(2).toList();
    final previewFont = preset?.headingFontFamily ?? data.urduFontFamily;
    // White titles are unreadable on the light end of some gradients
    // (birthday-card pink, motivational teal, bright amber): use ink
    // when the gradient's light end is bright.
    final heroTextColor = previewColors.last.computeLuminance() > 0.5
        ? QalamDesign.ink
        : Colors.white;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          data.name,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            icon: Icon(
              _isFavourite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: _isFavourite ? const Color(0xFFBE123C) : null,
            ),
            tooltip: _isFavourite ? 'Remove from favourites' : 'Favourite',
            onPressed: _toggleFavourite,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 4 / 5,
                      // Phase E (§7.3 Hero): the thumbnail flies here
                      // from the Templates grid card (same tag there).
                      child: Hero(
                        tag: 'template-${data.id}',
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: previewColors,
                            ),
                          ),
                          child: Stack(
                            children: [
                              Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      data.urduText,
                                      textDirection: TextDirection.rtl,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontFamily: previewFont,
                                        fontSize: 30,
                                        // Nastaliq-safe: tall line-height,
                                        // NO letter-spacing.
                                        height: 2.0,
                                        color: heroTextColor,
                                      ),
                                    ),
                                    Container(
                                      width: 44,
                                      height: 3,
                                      margin: const EdgeInsets.symmetric(
                                          vertical: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.85),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                    ),
                                    if (data.englishTitle.isNotEmpty)
                                      Text(
                                        data.englishTitle,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                          color: heroTextColor,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Positioned(
                                top: 10,
                                right: 10,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.45),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    data.isPro ? 'PRO' : 'FREE',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <String>[
                        data.category,
                        data.size,
                      ]
                          .map(
                            (label) => Chip(
                              label: Text(label),
                              visualDensity: VisualDensity.compact,
                              backgroundColor: colorScheme.surface,
                              side: BorderSide(color: colorScheme.outline),
                              labelStyle: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text(
                          'Styles:',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final style
                                    in TemplateDetailScreen.styleNames)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(style),
                                      selected: _selectedStyle == style,
                                      onSelected: (_) => _pickStyle(style),
                                      selectedColor: _amber.withOpacity(0.2),
                                      backgroundColor: colorScheme.surface,
                                      side: BorderSide(
                                        color: _selectedStyle == style
                                            ? _amber
                                            : colorScheme.outline,
                                      ),
                                      labelStyle: TextStyle(
                                        fontSize: 12,
                                        fontWeight: _selectedStyle == style
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ChoiceChip(
                                  label: const Text('⤨ Shuffle'),
                                  selected: false,
                                  onSelected: (_) => _shuffleStyle(),
                                  backgroundColor: colorScheme.surface,
                                  side: BorderSide(color: colorScheme.outline),
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      data.description,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.55,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (data.related.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Text(
                        'More in this style',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: data.related.take(3).map((related) {
                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: InkWell(
                                onTap: widget.onRelatedTap == null
                                    ? null
                                    : () => widget.onRelatedTap!(related),
                                borderRadius: BorderRadius.circular(12),
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  // Phase E (§7.3 Hero): a related
                                  // thumbnail flies to its own detail.
                                  child: Hero(
                                    tag: 'template-${related.id}',
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(12),
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: <Color>[
                                            related.base,
                                            related.accent,
                                          ],
                                        ),
                                      ),
                                      alignment: Alignment.bottomLeft,
                                      padding: const EdgeInsets.all(8),
                                      child: Text(
                                        related.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: related.accent
                                                      .computeLuminance() >
                                                  0.5
                                              ? QalamDesign.ink
                                              : Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => widget.onUseTemplate(data),
                  style: FilledButton.styleFrom(
                    backgroundColor: _amber,
                    foregroundColor: const Color(0xFF1C1917),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Use this template →',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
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
