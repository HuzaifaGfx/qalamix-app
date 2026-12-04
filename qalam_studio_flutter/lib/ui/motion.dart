// Grade 2 — spring-like motion helpers, stock Flutter only.
//
// No new packages: everything here is built on Flutter's own animation
// primitives (Curve, Cubic, AnimatedScale, PageRouteBuilder). The goal
// is one consistent feel across the app — a soft overshoot on presses
// and pushes, never a stiff linear slide.
//
// Usage:
//   // Press-down bounce on any tappable card or button:
//   SpringScale(onTap: _openEditor, child: MyCard())
//
//   // Push a screen with the standard slide + fade:
//   Navigator.of(context).push(QalamixPageRoute(page: const MyScreen()));
//
//   // Or animate anything else with the shared curves/durations:
//   AnimatedContainer(duration: QalamixSpring.standard, ...)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared spring curves and durations for Qalamix motion.
///
/// The curves are deliberately gentle: a small overshoot that reads as
/// "springy" without the long wobble of [Curves.elasticOut] on full
/// screen transitions.
class QalamixSpring {
  QalamixSpring._();

  /// Bouncy spring with a visible overshoot. Best for small elements
  /// (press feedback, chips, toggles). Based on [Curves.elasticOut],
  /// which settles after a short overshoot.
  static const Curve spring = Curves.elasticOut;

  /// Snappy spring with a single quick overshoot and a fast settle.
  /// Best for buttons, cards, and page transitions. A custom cubic
  /// (overshoot past 1.0, then easing back) — cheaper than elastic
  /// and never wobbles.
  static const Curve springSnappy = Cubic(0.34, 1.4, 0.5, 1);

  /// Soft spring with a barely-there overshoot. Best for large
  /// surfaces (sheets, panels) where a big bounce would feel heavy.
  static const Curve springSoft = Cubic(0.22, 1.15, 0.36, 1);

  /// Quick micro-interaction (press feedback, dots, toggles).
  static const Duration fast = Duration(milliseconds: 200);

  /// Standard screen push / sheet duration.
  static const Duration standard = Duration(milliseconds: 300);

  /// Slow, deliberate motion (onboarding page changes, large reveals).
  static const Duration slow = Duration(milliseconds: 450);
}

/// Press-down scale with a spring back.
///
/// Wraps any child; on press it shrinks to [scale] (default 0.95) and
/// on release springs back with [curve]. Works with any [onTap]
/// handler — it only adds the motion, it does not swallow taps.
/// With [onTap] null the child keeps its own tap handling and only
/// gets the press feedback (outer `onTapDown` fires before the inner
/// gesture wins the arena, so nested InkWells still scale).
///
/// Defaults follow the research plan §7.3 press row: 100–120 ms,
/// `Curves.easeOut`, 1.0 → 0.95.
class SpringScale extends StatefulWidget {
  const SpringScale({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.95,
    this.duration = const Duration(milliseconds: 120),
    this.curve = Curves.easeOut,
  });

  /// The widget that scales on press.
  final Widget child;

  /// Fired on tap, like [GestureDetector.onTap]. Null means the child
  /// still gets press feedback but no tap action.
  final VoidCallback? onTap;

  /// Scale while pressed. 0.95 is a subtle press; go lower (0.92)
  /// only for large hero buttons.
  final double scale;

  /// How long the press-down and the spring-back take.
  final Duration duration;

  /// Curve for the spring-back. Defaults to [QalamixSpring.springSnappy].
  final Curve curve;

  @override
  State<SpringScale> createState() => _SpringScaleState();
}

class _SpringScaleState extends State<SpringScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) {
      setState(() {
        _pressed = value;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: _setPressedFalse,
      child: AnimatedScale(
        scale: _pressed ? widget.scale : 1.0,
        duration: widget.duration,
        curve: widget.curve,
        child: widget.child,
      ),
    );
  }

  void _setPressedFalse() => _setPressed(false);
}

/// Standard Qalamix screen transition: slide in from the right with a
/// fade, ~300ms, spring curve. Use for screen pushes so every route
/// feels the same.
///
/// ```dart
/// Navigator.of(context).push(
///   QalamixPageRoute(page: const TemplatesScreen()),
/// );
/// ```
class QalamixPageRoute<T> extends PageRouteBuilder<T> {
  QalamixPageRoute({
    required Widget page,
    Duration duration = QalamixSpring.standard,
    Curve curve = QalamixSpring.springSoft,
    super.settings,
  }) : super(
          pageBuilder: (_, __, ___) => page,
          transitionDuration: duration,
          reverseTransitionDuration: const Duration(milliseconds: 250),
          transitionsBuilder: (_, animation, __, child) {
            final CurveTween curveTween = CurveTween(curve: curve);
            final Animation<double> curved = animation.drive(curveTween);
            final Animation<Offset> slide = Tween<Offset>(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(curved);
            final Animation<double> fade = Tween<double>(
              begin: 0,
              end: 1,
            ).animate(curved);
            return SlideTransition(
              position: slide,
              child: FadeTransition(
                opacity: fade,
                child: child,
              ),
            );
          },
        );
}

/// Slider detent haptics (research plan §7.3): a light click when a
/// slider crosses a snap point — never on every tick.
///
/// Call from a slider's `onChanged` with the previous and new values;
/// fires [HapticFeedback.selectionClick] at most once per detent per
/// crossing. A detent exactly equal to either endpoint never fires
/// (the value starts there, it does not cross it).
class QalamixDetentHaptics {
  QalamixDetentHaptics._();

  static void maybeClick({
    required double previous,
    required double next,
    required List<double> detents,
  }) {
    if (detents.isEmpty || previous == next) return;
    for (final d in detents) {
      final crossed =
          (previous < d && next >= d) || (previous > d && next <= d);
      if (crossed && previous != d) {
        HapticFeedback.selectionClick();
        return;
      }
    }
  }
}

/// Skeleton shimmer block (research plan §7.3/§7.4): a calm
/// 1000 ms-loop linear-gradient shimmer over a rounded rect, hand
/// built with a translating gradient — no `BackdropFilter`, no blur,
/// no package. Use the same size as the content that will replace it
/// so there is no layout shift when the real content arrives.
class QalamixSkeleton extends StatefulWidget {
  const QalamixSkeleton({
    super.key,
    this.width,
    this.height,
    this.borderRadius = 12,
    this.baseColor,
    this.highlightColor,
  });

  final double? width;
  final double? height;
  final double borderRadius;

  /// Optional overrides. When null the shimmer follows the theme:
  /// warm greys in light mode, stone greys in dark mode (the old
  /// light-only defaults glowed bright grey on a dark screen).
  final Color? baseColor;
  final Color? highlightColor;

  @override
  State<QalamixSkeleton> createState() => _QalamixSkeletonState();
}

class _QalamixSkeletonState extends State<QalamixSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          // The bright band slides left → right across the block once
          // per loop; the gradient itself is linear only (§7.3).
          final x = -1.5 + 3.0 * _controller.value;
          final isDark =
              Theme.of(context).brightness == Brightness.dark;
          final base = widget.baseColor ??
              (isDark
                  ? const Color(0xFF292524)
                  : const Color(0xFFE7E5E4));
          final highlight = widget.highlightColor ??
              (isDark
                  ? const Color(0xFF44403C)
                  : const Color(0xFFF5F5F4));
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment(x, 0),
                end: Alignment(x + 1.0, 0),
                colors: <Color>[base, highlight, base],
                stops: const <double>[0.0, 0.5, 1.0],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One-time staggered entrance (research plan §7.3): fades + slides a
/// grid/list item in on first mount — 250 ms, `Curves.easeOutCubic`,
/// delayed by `index * 40 ms` (stagger 30–50 ms, max ~6 items: callers
/// clamp the index). The animation runs once in `initState`; rebuilds
/// never replay it. For lazily built lists (e.g. `GridView.builder`)
/// pass [onceKey]: the key is remembered process-wide, so an item that
/// scrolls out and back in is never animated twice.
class QalamixStaggeredEntrance extends StatefulWidget {
  const QalamixStaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
    this.onceKey,
  });

  final int index;
  final Widget child;

  /// Process-wide once-key (e.g. a template id). Null = animate on
  /// every first mount of this widget instance.
  final String? onceKey;

  @override
  State<QalamixStaggeredEntrance> createState() =>
      _QalamixStaggeredEntranceState();
}

class _QalamixStaggeredEntranceState extends State<QalamixStaggeredEntrance>
    with SingleTickerProviderStateMixin {
  static final Set<String> _playedKeys = <String>{};

  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<double> _slide;
  late final bool _alreadyPlayed;

  @override
  void initState() {
    super.initState();
    _alreadyPlayed =
        widget.onceKey != null && _playedKeys.contains(widget.onceKey);
    if (widget.onceKey != null) _playedKeys.add(widget.onceKey!);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _opacity = Tween<double>(begin: 0, end: 1).animate(curved);
    _slide = Tween<double>(begin: 8, end: 0).animate(curved);
    final delay = Duration(milliseconds: (widget.index.clamp(0, 5)) * 40);
    Future.delayed(delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Already played (scroll recycling with onceKey): render the child
    // directly, no animation at all.
    if (_alreadyPlayed) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Opacity(
          opacity: _opacity.value,
          child: Transform.translate(
            offset: Offset(0, _slide.value),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}
