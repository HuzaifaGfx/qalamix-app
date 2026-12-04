import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'design_system.dart';

const _amber = Color(0xFFF59E0B);

/// Home / Projects polish widgets — mockup screens ⑳ and ㉑.
///
/// Pure UI. The coordinator wires each widget into the Home and Projects
/// screens; nothing here reads project storage or navigates by itself.
///
/// Wiring sketch (Home screen, where `projects` is the existing
/// `List<DesignProject>` and `thumbnailFor` the existing thumbnail
/// callback from `QalamixHomeScreen`):
///
/// ```dart
/// if (projects.isEmpty) HomeGhostEmptyState(onSeeSample: _openSampleDesign)
/// else ...existing recents, built with RecentProjectCardV3...
/// LearnStrip(onLearnTap: (title) { /* open the @qalamixapp Short */ }),
/// TemplateTeaserCard(projectCount: projects.length, onTap: onOpenTemplates),
/// ```
///
/// Projects screen empty state and search no-results state are used the
/// same way, in place of the existing empty-state builders.

/// "Learn in 30 Seconds" strip — mockup ⑳.
/// Three video cards with a ▶ play badge; tapping one calls [onLearnTap]
/// with the card title. The coordinator wires it to open the matching
/// @qalamixapp YouTube Short.
class LearnStrip extends StatelessWidget {
  const LearnStrip({super.key, required this.onLearnTap});

  final ValueChanged<String> onLearnTap;

  static const List<(String, Color, Color)> _videos = <(String, Color, Color)>[
    ('BG Remove — 30 sec', Color(0xFF0F766E), Color(0xFF134E4A)),
    ('Urdu Font Trick', Color(0xFFBE123C), Color(0xFF881337)),
    ('Making a Status', Color(0xFF2563EB), Color(0xFF1E3A8A)),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              'Learn in 30 Seconds',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const Spacer(),
            Text(
              '@qalamixapp',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 84,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _videos.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final video = _videos[index];
              return InkWell(
                onTap: () => onLearnTap(video.$1),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 148,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[video.$2, video.$3],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.25),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        video.$1,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Amber gradient template teaser — mockup ⑳.
///
/// Shown only when the user has fewer than 2 projects: the widget takes
/// [projectCount] and renders nothing (`SizedBox.shrink`) at 2 or more,
/// so the coordinator can drop it in unconditionally.
class TemplateTeaserCard extends StatelessWidget {
  const TemplateTeaserCard({
    super.key,
    required this.projectCount,
    required this.onTap,
  });

  final int projectCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (projectCount >= 2) return const SizedBox.shrink();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFFF59E0B), Color(0xFFF97316)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.9),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                '✦ TEMPLATE TEASER',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF92400E),
                  letterSpacing: 0.6,
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Make your first design from a template',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: QalamDesign.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              projectCount == 0
                  ? 'No projects yet — try 500+ ready templates →'
                  : 'Only 1 project so far — try 500+ ready templates →',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: QalamDesign.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Recent project card, v3 — mockup ⑳.
///
/// 2-column card: 16:10 thumbnail, name, relative date ("2 hours ago" —
/// pass the already-formatted string; the existing `_relativeDate` in
/// `home_screen.dart` produces it), amber "Continue →" pill.
/// Tap opens the project. Long-press opens a menu: Rename / Duplicate /
/// Export / Delete — each reported through its own callback.
class RecentProjectCardV3 extends StatelessWidget {
  const RecentProjectCardV3({
    super.key,
    this.thumbnailBytes,
    required this.name,
    required this.relativeDate,
    required this.onOpen,
    required this.onRename,
    required this.onDuplicate,
    required this.onExport,
    required this.onDelete,
  });

  /// Thumbnail bytes from the existing `thumbnailFor(project)` callback.
  /// Null → amber gradient placeholder.
  final Uint8List? thumbnailBytes;
  final String name;

  /// Already-formatted relative date, e.g. '2 hours ago', 'Yesterday'.
  final String relativeDate;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  Future<void> _showMenu(BuildContext context) async {
    final position = RelativeRect.fromLTRB(
      MediaQuery.of(context).size.width - 220,
      200,
      16,
      0,
    );
    final choice = await showMenu<String>(
      context: context,
      position: position,
      items: const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'rename',
          child: ListTile(
            leading: Icon(Icons.edit_rounded, size: 18),
            title: Text('Rename'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem<String>(
          value: 'duplicate',
          child: ListTile(
            leading: Icon(Icons.copy_rounded, size: 18),
            title: Text('Duplicate'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem<String>(
          value: 'export',
          child: ListTile(
            leading: Icon(Icons.download_rounded, size: 18),
            title: Text('Export'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          child: ListTile(
            leading:
                Icon(Icons.delete_rounded, size: 18, color: QalamDesign.danger),
            title: Text('Delete', style: TextStyle(color: QalamDesign.danger)),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
      ],
    );
    switch (choice) {
      case 'rename':
        onRename();
      case 'duplicate':
        onDuplicate();
      case 'export':
        onExport();
      case 'delete':
        onDelete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpen,
        onLongPress: () => _showMenu(context),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colorScheme.outline),
            color: colorScheme.surface,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 10,
                child: ClipRRect(
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(16),
                    topRight: Radius.circular(16),
                  ),
                  child: thumbnailBytes != null
                      ? Image.memory(
                          thumbnailBytes!,
                          fit: BoxFit.cover,
                          width: double.infinity,
                          height: double.infinity,
                          cacheWidth: 1080,
                          cacheHeight: 675,
                        )
                      : Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: <Color>[
                                Color(0xFFFDE68A),
                                Color(0xFFF59E0B),
                              ],
                            ),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.image_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            relativeDate,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: _amber.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Continue →',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: QalamDesign.accentText(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Home empty state — mockup ㉑.
///
/// Dashed amber border ghost card: "Your first design will appear here",
/// "Not sure where to start? Learn by looking at a ready-made sample.",
/// and a "See a sample design →" button.
class HomeGhostEmptyState extends StatelessWidget {
  const HomeGhostEmptyState({super.key, required this.onSeeSample});

  final VoidCallback onSeeSample;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _amber.withOpacity(0.7),
          width: 1.5,
        ),
        color: _amber.withOpacity(0.06),
      ),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _amber.withOpacity(0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.grid_view_rounded,
              color: QalamDesign.accentText(context),
              size: 24,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Your first design will appear here',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Not sure where to start? Learn by looking at a ready-made sample.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: onSeeSample,
            style: FilledButton.styleFrom(
              backgroundColor: _amber,
              foregroundColor: const Color(0xFF1C1917),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            child: const Text(
              'See a sample design →',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

/// Projects empty state — mockup ㉑.
///
/// "No projects yet", "Every design you make will be saved here — never
/// lost inside your phone.", and a "＋ New project" button.
class ProjectsEmptyState extends StatelessWidget {
  const ProjectsEmptyState({super.key, required this.onNewProject});

  final VoidCallback onNewProject;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        children: [
          Icon(
            Icons.folder_open_rounded,
            size: 40,
            color: colorScheme.onSurfaceVariant.withOpacity(0.6),
          ),
          const SizedBox(height: 12),
          const Text(
            'No projects yet',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Every design you make will be saved here — never lost inside your phone.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onNewProject,
            style: FilledButton.styleFrom(
              backgroundColor: _amber,
              foregroundColor: const Color(0xFF1C1917),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            child: const Text(
              '＋ New project',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

/// Search no-results state — mockup ⑮.
///
/// "No results for \"<query>\"", a hint line, a "Clear search" button and
/// shortcut chips (Jummah / Birthday / Sale). Tapping a chip reports the
/// shortcut text via [onShortcutTap] so the coordinator can run that
/// search.
class SearchNoResultsState extends StatelessWidget {
  const SearchNoResultsState({
    super.key,
    required this.query,
    required this.onClearSearch,
    required this.onShortcutTap,
  });

  final String query;
  final VoidCallback onClearSearch;
  final ValueChanged<String> onShortcutTap;

  static const List<String> shortcuts = <String>[
    'Jummah',
    'Birthday',
    'Sale',
  ];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(
        children: [
          Icon(
            Icons.search_rounded,
            size: 44,
            color: colorScheme.onSurfaceVariant.withOpacity(0.55),
          ),
          const SizedBox(height: 12),
          Text(
            'No results for "$query"',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Check the spelling, or try the popular categories below.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onClearSearch,
            style: FilledButton.styleFrom(
              backgroundColor: _amber,
              foregroundColor: const Color(0xFF1C1917),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            child: const Text(
              'Clear search',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: shortcuts
                .map(
                  (shortcut) => ActionChip(
                    label: Text(shortcut),
                    onPressed: () => onShortcutTap(shortcut),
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
        ],
      ),
    );
  }
}

/// Autosave line for the editor top bar — mockup ⑩.
///
/// Takes the text as-is ("✓ Saved • 2 min ago") so the coordinator owns
/// the timing; the widget only styles it like the mockup.
class AutosaveLine extends StatelessWidget {
  const AutosaveLine({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}
