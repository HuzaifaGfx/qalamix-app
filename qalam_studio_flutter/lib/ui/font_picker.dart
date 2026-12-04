import 'package:flutter/material.dart';

import 'design_system.dart';
import 'flag_store.dart';

const _amber = Color(0xFFF59E0B);

/// Real Urdu preview text shown in every Urdu font row (mockup ⑫).
const String kUrduFontPreview = 'قلمکس — ڈیزائن آسان';

/// One font in the picker. Only fonts already declared in `pubspec.yaml`
/// (and therefore already bundled in the APK) appear here — no font file
/// is bundled by this widget.
///
/// NOTE: the mockup shows "Nafees Nastaliq" and "Scheherazade" rows. Neither
/// family is in `pubspec.yaml`, so they are deliberately left out. If they
/// are added to the app later, add an entry here — the picker renders any
/// family in this list the same way.
class FontPickerEntry {
  const FontPickerEntry({
    required this.family,
    required this.name,
    required this.category,
    required this.isUrdu,
  });

  /// The `fontFamily` string used in `TextStyle` (must match pubspec).
  final String family;

  /// Display name.
  final String name;

  /// 'Urdu Nastaliq' | 'Urdu Naskh' | 'English Serif' | 'Sans' |
  /// 'Display' | 'Script' | 'Handwriting'
  final String category;

  /// Urdu fonts preview with [kUrduFontPreview]; English fonts preview
  /// with "Qalamix" (Latin glyphs in a Nastaliq face would look wrong).
  final bool isUrdu;

  static const List<FontPickerEntry> all = <FontPickerEntry>[
    // Urdu Nastaliq — bundled, Nastaliq-safe (line-height 2.0, no
    // letter-spacing, see _FontRow).
    FontPickerEntry(
      family: 'NotoNastaliqUrdu',
      name: 'Noto Nastaliq Urdu',
      category: 'Urdu Nastaliq',
      isUrdu: true,
    ),
    FontPickerEntry(
      family: 'Gulzar',
      name: 'Gulzar Nastaliq',
      category: 'Urdu Nastaliq',
      isUrdu: true,
    ),
    // Urdu Naskh / Arabic.
    FontPickerEntry(
      family: 'NotoNaskhArabic',
      name: 'Noto Naskh Arabic',
      category: 'Urdu Naskh',
      isUrdu: true,
    ),
    FontPickerEntry(
      family: 'IBMPlexSansArabicSemiBold',
      name: 'IBM Plex Sans Arabic',
      category: 'Urdu Naskh',
      isUrdu: true,
    ),
    // English Serif.
    FontPickerEntry(
      family: 'PlayfairDisplay',
      name: 'Playfair Display',
      category: 'English Serif',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Lora',
      name: 'Lora',
      category: 'English Serif',
      isUrdu: false,
    ),
    // Sans.
    FontPickerEntry(
      family: 'PlusJakartaSans',
      name: 'Plus Jakarta Sans',
      category: 'Sans',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Montserrat',
      name: 'Montserrat',
      category: 'Sans',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Poppins',
      name: 'Poppins',
      category: 'Sans',
      isUrdu: false,
    ),
    // Display.
    FontPickerEntry(
      family: 'BebasNeue',
      name: 'Bebas Neue',
      category: 'Display',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Oswald',
      name: 'Oswald',
      category: 'Display',
      isUrdu: false,
    ),
    // Script.
    FontPickerEntry(
      family: 'GreatVibes',
      name: 'Great Vibes',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'AlexBrush',
      name: 'Alex Brush',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Allura',
      name: 'Allura',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Sacramento',
      name: 'Sacramento',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Parisienne',
      name: 'Parisienne',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'PinyonScript',
      name: 'Pinyon Script',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Pacifico',
      name: 'Pacifico',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Satisfy',
      name: 'Satisfy',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'DancingScript',
      name: 'Dancing Script',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'MrDafoe',
      name: 'Mr Dafoe',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'Yesteryear',
      name: 'Yesteryear',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'MarckScript',
      name: 'Marck Script',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'HerrVonMuellerhoff',
      name: 'Herr Von Muellerhoff',
      category: 'Script',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'HomemadeApple',
      name: 'Homemade Apple',
      category: 'Script',
      isUrdu: false,
    ),
    // Handwriting.
    FontPickerEntry(
      family: 'Caveat',
      name: 'Caveat',
      category: 'Handwriting',
      isUrdu: false,
    ),
    FontPickerEntry(
      family: 'ReenieBeanie',
      name: 'Reenie Beanie',
      category: 'Handwriting',
      isUrdu: false,
    ),
  ];
}

/// Font picker bottom sheet — mockup screen ⑫.
///
/// Title "Choose a font", ★ Favourites and 🕘 Recent sections first,
/// search field, category chips, and one row per font showing its name
/// rendered IN THAT FONT with the real Urdu preview text
/// "قلمکس — ڈیزائن آسان" (Urdu fonts) or "Qalamix" (Latin fonts).
///
/// Nastaliq-safe rules, applied to every Urdu preview row:
/// * line-height 2.0 (tall Nastaliq glyphs never clip),
/// * NO letter-spacing on Urdu text,
/// * preview text is plain Urdu (U+0600–U+06FF code points), stored as a
///   normal Dart string — no transliteration or shaping hacks.
///
/// Favourites (★ toggle on each row) and recents are persisted with the
/// same flag-file mechanism as `qalamix_true_black.txt`
/// (`qalamix_font_favourites.txt`, `qalamix_font_recent.txt`).
/// Defaults when nothing is stored yet: Noto Nastaliq Urdu and Playfair
/// Display are favourites (as in the mockup).
///
/// Wiring — the coordinator opens it from the Text panel and applies the
/// returned family to the selected text layer:
///
/// ```dart
/// FontPickerSheet.show(
///   context,
///   initialFamily: selectedLayer.fontFamily,
///   onFontSelected: (family) {
///     setState(() => selectedLayer.fontFamily = family);
///     _scheduleAutosave();
///   },
/// );
/// ```
class FontPickerSheet extends StatefulWidget {
  const FontPickerSheet({
    super.key,
    this.initialFamily,
    required this.onFontSelected,
    this.onInstallTap,
    this.applyToAllLabel,
    this.onApplyToAll,
    this.scrollController,
  });

  /// The DraggableScrollableSheet's controller, so dragging the font
  /// list resizes the sheet.
  final ScrollController? scrollController;

  final String? initialFamily;
  final ValueChanged<String> onFontSelected;

  /// Install entry (Phase 2, M4): the one font picker also owns
  /// installing — when provided, an "Install more fonts (.TTF)" row is
  /// shown; tapping it closes the picker and opens the Fonts Library.
  final VoidCallback? onInstallTap;

  /// Quick Fill "Apply Same Font to All" (research plan §4, D3): when
  /// [onApplyToAll] is provided, tapping a font row only SELECTS it —
  /// it does not apply or close. A pinned amber button at the bottom
  /// (label [applyToAllLabel]) applies the selected font to every text
  /// layer through [onApplyToAll] and closes. The old mini font sheet
  /// in the Quick Fill view is gone — this is the one font picker.
  final String? applyToAllLabel;
  final ValueChanged<String>? onApplyToAll;

  static Future<void> show(
    BuildContext context, {
    String? initialFamily,
    required ValueChanged<String> onFontSelected,
    VoidCallback? onInstallTap,
    String? applyToAllLabel,
    ValueChanged<String>? onApplyToAll,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scrollController) => FontPickerSheet(
          initialFamily: initialFamily,
          onFontSelected: onFontSelected,
          onInstallTap: onInstallTap,
          applyToAllLabel: applyToAllLabel,
          onApplyToAll: onApplyToAll,
          scrollController: scrollController,
        ),
      ),
    );
  }

  @override
  State<FontPickerSheet> createState() => _FontPickerSheetState();
}

class _FontPickerSheetState extends State<FontPickerSheet> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static const List<String> _categories = <String>[
    'All',
    'Urdu Nastaliq',
    'Urdu Naskh',
    'English Serif',
    'Sans',
    'Display',
    'Script',
    'Handwriting',
  ];

  static const String _favouritesFile = 'qalamix_font_favourites.txt';
  static const String _recentFile = 'qalamix_font_recent.txt';

  String _category = 'All';
  String _query = '';
  String? _selectedFamily;
  Set<String> _favourites = <String>{};
  List<String> _recent = <String>[];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _selectedFamily = widget.initialFamily;
    _loadStored();
  }

  Future<void> _loadStored() async {
    final favourites = await QalamixFlagStore.readList(_favouritesFile);
    final recent = await QalamixFlagStore.readList(_recentFile);
    if (!mounted) return;
    setState(() {
      _favourites = favourites.isEmpty
          ? <String>{'NotoNastaliqUrdu', 'PlayfairDisplay'}
          : favourites.toSet();
      _recent = recent;
      _loaded = true;
    });
  }

  Future<void> _toggleFavourite(String family) async {
    final next = Set<String>.of(_favourites);
    if (next.contains(family)) {
      next.remove(family);
    } else {
      next.add(family);
    }
    setState(() => _favourites = next);
    await QalamixFlagStore.writeList(_favouritesFile, next.toList());
  }

  Future<void> _pick(FontPickerEntry entry) async {
    final nextRecent = <String>[
      entry.family,
      ..._recent.where((f) => f != entry.family),
    ].take(5).toList();
    setState(() {
      _selectedFamily = entry.family;
      _recent = nextRecent;
    });
    await QalamixFlagStore.writeList(_recentFile, nextRecent);
    // Apply-to-all mode (Quick Fill): a row tap only selects — the
    // pinned button below applies the pick to every text layer.
    if (widget.onApplyToAll != null) return;
    widget.onFontSelected(entry.family);
    if (mounted) Navigator.of(context).pop();
  }

  List<FontPickerEntry> get _filtered {
    final query = _query.trim().toLowerCase();
    return FontPickerEntry.all.where((entry) {
      final matchesCategory = _category == 'All' || entry.category == _category;
      final matchesQuery = query.isEmpty ||
          entry.name.toLowerCase().contains(query) ||
          entry.family.toLowerCase().contains(query);
      return matchesCategory && matchesQuery;
    }).toList();
  }

  List<FontPickerEntry> _entriesFor(List<String> families) {
    final byFamily = <String, FontPickerEntry>{
      for (final e in FontPickerEntry.all) e.family: e,
    };
    return <FontPickerEntry>[
      for (final f in families)
        if (byFamily.containsKey(f)) byFamily[f]!,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final filtered = _filtered;
    final favourites = _entriesFor(_favourites.toList());
    final recent = _entriesFor(_recent);
    final showSections = _loaded && _query.isEmpty && _category == 'All';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        child: Column(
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
            const SizedBox(height: 12),
            const Text(
              'Choose a font',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search fonts…',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 20),
                        tooltip: 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _categories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (context, index) {
                  final category = _categories[index];
                  final selected = category == _category;
                  return ChoiceChip(
                    label: Text(category),
                    selected: selected,
                    onSelected: (_) => setState(() => _category = category),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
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
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                controller: widget.scrollController,
                children: [
                  if (showSections && favourites.isNotEmpty) ...[
                    _sectionLabel('Favourites'),
                    for (final entry in favourites)
                      _FontRow(
                        entry: entry,
                        isSelected: entry.family == _selectedFamily,
                        isFavourite: true,
                        onTap: () => _pick(entry),
                        onToggleFavourite: () => _toggleFavourite(entry.family),
                      ),
                  ],
                  if (showSections && recent.isNotEmpty) ...[
                    _sectionLabel('Recent'),
                    for (final entry in recent)
                      _FontRow(
                        entry: entry,
                        isSelected: entry.family == _selectedFamily,
                        isFavourite: _favourites.contains(entry.family),
                        onTap: () => _pick(entry),
                        onToggleFavourite: () => _toggleFavourite(entry.family),
                      ),
                  ],
                  if (showSections) _sectionLabel('All fonts'),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        'No font found with that name — check the spelling',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    for (final entry in filtered)
                      _FontRow(
                        entry: entry,
                        isSelected: entry.family == _selectedFamily,
                        isFavourite: _favourites.contains(entry.family),
                        onTap: () => _pick(entry),
                        onToggleFavourite: () => _toggleFavourite(entry.family),
                      ),
                  const SizedBox(height: 6),
                  Text(
                    'Nastaliq-safe: line-height 2.0 fixed — Urdu text never '
                    'clips, and every font previews in its own real face.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  // Phase 2 (M4): the one picker owns installing too.
                  if (widget.onInstallTap != null) ...[
                    const SizedBox(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.file_download_outlined,
                          color: QalamDesign.accentText(context)),
                      title: const Text('Install more fonts (.TTF)',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                      subtitle: const Text(
                        'Browse, preview and install Urdu, Arabic & '
                        'English fonts',
                        style: TextStyle(fontSize: 11),
                      ),
                      trailing:
                          const Icon(Icons.chevron_right_rounded, size: 18),
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onInstallTap!();
                      },
                    ),
                  ],
                ],
              ),
            ),
            // Quick Fill apply-to-all mode: the pick above only
            // selects — this pinned button applies it to every text
            // layer and closes.
            if (widget.onApplyToAll != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _amber,
                    foregroundColor: const Color(0xFF1C1917),
                    disabledBackgroundColor: _amber.withOpacity(0.35),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _selectedFamily == null
                      ? null
                      : () {
                          final family = _selectedFamily!;
                          widget.onApplyToAll!(family);
                          Navigator.of(context).pop();
                        },
                  child: Text(
                    widget.applyToAllLabel ?? 'Apply to all text layers',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Pick a font above — it applies to every text layer '
                'on this page.',
                textAlign: TextAlign.center,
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
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _FontRow extends StatelessWidget {
  const _FontRow({
    required this.entry,
    required this.isSelected,
    required this.isFavourite,
    required this.onTap,
    required this.onToggleFavourite,
  });

  final FontPickerEntry entry;
  final bool isSelected;
  final bool isFavourite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavourite;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: isSelected ? Border.all(color: _amber, width: 1.5) : null,
            color: isSelected ? _amber.withOpacity(0.08) : null,
          ),
          child: Row(
            children: [
              IconButton(
                onPressed: onToggleFavourite,
                icon: Icon(
                  isFavourite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: isFavourite ? _amber : colorScheme.onSurfaceVariant,
                  size: 20,
                ),
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 44, minHeight: 44),
                tooltip: isFavourite ? 'Remove from favourites' : 'Favourite',
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.name,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      entry.category,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: entry.isUrdu
                    ? Text(
                        kUrduFontPreview,
                        textDirection: TextDirection.rtl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: entry.family,
                          fontSize: 15,
                          // Nastaliq-safe: tall line-height, NO letter-spacing.
                          height: 2.0,
                        ),
                      )
                    : Text(
                        'Qalamix',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: entry.family,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
