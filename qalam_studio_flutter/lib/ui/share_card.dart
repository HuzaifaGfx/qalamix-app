import 'package:flutter/material.dart';

const _amber = Color(0xFFF59E0B);

/// Before/After share card — mockup screen ⑲.
///
/// A 9:16 card with BEFORE and AFTER halves side by side. The AFTER half
/// carries a toggleable "Made with Qalamix" corner caption (default ON).
/// A switch row under the card flips the caption, and a Share button calls
/// [onShare].
///
/// The coordinator supplies the two halves as widgets — typically the
/// original photo and the edited render (e.g. `Image.memory(bytes)`).
/// This widget never renders or exports anything itself.
///
/// Wiring:
///
/// ```dart
/// BeforeAfterShareCard(
///   before: Image.memory(originalBytes, fit: BoxFit.cover),
///   after: Image.memory(editedBytes, fit: BoxFit.cover),
///   onShare: () => Share.shareXFiles([XFile(shareCardPath)]),
/// )
/// ```
///
/// The caption state is owned by the widget (default ON) and reported via
/// [onCaptionChanged] so the coordinator can bake the same caption into
/// the shared image if it wants to.
class BeforeAfterShareCard extends StatefulWidget {
  const BeforeAfterShareCard({
    super.key,
    required this.before,
    required this.after,
    this.showCaption = true,
    this.onCaptionChanged,
    required this.onShare,
  });

  final Widget before;
  final Widget after;

  /// Caption starts ON, as in the mockup.
  final bool showCaption;

  final ValueChanged<bool>? onCaptionChanged;
  final VoidCallback onShare;

  @override
  State<BeforeAfterShareCard> createState() => _BeforeAfterShareCardState();
}

class _BeforeAfterShareCardState extends State<BeforeAfterShareCard> {
  late bool _showCaption;

  @override
  void initState() {
    super.initState();
    _showCaption = widget.showCaption;
  }

  void _toggle(bool value) {
    setState(() => _showCaption = value);
    widget.onCaptionChanged?.call(value);
  }

  Widget _half({
    required Widget child,
    required String label,
    required bool withCaption,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          top: 8,
          left: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.55),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ),
        if (withCaption)
          Positioned(
            right: 8,
            bottom: 8,
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.55),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                'Made with Qalamix',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AspectRatio(
          aspectRatio: 9 / 16,
          child: Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(16),
                    bottomLeft: Radius.circular(16),
                  ),
                  child: _half(
                    child: widget.before,
                    label: 'BEFORE',
                    withCaption: false,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.only(
                    topRight: Radius.circular(16),
                    bottomRight: Radius.circular(16),
                  ),
                  child: _half(
                    child: widget.after,
                    label: 'AFTER',
                    withCaption: _showCaption,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const Expanded(
              child: Text(
                '"Made with Qalamix" caption',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            Switch(
              value: _showCaption,
              activeColor: _amber,
              onChanged: _toggle,
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: widget.onShare,
            icon: const Icon(Icons.share_rounded, size: 18),
            label: const Text('Share before / after'),
            style: FilledButton.styleFrom(
              backgroundColor: _amber,
              foregroundColor: const Color(0xFF1C1917),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Free forever — no watermark on your design',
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
