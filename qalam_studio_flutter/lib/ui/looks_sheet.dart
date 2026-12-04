/// The single merged Looks sheet (studio simplification, M1 + M2).
///
/// Replaces the pile-up the plan flags: Tab 2's 16 inline presets +
/// `EffectsPanel`'s presets (same values under different names) +
/// Enhance + Adjust, which used to live on three different surfaces.
/// One sheet, three sections:
///
/// * Top — one preset strip, 8 looks, ONE name set (Original, Warm Gold,
///   Vivid Pop, B&W, Vintage, Soft Glow, Golden Hour, Portrait) with the
///   category chips All / Warm / Cool / B&W / Vintage / Film.
/// * Middle — Enhance Auto / Vivid / Soft + Amount slider.
/// * Bottom — Adjust sliders, ONLY the wired ones (Brightness / Contrast /
///   Saturation / Warmth). Highlights / Shadows / Sharpness have no
///   backing field in [FilterSettings] today, so they are NOT shown here
///   — a slider that does nothing is worse than no slider. They come
///   back on 3 Dec when the pixel pipeline supports them.
///
/// Enhance preview honesty (the fix the plan asks for): the Enhance
/// engine (server-side AI, one operation with no mode or
/// strength parameter) is one baked operation with no mode or
/// strength parameter, so the three preview thumbnails CANNOT be three
/// engine runs. They are Adjust-pipeline approximations — and the sheet
/// says so in plain text under the previews. Tapping Apply runs the real
/// AI Enhance through [onApplyEnhance]; picking a mode/amount only
/// reports the choice through [onEnhanceChanged].
///
/// The sheet is UI + value reporting only. It never touches a layer, a
/// file or the engine itself — the coordinator applies what it reports,
/// exactly like `EffectsPanel` / `EnhancePanel` / `AdjustPanel` today.
/// No new packages, no new assets, amber #F59E0B, PlusJakartaSans.
///
/// Wiring — the integration worker calls one function (do NOT wire this
/// sheet into `studio_screen.dart` from here):
///
/// ```dart
/// await showLooksSheet(
///   context,
///   photo: MemoryImage(targetImgBytes), // or FileImage / null
///   initialLookName: _currentLookName, // e.g. 'Warm Gold'
///   initialEnhanceMode: EnhanceMode.auto,
///   initialEnhanceAmount: 60,
///   initialAdjustValues: _adjustValues, // Map<String, double>
///   onLookSelected: (look) {
///     _pushUndoSnapshot();
///     setState(() {
///       _currentLookName = look.name;
///       targetImg.filters = look.settings;
///     });
///     _scheduleAutosave();
///   },
///   onEnhanceChanged: (mode, amount) {
///     // live preview choice only — the engine runs on Apply.
///     setState(() => _enhanceChoice = (mode, amount));
///   },
///   onApplyEnhance: (mode, amount) => runEnhance(mode, amount),
///   onAdjustChanged: (values) {
///     setState(() {
///       _adjustValues = values;
///       targetImg.filters = AdjustPanel.toFilterSettings(values);
///     });
///     _scheduleAutosave();
///   },
///   onReset: () {
///     setState(() {
///       _currentLookName = 'Original';
///       _adjustValues = AdjustPanel.defaultValues;
///       targetImg.filters = FilterSettings();
///     });
///     _scheduleAutosave();
///   },
///   // Optional — shows the "Hold to compare" button in the sheet.
///   // Wire it to the studio's compare state (the same flag the canvas
///   // CompareOverlay reads). Omit it and no button is shown.
///   onCompareHoldChanged: (holding) => setState(
///     () => _compareHolding = holding,
///   ),
/// )
/// ```
library;

import 'package:flutter/material.dart';

import '../engine/filter_matrix.dart';
import '../models/design_project.dart';
import 'adjust_panel.dart';
import 'compare_overlay.dart';
import 'design_system.dart';
import 'enhance_panel.dart';
import 'motion.dart';

const _amber = Color(0xFFF59E0B);
const _amberDark = Color(0xFFB45309);

/// One look in the merged preset strip: a name, a category chip and the
/// [FilterSettings] the existing pipeline already applies.
///
/// Values are the merged source of truth — Tab 2's inline presets and
/// `EffectsPanel.presets` carry the same numbers under different names:
/// * 'Warm Gold' here = Tab 2 'Warm Gold' = EffectsPanel 'Warm Glow'.
/// * 'Golden Hour' here = Tab 2 'Golden Hour Silk' = EffectsPanel
///   'Golden Hour'.
/// * 'B&W' here = Tab 2 'Black & White' = EffectsPanel 'Black & White'.
/// * 'Portrait' here = Tab 2 'Portrait Blur' (no EffectsPanel twin).
/// * 'Vivid Pop', 'Vintage', 'Soft Glow' are spelled the same in both.
/// The dropped names (Warm Silk, Cool Blue, Editorial Teal, Studio Noir,
/// Matte Soft, Rosy Haze, Soft Peach, Crisp Clarity) are NOT deleted
/// from the old panels — this sheet just does not offer them. If a user
/// misses one, it can be added back here as a ninth look.
class LookPreset {
  LookPreset({
    required this.name,
    required this.category,
    required this.settings,
    required this.swatch,
  });

  final String name;

  /// 'Warm' | 'B&W' | 'Vintage' | 'Film' ('All' = no filter).
  final String category;

  final FilterSettings settings;

  /// Two colours for the fallback swatch tile (no photo available).
  final (Color, Color) swatch;

  static final List<LookPreset> looks = <LookPreset>[
    LookPreset(
      name: 'Original',
      category: 'All',
      settings: FilterSettings(),
      swatch: (const Color(0xFFE7E5E4), const Color(0xFFA8A29E)),
    ),
    LookPreset(
      name: 'Warm Gold',
      category: 'Warm',
      settings: FilterSettings(
        brightness: 1.04,
        contrast: 1.08,
        saturate: 1.18,
        sepia: 0.22,
      ),
      swatch: (const Color(0xFFFDE68A), const Color(0xFFF97316)),
    ),
    LookPreset(
      name: 'Vivid Pop',
      category: 'Warm',
      settings: FilterSettings(
        brightness: 1.04,
        contrast: 1.16,
        saturate: 1.35,
      ),
      swatch: (const Color(0xFFF97316), const Color(0xFFBE123C)),
    ),
    LookPreset(
      name: 'B&W',
      category: 'B&W',
      settings: FilterSettings(
        brightness: 1.04,
        contrast: 1.22,
        saturate: 0.0,
        blackAndWhite: true,
        grayscale: 1.0,
      ),
      swatch: (const Color(0xFFE7E5E4), const Color(0xFF44403C)),
    ),
    LookPreset(
      name: 'Vintage',
      category: 'Vintage',
      settings: FilterSettings(
        brightness: 0.98,
        contrast: 1.08,
        saturate: 0.84,
        sepia: 0.38,
      ),
      swatch: (const Color(0xFFFEF3C7), const Color(0xFF92400E)),
    ),
    LookPreset(
      name: 'Soft Glow',
      category: 'Film',
      settings: FilterSettings(
        brightness: 1.09,
        contrast: 1.11,
        saturate: 1.24,
        sepia: 0.06,
        softGlow: 68,
        rosyTint: 40,
        skinSmooth: 56,
      ),
      swatch: (const Color(0xFFFEF3C7), const Color(0xFFF59E0B)),
    ),
    LookPreset(
      name: 'Golden Hour',
      category: 'Warm',
      settings: FilterSettings(
        brightness: 1.07,
        contrast: 1.11,
        saturate: 1.26,
        sepia: 0.24,
        softGlow: 42,
        portraitBlur: 26,
      ),
      swatch: (const Color(0xFFF59E0B), const Color(0xFFB45309)),
    ),
    LookPreset(
      name: 'Portrait',
      category: 'Warm',
      settings: FilterSettings(
        brightness: 1.04,
        contrast: 1.12,
        saturate: 1.14,
        sepia: 0.04,
        softGlow: 18,
        rosyTint: 12,
        skinSmooth: 14,
        portraitBlur: 78,
      ),
      swatch: (const Color(0xFFFDE68A), const Color(0xFFF59E0B)),
    ),
  ];

  /// Finds a look by name, falling back to Original for unknown names
  /// (e.g. a look saved before this sheet existed).
  static LookPreset byName(String name) {
    return looks.firstWhere(
      (l) => l.name == name,
      orElse: () => looks.first,
    );
  }
}

/// Category chips shown above the preset strip.
const List<String> lookCategories = <String>[
  'All',
  'Warm',
  'B&W',
  'Vintage',
  'Film',
];

/// The Adjust-pipeline grade behind each Enhance preview thumbnail at
/// Amount 100. Mirrors `EnhancePanel`'s preview grades (same file's
/// private `_previewSettings`). These are APPROXIMATIONS for preview
/// only — the sheet labels them as such, and Apply runs the real
/// AI engine (the old local lift numbers no longer apply).
FilterSettings _enhancePreviewSettings(EnhanceMode mode, double amount) {
  final a = amount / 100;
  switch (mode) {
    case EnhanceMode.auto:
      return FilterSettings(
        brightness: 1 + 0.05 * a,
        contrast: 1 + 0.15 * a,
        saturate: 1 + 0.15 * a,
      );
    case EnhanceMode.vivid:
      return FilterSettings(
        brightness: 1 + 0.02 * a,
        contrast: 1 + 0.20 * a,
        saturate: 1 + 0.40 * a,
      );
    case EnhanceMode.soft:
      return FilterSettings(
        brightness: 1 + 0.08 * a,
        contrast: 1 - 0.05 * a,
        saturate: 1 + 0.05 * a,
      );
  }
}

String _enhanceModeLabel(EnhanceMode mode) {
  switch (mode) {
    case EnhanceMode.auto:
      return 'Auto';
    case EnhanceMode.vivid:
      return 'Vivid';
    case EnhanceMode.soft:
      return 'Soft';
  }
}

/// Opens the Looks sheet. Returns when the sheet is dismissed (Done or
/// swipe-down). All choices are reported live through the callbacks —
/// the sheet itself applies nothing.
Future<void> showLooksSheet(
  BuildContext context, {
  String initialLookName = 'Original',
  ImageProvider? photo,
  EnhanceMode initialEnhanceMode = EnhanceMode.auto,
  double initialEnhanceAmount = 60,
  Map<String, double> initialAdjustValues = const <String, double>{},
  required ValueChanged<LookPreset> onLookSelected,
  required void Function(EnhanceMode mode, double amount) onEnhanceChanged,
  void Function(EnhanceMode mode, double amount)? onApplyEnhance,
  required ValueChanged<Map<String, double>> onAdjustChanged,
  required VoidCallback onReset,
  ValueChanged<bool>? onCompareHoldChanged,
  void Function(String name)? onSaveLook,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => LooksSheet(
      initialLookName: initialLookName,
      photo: photo,
      initialEnhanceMode: initialEnhanceMode,
      initialEnhanceAmount: initialEnhanceAmount,
      initialAdjustValues: initialAdjustValues,
      onLookSelected: onLookSelected,
      onEnhanceChanged: onEnhanceChanged,
      onApplyEnhance: onApplyEnhance,
      onAdjustChanged: onAdjustChanged,
      onReset: onReset,
      onCompareHoldChanged: onCompareHoldChanged,
      onSaveLook: onSaveLook,
    ),
  );
}

/// The Looks sheet itself: presets → Enhance → Adjust → Reset / Done.
class LooksSheet extends StatefulWidget {
  const LooksSheet({
    super.key,
    this.initialLookName = 'Original',
    this.photo,
    this.initialEnhanceMode = EnhanceMode.auto,
    this.initialEnhanceAmount = 60,
    this.initialAdjustValues = const <String, double>{},
    required this.onLookSelected,
    required this.onEnhanceChanged,
    this.onApplyEnhance,
    required this.onAdjustChanged,
    required this.onReset,
    this.onCompareHoldChanged,
    this.onSaveLook,
  });

  final String initialLookName;
  final ImageProvider? photo;
  final EnhanceMode initialEnhanceMode;
  final double initialEnhanceAmount;

  /// Current Adjust values (-100…+100 per key). Only the four wired
  /// keys are shown: brightness, contrast, saturation, warmth.
  final Map<String, double> initialAdjustValues;

  /// Fired live when a look is tapped, with the look's [FilterSettings].
  final ValueChanged<LookPreset> onLookSelected;

  /// Fired live when the Enhance mode or Amount changes (preview choice).
  final void Function(EnhanceMode mode, double amount) onEnhanceChanged;

  /// Runs the real baked Enhance. When null, no Apply button is shown
  /// and the mode/amount choice is reported through [onEnhanceChanged]
  /// only.
  final void Function(EnhanceMode mode, double amount)? onApplyEnhance;

  /// Fired live with the full values map on every Adjust slider move.
  /// Convert with `AdjustPanel.toFilterSettings(values)`.
  final ValueChanged<Map<String, double>> onAdjustChanged;

  /// Fired when Reset is tapped. The coordinator owns the reset (it must
  /// also reset the layer's [FilterSettings] and its own look/enhance
  /// state); the sheet only resets its own local controls.
  final VoidCallback onReset;

  /// Fired while the "Hold to compare" button is held. When null, no
  /// compare button is shown in the sheet.
  final ValueChanged<bool>? onCompareHoldChanged;

  /// Saves the current look under a name (plan R5 — Save as Look returns
  /// with the Looks picker). When null, no "Save current" row is shown
  /// and the Saved section only lists looks saved earlier. The sheet
  /// reloads its Saved list after a save.
  final void Function(String name)? onSaveLook;

  @override
  State<LooksSheet> createState() => _LooksSheetState();
}

class _LooksSheetState extends State<LooksSheet> {
  /// The ONLY Adjust keys this sheet shows — the four wired to
  /// [FilterSettings] via `AdjustPanel.toFilterSettings`. Highlights /
  /// Shadows / Sharpness have no backing field yet and are deliberately
  /// left out (never show a fake slider).
  static const List<String> _adjustKeys = <String>[
    'brightness',
    'contrast',
    'saturation',
    'warmth',
  ];

  String _category = 'All';
  late LookPreset _selectedLook;
  late EnhanceMode _mode;
  late double _amount;
  late Map<String, double> _adjustValues;
  bool _comparing = false;

  /// Saved Looks (W2's real loader, via [SavedLooksStore]) — shown in
  /// the "Saved" section below the preset strip. Empty until a Look is
  /// saved from here or from the old Enhance panel.
  List<SavedLook> _savedLooks = <SavedLook>[];

  @override
  void initState() {
    super.initState();
    _selectedLook = LookPreset.byName(widget.initialLookName);
    _mode = widget.initialEnhanceMode;
    _amount = widget.initialEnhanceAmount.clamp(0.0, 100.0);
    _adjustValues = <String, double>{
      for (final k in _adjustKeys) k: widget.initialAdjustValues[k] ?? 0.0,
    };
    _loadSavedLooks();
  }

  Future<void> _loadSavedLooks() async {
    final list = await SavedLooksStore.list();
    if (mounted) setState(() => _savedLooks = list);
  }

  /// Asks for a Look name, saves through the coordinator, then reloads
  /// the Saved list so the new Look appears immediately.
  Future<void> _askSaveLookName(void Function(String name) onSaveLook) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(
          'Save current as Look',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Look name'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            style: FilledButton.styleFrom(
              backgroundColor: _amber,
              foregroundColor: const Color(0xFF1C1917),
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      onSaveLook(name.trim());
      await _loadSavedLooks();
    }
  }

  List<LookPreset> get _visibleLooks => _category == 'All'
      ? LookPreset.looks
      : LookPreset.looks.where((l) => l.category == _category).toList();

  void _pickLook(LookPreset look) {
    setState(() {
      _selectedLook = look;
    });
    widget.onLookSelected(look);
  }

  void _setMode(EnhanceMode mode) {
    setState(() {
      _mode = mode;
    });
    widget.onEnhanceChanged(_mode, _amount);
  }

  void _setAmount(double value) {
    // Phase E §7.3: detent haptics — a click at off (0) and full (100),
    // never on every tick (the slider has divisions: 100).
    QalamixDetentHaptics.maybeClick(
      previous: _amount,
      next: value,
      detents: const <double>[0, 100],
    );
    setState(() {
      _amount = value;
    });
    widget.onEnhanceChanged(_mode, _amount);
  }

  void _setAdjust(String key, double value) {
    // Phase E §7.3: detent haptics at neutral (0) for Adjust sliders.
    final prev = _adjustValues[key] ?? 0.0;
    QalamixDetentHaptics.maybeClick(
      previous: prev,
      next: value,
      detents: const <double>[0],
    );
    final next = Map<String, double>.of(_adjustValues)..[key] = value;
    setState(() {
      _adjustValues = next;
    });
    widget.onAdjustChanged(next);
  }

  void _reset() {
    setState(() {
      _selectedLook = LookPreset.looks.first;
      _mode = EnhanceMode.auto;
      _amount = 60;
      _adjustValues = <String, double>{
        for (final k in _adjustKeys) k: 0.0,
      };
    });
    widget.onReset();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final onCompareHoldChanged = widget.onCompareHoldChanged;

    return DraggableScrollableSheet(
      initialChildSize: 0.50,
      minChildSize: 0.5,
      maxChildSize: 0.85,
      expand: false,
      builder: (context, scrollController) {
        return Column(
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: colors.outlineVariant,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'Photo Looks',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _reset,
                    child: Text(
                      '↺ Reset',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: QalamDesign.accentText(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                children: <Widget>[
                  _sectionTitle('Preset'),
                  const SizedBox(height: 8),
                  _categoryChips(colors),
                  const SizedBox(height: 10),
                  _presetStrip(colors),
                  _savedSection(colors),
                  const SizedBox(height: 20),
                  _sectionTitle('Enhance'),
                  const SizedBox(height: 8),
                  _enhancePreviews(colors),
                  const SizedBox(height: 6),
                  Text(
                    'Previews are approximations, not Enhance engine runs. '
                    'Apply runs the real Enhance.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _enhanceAmountRow(colors),
                  if (widget.onApplyEnhance != null) ...<Widget>[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () => widget.onApplyEnhance!(_mode, _amount),
                        style: FilledButton.styleFrom(
                          backgroundColor: _amber,
                          foregroundColor: const Color(0xFF1C1917),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'Apply ${_enhanceModeLabel(_mode)} Enhance',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  _sectionTitle('Adjust'),
                  const SizedBox(height: 4),
                  for (final key in _adjustKeys) _adjustRow(key, colors),
                  if (onCompareHoldChanged != null) ...<Widget>[
                    const SizedBox(height: 16),
                    Center(
                      child: HoldToCompareButton(
                        holding: _comparing,
                        onHoldChanged: (holding) {
                          setState(() {
                            _comparing = holding;
                          });
                          onCompareHoldChanged(holding);
                        },
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Hold to see the original photo',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: FilledButton.styleFrom(
                        backgroundColor: _amber,
                        foregroundColor: const Color(0xFF1C1917),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Done',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _sectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w800,
      ),
    );
  }

  Widget _categoryChips(ColorScheme colors) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          for (final category in lookCategories)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(
                  category,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                selected: _category == category,
                selectedColor: _amber,
                labelStyle: TextStyle(
                  color: _category == category
                      ? const Color(0xFF1C1917)
                      : colors.onSurface,
                ),
                backgroundColor: colors.surface,
                side: BorderSide(color: colors.outlineVariant),
                onSelected: (_) {
                  setState(() {
                    _category = category;
                  });
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _presetStrip(ColorScheme colors) {
    final visible = _visibleLooks;
    if (visible.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          'No $categoryLabel looks yet — try All.',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
      );
    }
    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: visible.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final look = visible[index];
          final selected = look.name == _selectedLook.name;
          final Widget thumb;
          if (widget.photo != null) {
            thumb = buildOpticalFilteredImageWidget(
              filters: look.settings,
              childBuilder: () => Image(
                image: widget.photo!,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
              ),
            );
          } else {
            thumb = Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[look.swatch.$1, look.swatch.$2],
                ),
              ),
            );
          }
          return GestureDetector(
            onTap: () => _pickLook(look),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected ? _amber : colors.outlineVariant,
                      width: selected ? 2.5 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: thumb,
                ),
                const SizedBox(height: 4),
                SizedBox(
                  width: 76,
                  child: Text(
                    look.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: selected
                          ? QalamDesign.accentText(context)
                          : colors.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// "Saved" section (Phase 2, M1/M2 — plan R5): Looks the user saved
  /// earlier (W2's real loader) as chips, plus "Save current" when the
  /// coordinator offers it. Hidden entirely when there is nothing saved
  /// and no save callback. Tapping a saved Look applies it exactly like
  /// a built-in preset, through [onLookSelected].
  Widget _savedSection(ColorScheme colors) {
    final onSaveLook = widget.onSaveLook;
    if (onSaveLook == null && _savedLooks.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 16),
        _sectionTitle('Saved'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final saved in _savedLooks)
              ChoiceChip(
                label: Text(saved.name),
                selected: _selectedLook.name == saved.name,
                selectedColor: _amber.withOpacity(0.25),
                onSelected: (_) => _pickLook(LookPreset(
                  name: saved.name,
                  category: 'Saved',
                  settings: saved.filters,
                  swatch: (_amber, _amberDark),
                )),
              ),
            if (onSaveLook != null)
              ActionChip(
                label: const Text('+ Save current'),
                onPressed: () => _askSaveLookName(onSaveLook),
              ),
          ],
        ),
      ],
    );
  }

  String get categoryLabel => _category;

  Widget _enhancePreviews(ColorScheme colors) {
    return Row(
      children: <Widget>[
        for (final mode in EnhanceMode.values)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _enhancePreviewThumb(mode, colors),
            ),
          ),
      ],
    );
  }

  Widget _enhancePreviewThumb(EnhanceMode mode, ColorScheme colors) {
    final selected = _mode == mode;
    final Widget thumb;
    if (widget.photo != null) {
      thumb = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColorFiltered(
          colorFilter: buildLayerColorFilter(
            _enhancePreviewSettings(mode, _amount),
          ),
          child: Image(
            image: widget.photo!,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
          ),
        ),
      );
    } else {
      thumb = Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFFBAE6FD), Color(0xFFFDE68A)],
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.image, color: Colors.black45),
      );
    }
    return GestureDetector(
      onTap: () => _setMode(mode),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            height: 76,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? _amber : colors.outlineVariant,
                width: selected ? 2.5 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: thumb,
          ),
          const SizedBox(height: 4),
          Text(
            '${_enhanceModeLabel(mode)} • Preview',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: selected
                  ? QalamDesign.accentText(context)
                  : colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _enhanceAmountRow(ColorScheme colors) {
    return Row(
      children: <Widget>[
        const Text(
          'Amount',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        Expanded(
          child: Slider(
            value: _amount,
            min: 0,
            max: 100,
            divisions: 100,
            activeColor: _amber,
            onChanged: _setAmount,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '${_amount.round()}%',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _adjustRow(String key, ColorScheme colors) {
    final label = AdjustPanel.labels[key] ?? key;
    final value = _adjustValues[key] ?? 0.0;
    final changed = value.abs() > 0.5;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: changed
                    ? QalamDesign.accentText(context)
                    : colors.onSurface,
              ),
            ),
          ),
          Expanded(
            child: Slider(
              value: value,
              min: -100,
              max: 100,
              divisions: 200,
              activeColor: _amber,
              onChanged: (v) => _setAdjust(key, v),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(
              value == 0
                  ? '0'
                  : (value > 0 ? '+${value.round()}' : '${value.round()}'),
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
