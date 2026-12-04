// Grade 2 — hold-to-compare overlay (mockup: Enhance / BG Remover).
//
// The Looks sheet's "Hold to compare" button shows the ORIGINAL photo
// while held; releasing returns to the edited version. After Enhance or
// BG Remover runs, the original is available for compare.
//
// The canvas itself has NO hold gesture any more (29 Nov 2026): the
// old canvas long-press fired while a layer was held still to position
// it, and the original flashed over the canvas mid-drag — Huzaifa
// found it disturbing. Compare lives only in the Looks sheet's Hold
// button now.

import 'dart:async';

import 'package:flutter/material.dart';

/// Hold-to-compare wrapper: while [holding] is true (driven by the
/// Looks sheet's Hold button), [original] is shown; otherwise [edited].
///
/// There is NO canvas gesture any more — the old long-press fired
/// while positioning layers and flashed the original mid-drag, so it
/// was removed (29 Nov 2026). The visible [HoldToCompareButton] is
/// off in the studio; the Looks sheet places its own button.
class CompareOverlay extends StatefulWidget {
  const CompareOverlay({
    super.key,
    required this.edited,
    required this.original,
    this.showHint = false,
    this.hintDuration = const Duration(seconds: 3),
    this.hintText = 'Hold to compare — see the original',
    this.showButton = true,
    this.buttonLabel = 'Hold to compare',
    this.onHoldChanged,
    this.holding,
  });

  /// The edited version — visible normally and after release.
  final Widget edited;

  /// The original version — visible only while holding.
  final Widget original;

  /// Set true right after Enhance / BG Remover runs. The hint pill
  /// then shows for [hintDuration] (3s per the mockup) and fades out
  /// on its own. Set it back to false afterwards, or leave it — the
  /// pill only re-appears when it flips from false to true again.
  final bool showHint;

  /// How long the hint pill stays visible. Defaults to 3 seconds.
  final Duration hintDuration;

  /// Text of the hint pill.
  final String hintText;

  /// Show the visible "Hold to compare" button at the bottom of the
  /// canvas. Defaults to true.
  final bool showButton;

  /// Label of the visible button.
  final String buttonLabel;

  /// Called with true when the user starts holding (original shown)
  /// and false when they release (edited shown again).
  final ValueChanged<bool>? onHoldChanged;

  /// External hold override (studio simplification, Phase 2): when
  /// non-null, the original is shown exactly while this is true,
  /// regardless of the internal long-press / button state — the Looks
  /// sheet's Hold button drives the canvas through it. Null (default)
  /// means the overlay owns its hold state, as before.
  final bool? holding;

  @override
  State<CompareOverlay> createState() => _CompareOverlayState();
}

class _CompareOverlayState extends State<CompareOverlay> {
  bool _holding = false;
  bool _hintVisible = false;
  Timer? _hintTimer;

  @override
  void initState() {
    super.initState();
    _maybeShowHint();
  }

  @override
  void didUpdateWidget(CompareOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showHint && !oldWidget.showHint) {
      _maybeShowHint();
    }
    // The external override ended (e.g. the Looks sheet closed): drop
    // any stale internal hold so the original cannot stick.
    if (oldWidget.holding != null && widget.holding == null) {
      _holding = false;
    }
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    super.dispose();
  }

  /// Shows the hint pill for [CompareOverlay.hintDuration], then hides
  /// it. Calling again while it is visible restarts the timer.
  void _maybeShowHint() {
    if (!widget.showHint) {
      return;
    }
    _hintTimer?.cancel();
    setState(() {
      _hintVisible = true;
    });
    _hintTimer = Timer(widget.hintDuration, () {
      if (mounted) {
        setState(() {
          _hintVisible = false;
        });
      }
    });
  }

  void _setHolding(bool value) {
    if (_holding == value) {
      return;
    }
    setState(() {
      _holding = value;
    });
    widget.onHoldChanged?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    // External override (Looks sheet Hold button) wins while set;
    // otherwise the internal long-press / button state owns the hold.
    final holding = widget.holding ?? _holding;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        widget.edited,
        AnimatedOpacity(
          opacity: holding ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: widget.original,
        ),
        // Hint pill, top-centre, auto-hides after 3 seconds.
        // Kept in the tree so it can fade out instead of vanishing.
        Positioned(
          top: 10,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: _hintVisible ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1917).withOpacity(0.85),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    widget.hintText,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Visible "Hold to compare" button, bottom-centre. This is
        // what makes the feature discoverable — the hint pill alone
        // only appears for 3 seconds after Enhance / BG remover.
        if (widget.showButton)
          Positioned(
            bottom: 12,
            left: 0,
            right: 0,
            child: Center(
              child: HoldToCompareButton(
                label: widget.buttonLabel,
                holding: holding,
                onHoldChanged: _setHolding,
              ),
            ),
          ),
      ],
    );
  }
}

/// A press-and-hold button that shows the original image while held.
///
/// Unlike the canvas long-press, this reacts on pointer-down (no ~500ms
/// long-press delay), so it feels instant. While held it turns amber and
/// reads "Showing original…". Reusable anywhere a compare control is
/// needed — the Looks sheet uses this same widget, wired to the
/// coordinator's compare state through [onHoldChanged].
class HoldToCompareButton extends StatefulWidget {
  const HoldToCompareButton({
    super.key,
    required this.onHoldChanged,
    this.label = 'Hold to compare',
    this.holding = false,
  });

  /// Called with true on press and false on release / cancel.
  final ValueChanged<bool> onHoldChanged;

  /// Label shown when not holding.
  final String label;

  /// Whether the original is currently shown (drives the pressed look).
  /// The parent owns this — it mirrors the value it passed to
  /// [onHoldChanged].
  final bool holding;

  @override
  State<HoldToCompareButton> createState() => _HoldToCompareButtonState();
}

class _HoldToCompareButtonState extends State<HoldToCompareButton> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) {
      return;
    }
    setState(() {
      _pressed = value;
    });
    widget.onHoldChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final bool active = widget.holding || _pressed;
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFFF59E0B)
              : const Color(0xFF1C1917).withOpacity(0.85),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active
                ? const Color(0xFFF59E0B)
                : Colors.white.withOpacity(0.35),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.compare_rounded,
              size: 15,
              color: active ? const Color(0xFF1C1917) : Colors.white,
            ),
            const SizedBox(width: 6),
            Text(
              active ? 'Showing original…' : widget.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: active ? const Color(0xFF1C1917) : Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
