/// Collage Maker (mockup fix #2, screen ㉒).
///
/// Layout picker (2 / 3 / 4-photo grids + Freestyle), tappable cells that
/// pick a photo from the gallery with the app's existing call
/// (`ImagePicker().pickImage(source: ImageSource.gallery)` — the same call
/// the studio uses in `_replaceLayerImageKeepingConfig`), a border/gap
/// slider, a ratio row, and a live preview.
///
/// The screen does NOT create a project: it returns the filled cells via
/// [onDone] and the coordinator creates the project (each cell becomes a
/// layer, as the mockup notes). v1 is grid-only for the layout itself;
/// Freestyle lets the user drag the 4 cells freely inside the frame.
///
/// Wiring (coordinator):
/// ```dart
/// CollageScreen(
///   onDone: (cells) => createCollageProject(cells), // coordinator-owned
///   onClose: () => Navigator.of(context).pop(),
/// )
/// ```
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'design_system.dart';

const Color _amber = Color(0xFFF59E0B);

/// One collage cell: the picked photo plus its rect as fractions (0..1) of
/// the collage frame, so the coordinator can place a layer of the same size.
class CollageCell {
  const CollageCell({
    this.imagePath,
    required this.rect,
  });

  /// Gallery path picked with [ImagePicker]; null while the cell is empty.
  final String? imagePath;

  /// Fractional rect inside the collage frame (left/top/width/height 0..1).
  final Rect rect;

  bool get isFilled => imagePath != null;

  CollageCell copyWith({String? imagePath, Rect? rect}) {
    return CollageCell(
      imagePath: imagePath ?? this.imagePath,
      rect: rect ?? this.rect,
    );
  }
}

enum CollageLayout { two, three, four, freestyle }

String _layoutLabel(CollageLayout layout) {
  switch (layout) {
    case CollageLayout.two:
      return '2 photos';
    case CollageLayout.three:
      return '3 photos';
    case CollageLayout.four:
      return '4 photos';
    case CollageLayout.freestyle:
      return 'Freestyle';
  }
}

int _cellCount(CollageLayout layout) {
  switch (layout) {
    case CollageLayout.two:
      return 2;
    case CollageLayout.three:
      return 3;
    case CollageLayout.four:
    case CollageLayout.freestyle:
      return 4;
  }
}

/// Fractional rects for the grid layouts (rows x columns per cell count).
List<Rect> _gridRects(CollageLayout layout) {
  switch (layout) {
    case CollageLayout.two:
      return const [
        Rect.fromLTWH(0, 0, 0.5, 1),
        Rect.fromLTWH(0.5, 0, 0.5, 1),
      ];
    case CollageLayout.three:
      return const [
        Rect.fromLTWH(0, 0, 1, 0.5),
        Rect.fromLTWH(0, 0.5, 0.5, 0.5),
        Rect.fromLTWH(0.5, 0.5, 0.5, 0.5),
      ];
    case CollageLayout.four:
    case CollageLayout.freestyle:
      return const [
        Rect.fromLTWH(0, 0, 0.5, 0.5),
        Rect.fromLTWH(0.5, 0, 0.5, 0.5),
        Rect.fromLTWH(0, 0.5, 0.5, 0.5),
        Rect.fromLTWH(0.5, 0.5, 0.5, 0.5),
      ];
  }
}

/// Starting rects for Freestyle: the same 2x2 grid, slightly inset and
/// overlapping so the user can see the cells are draggable.
List<Rect> _freestyleRects() {
  return const [
    Rect.fromLTWH(0.02, 0.02, 0.52, 0.52),
    Rect.fromLTWH(0.46, 0.06, 0.52, 0.52),
    Rect.fromLTWH(0.06, 0.42, 0.52, 0.52),
    Rect.fromLTWH(0.42, 0.46, 0.52, 0.52),
  ];
}

class CollageScreen extends StatefulWidget {
  const CollageScreen({
    super.key,
    required this.onDone,
    this.onClose,
  });

  /// Called with the filled cells (empty cells are dropped). The
  /// coordinator creates the project — one layer per cell.
  final void Function(List<CollageCell> cells) onDone;

  final VoidCallback? onClose;

  @override
  State<CollageScreen> createState() => _CollageScreenState();
}

class _CollageScreenState extends State<CollageScreen> {
  CollageLayout _layout = CollageLayout.four;
  double _gap = 6;
  String _ratio = '1:1';
  List<String?> _photos = List<String?>.filled(4, null);
  List<Rect> _freestyle = _freestyleRects();

  double get _aspect {
    switch (_ratio) {
      case '9:16':
        return 9 / 16;
      case '4:5':
        return 4 / 5;
      case '1:1':
      default:
        return 1;
    }
  }

  void _setLayout(CollageLayout layout) {
    setState(() {
      _layout = layout;
      final count = _cellCount(layout);
      if (_photos.length != count) {
        final next = List<String?>.filled(count, null);
        for (var i = 0; i < count && i < _photos.length; i++) {
          next[i] = _photos[i];
        }
        _photos = next;
      }
      if (layout == CollageLayout.freestyle) {
        _freestyle = _freestyleRects();
      }
    });
  }

  Future<void> _pickPhoto(int index) async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 92,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _photos[index] = picked.path;
    });
  }

  void _removePhoto(int index) {
    setState(() {
      _photos[index] = null;
    });
  }

  List<CollageCell> _filledCells() {
    final cells = <CollageCell>[];
    final rects =
        _layout == CollageLayout.freestyle ? _freestyle : _gridRects(_layout);
    for (var i = 0; i < _photos.length; i++) {
      final path = _photos[i];
      if (path != null) {
        cells.add(CollageCell(imagePath: path, rect: rects[i]));
      }
    }
    return cells;
  }

  Widget _cellContent(int index) {
    final path = _photos[index];
    if (path == null) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.add,
            size: 26,
            color: QalamDesign.muted(context),
          ),
          const SizedBox(height: 2),
          Text(
            'Tap to add',
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: QalamDesign.muted(context),
            ),
          ),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(File(path),
            fit: BoxFit.cover, cacheWidth: 1080, cacheHeight: 1080),
        Positioned(
          top: 0,
          right: 0,
          child: GestureDetector(
            onTap: () => _removePhoto(index),
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.all(11),
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child:
                    const Icon(Icons.close, size: 14, color: Colors.white),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _gridPreview() {
    final columns = _layout == CollageLayout.two ? 2 : 2;
    final rows = _layout == CollageLayout.three ? 2 : 2;
    return AspectRatio(
      aspectRatio: _aspect,
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        padding: EdgeInsets.all(_gap),
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: _gap,
            crossAxisSpacing: _gap,
            childAspectRatio: _aspect * rows / columns,
          ),
          itemCount: _photos.length,
          itemBuilder: (context, index) {
            return GestureDetector(
              onTap: () => _pickPhoto(index),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: _photos[index] == null
                      ? Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                          style: BorderStyle.solid,
                          width: 1.5,
                        )
                      : null,
                  color: _photos[index] == null
                      ? Theme.of(context).colorScheme.surfaceContainerHighest
                      : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: _cellContent(index),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _freestylePreview() {
    return AspectRatio(
      aspectRatio: _aspect,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          return Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Stack(
              children: [
                for (var i = 0; i < _photos.length; i++)
                  Positioned(
                    left: _freestyle[i].left * size.width,
                    top: _freestyle[i].top * size.height,
                    width: _freestyle[i].width * size.width,
                    height: _freestyle[i].height * size.height,
                    child: GestureDetector(
                      onTap: () => _pickPhoto(i),
                      onPanUpdate: (details) {
                        setState(() {
                          final rect = _freestyle[i];
                          final dx = details.delta.dx / size.width;
                          final dy = details.delta.dy / size.height;
                          _freestyle[i] = Rect.fromLTWH(
                            (rect.left + dx).clamp(
                              0.0,
                              1.0 - rect.width,
                            ),
                            (rect.top + dy).clamp(
                              0.0,
                              1.0 - rect.height,
                            ),
                            rect.width,
                            rect.height,
                          );
                        });
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _amber, width: 1.5),
                          color: _photos[i] == null
                              ? Theme.of(context).colorScheme.surfaceContainerHighest
                              : null,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: _cellContent(i),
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

  Widget _choiceChip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(
        label,
        style: const TextStyle(
          fontFamily: 'PlusJakartaSans',
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: _amber.withOpacity(0.18),
      // Unselected used to be null, which rendered white-on-white
      // in light theme.
      labelStyle: TextStyle(
        color: selected
            ? QalamDesign.accentText(context)
            : QalamDesign.muted(context),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filled = _filledCells().length;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Collage',
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontWeight: FontWeight.w800,
          ),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: widget.onClose ?? () => Navigator.of(context).maybePop(),
        ),
        actions: [
          TextButton(
            onPressed: filled == 0 ? null : () => widget.onDone(_filledCells()),
            child: const Text(
              'Done',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            'Layout',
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
              for (final layout in CollageLayout.values)
                _choiceChip(
                  _layoutLabel(layout),
                  _layout == layout,
                  () => _setLayout(layout),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (_layout == CollageLayout.freestyle)
            _freestylePreview()
          else
            _gridPreview(),
          if (_layout == CollageLayout.freestyle)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Freestyle: drag a cell to move it. Tap a cell to add a photo.',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  color: QalamDesign.muted(context),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Each cell becomes a layer in the Layers panel.',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  color: QalamDesign.muted(context),
                ),
              ),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Text(
                'Border / gap',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Expanded(
                child: Slider(
                  value: _gap,
                  min: 0,
                  max: 20,
                  divisions: 20,
                  label: '${_gap.round()}px',
                  activeColor: _amber,
                  onChanged: (value) => setState(() => _gap = value),
                ),
              ),
              Text(
                '${_gap.round()}px',
                style: const TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final ratio in ['1:1', '9:16', '4:5'])
                _choiceChip(
                  'Ratio $ratio',
                  _ratio == ratio,
                  () => setState(() => _ratio = ratio),
                ),
            ],
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: filled == 0 ? null : () => widget.onDone(_filledCells()),
            style: FilledButton.styleFrom(
              backgroundColor: _amber,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: Text(
              filled == 0
                  ? 'Add a photo to continue'
                  : 'Use collage ($filled photo${filled == 1 ? '' : 's'})',
              style: const TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
