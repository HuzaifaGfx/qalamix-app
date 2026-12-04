/// Create chooser bottom sheet (mockup fix #5, screen ㉓).
///
/// Opens from the + Create button on Home instead of jumping blindly into
/// the editor. Five tiles (Photo / Template / Collage / Blank colour
/// background / Scan), a size row (9:16 / 1:1 / 4:5 / A4), and a My Projects
/// recents row for continuing old work.
///
/// The sheet reports choices only — it does NOT implement the flows behind
/// the options. The coordinator owns them (photo picker, template browser,
/// [CollageScreen], blank canvas, document scanner).
///
/// Wiring (coordinator):
/// ```dart
/// showCreateChooser(
///   context,
///   recents: recentProjects, // List<RecentProject>
///   onChoose: (choice, size) => startCreateFlow(choice, size),
///   onOpenRecent: (project) => openProject(project.id),
/// )
/// ```
library;

import 'package:flutter/material.dart';

import 'design_system.dart';

/// The six creation entry points on the sheet.
enum CreateChoice { photo, template, collage, blankColour, scan, paper }

String _choiceTitle(CreateChoice choice) {
  switch (choice) {
    case CreateChoice.photo:
      return 'Photo';
    case CreateChoice.template:
      return 'Template';
    case CreateChoice.collage:
      return 'Collage';
    case CreateChoice.blankColour:
      return 'Blank colour';
    case CreateChoice.scan:
      return 'Scan';
    case CreateChoice.paper:
      return 'Paper';
  }
}

String _choiceSubtitle(CreateChoice choice) {
  switch (choice) {
    case CreateChoice.photo:
      return 'Edit a photo';
    case CreateChoice.template:
      return '500+ ready designs';
    case CreateChoice.collage:
      return '2–4 photos, one frame';
    case CreateChoice.blankColour:
      return 'Start from a colour';
    case CreateChoice.scan:
      return 'Document → PDF (Docs Tools)';
    case CreateChoice.paper:
      return 'Make an exam paper';
  }
}

IconData _choiceIcon(CreateChoice choice) {
  switch (choice) {
    case CreateChoice.photo:
      return Icons.image;
    case CreateChoice.template:
      return Icons.dashboard;
    case CreateChoice.collage:
      return Icons.grid_view;
    case CreateChoice.blankColour:
      return Icons.format_paint;
    case CreateChoice.scan:
      return Icons.document_scanner;
    case CreateChoice.paper:
      return Icons.quiz_outlined;
  }
}

/// One row in the My Projects recents strip. The coordinator maps real
/// projects onto this (colour is a placeholder swatch until thumbnails land).
class RecentProject {
  const RecentProject({
    required this.id,
    required this.name,
    this.color = QalamDesign.accent,
  });

  final String id;
  final String name;
  final Color color;
}

/// Shows the Create chooser as a modal bottom sheet.
Future<void> showCreateChooser(
  BuildContext context, {
  List<RecentProject> recents = const [],
  required void Function(CreateChoice choice, String size) onChoose,
  void Function(RecentProject project)? onOpenRecent,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) {
      return CreateChooserSheet(
        recents: recents,
        onChoose: (choice, size) {
          Navigator.of(context).pop();
          onChoose(choice, size);
        },
        onOpenRecent: onOpenRecent == null
            ? null
            : (project) {
                Navigator.of(context).pop();
                onOpenRecent(project);
              },
      );
    },
  );
}

class CreateChooserSheet extends StatefulWidget {
  const CreateChooserSheet({
    super.key,
    this.recents = const [],
    this.sizes = const ['9:16', '1:1', '4:5', 'A4'],
    this.initialSize = '9:16',
    required this.onChoose,
    this.onOpenRecent,
  });

  final List<RecentProject> recents;

  final List<String> sizes;

  final String initialSize;

  /// Fires when a tile is tapped, with the size selected at that moment.
  final void Function(CreateChoice choice, String size) onChoose;

  /// Fires when a recent project is tapped.
  final void Function(RecentProject project)? onOpenRecent;

  @override
  State<CreateChooserSheet> createState() => _CreateChooserSheetState();
}

class _CreateChooserSheetState extends State<CreateChooserSheet> {
  late String _size;

  @override
  void initState() {
    super.initState();
    _size = widget.initialSize;
  }

  Widget _tile(CreateChoice choice, {bool wide = false}) {
    // Labels are centred with ellipsis so they always sit inside the
    // tile: the old 2.2 aspect grid forced a fixed tile height the
    // content could not meet, so subtitles stuck out below the box.
    final title = Text(
      _choiceTitle(choice),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontSize: 13,
        fontWeight: FontWeight.w800,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
    final subtitle = Text(
      _choiceSubtitle(choice),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontSize: 12,
        color: QalamDesign.muted(context),
      ),
    );
    return InkWell(
      onTap: () => widget.onChoose(choice, _size),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: wide
            ? Row(
                children: [
                  Icon(
                    _choiceIcon(choice),
                    size: 22,
                    color: QalamDesign.accentText(context),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _choiceTitle(choice),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          _choiceSubtitle(choice),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 12,
                            color: QalamDesign.muted(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _choiceIcon(choice),
                    size: 22,
                    color: QalamDesign.accentText(context),
                  ),
                  const SizedBox(height: 8),
                  title,
                  subtitle,
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
              'Create new',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _tile(CreateChoice.photo)),
                const SizedBox(width: 8),
                Expanded(child: _tile(CreateChoice.template)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _tile(CreateChoice.collage)),
                const SizedBox(width: 8),
                Expanded(child: _tile(CreateChoice.blankColour)),
              ],
            ),
            const SizedBox(height: 8),
            _tile(CreateChoice.scan, wide: true),
            const SizedBox(height: 8),
            _tile(CreateChoice.paper, wide: true),
            const SizedBox(height: 16),
            Text(
              'Size — applies to Blank colour',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: QalamDesign.muted(context),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final size in widget.sizes)
                  ChoiceChip(
                    label: Text(size),
                    selected: _size == size,
                    onSelected: (_) => setState(() => _size = size),
                    selectedColor: QalamDesign.accent.withOpacity(0.18),
                    labelStyle: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _size == size
                          ? QalamDesign.accentText(context)
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            if (widget.recents.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'My Projects — Continue',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: QalamDesign.muted(context),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 76,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.recents.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final project = widget.recents[index];
                    return GestureDetector(
                      onTap: () => widget.onOpenRecent?.call(project),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: project.color.withOpacity(0.25),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.design_services,
                              color: project.color,
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            width: 64,
                            child: Text(
                              project.name,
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
            ],
          ],
        ),
      ),
    );
  }
}
