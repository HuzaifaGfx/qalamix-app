/// Background-remover processing / result flow (Track E).
///
/// The mockup has no dedicated screen for this — the feature exists in the
/// app via the server-side AI remover (see `QalamixApi.removeBackground`),
/// so this flow is designed to the mockup's visual language: 20px radius
/// cards, amber #F59E0B accents, PlusJakartaSans (from the app theme),
/// English copy, and the hold-to-compare idea from the mockup's Enhance
/// panel ("Hold to compare — see the original").
///
/// This widget does NOT run the removal. The caller runs the AI
/// remover and passes the bytes in:
/// * [sourceBytes] — the original photo.
/// * [resultBytes] — the transparent-background PNG from
///   `QalamixApi.removeBackground`, or null while it is still being
///   produced / when it failed.
/// * [isProcessing] — true while the caller is waiting on the AI server.
///
/// States:
/// * Processing — progress indicator + "Removing background…" + cancel.
/// * Result — before/after preview on a checkerboard (transparent)
///   background. Press-and-hold shows the original; a "Show original"
///   button does the same on tap.
/// * Error — shown when not processing and [resultBytes] is null, with
///   [errorMessage] plus Retry / Cancel.
///
/// The AI remover cuts out any subject — people, products, logos — not just
/// people. "Save to My stickers" follows the mockup ("auto-cutout →
/// Save to My stickers"); the caller owns the actual sticker save.
///
/// Background finish seam: `lib/ui/bg_finish.dart` provides the
/// edit-background screen. The finish entry point is an optional
/// [backgroundFinishBuilder]: when provided, tapping "Background
/// finish" pushes the screen it builds for the cut-out bytes; when
/// null, the entry point is hidden.

import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Builds the background-finish screen for the given cut-out PNG bytes.
///
/// The coordinator passes the screen from `lib/ui/bg_finish.dart` here,
/// e.g. `(context, bytes) => BgFinishScreen(cutoutBytes: bytes)`.
typedef BgFinishBuilder = Widget Function(
  BuildContext context,
  Uint8List cutoutBytes,
);

/// Background-remover flow: processing, result (hold-to-compare) and
/// actions. All user choices are reported via callbacks only.
class BgRemoverFlow extends StatefulWidget {
  /// Creates the flow. See the file doc comment for the wiring.
  const BgRemoverFlow({
    super.key,
    required this.sourceBytes,
    required this.resultBytes,
    required this.isProcessing,
    this.errorMessage,
    required this.onCancel,
    required this.onUse,
    required this.onSaveSticker,
    required this.onRetry,
    this.backgroundFinishBuilder,
  });

  /// Original photo bytes.
  final Uint8List sourceBytes;

  /// Transparent-background PNG bytes, or null while processing / failed.
  final Uint8List? resultBytes;

  /// True while the caller is still running the AI removal.
  final bool isProcessing;

  /// Message shown in the error state (null gives a generic message).
  final String? errorMessage;

  /// Called when the user cancels (processing or result state).
  final VoidCallback onCancel;

  /// Called when the user taps "Use this photo", with the cut-out bytes.
  final ValueChanged<Uint8List> onUse;

  /// Called when the user taps "Save to My stickers", with the cut-out
  /// bytes. The caller owns the actual sticker save.
  final ValueChanged<Uint8List> onSaveSticker;

  /// Called when the user taps "Retry" (error state or result state).
  final VoidCallback onRetry;

  /// Optional builder for the background-finish screen
  /// (`lib/ui/bg_finish.dart`). Null hides the entry point.
  final BgFinishBuilder? backgroundFinishBuilder;

  @override
  State<BgRemoverFlow> createState() => _BgRemoverFlowState();
}

class _BgRemoverFlowState extends State<BgRemoverFlow> {
  bool _showOriginal = false;

  /// Guards 'Use this photo' / 'Save to My stickers' against a fast
  /// double-tap firing the action twice.
  bool _actionBusy = false;

  void _usePhoto(Uint8List bytes) {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    widget.onUse(bytes);
  }

  void _saveSticker(Uint8List bytes) {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    widget.onSaveSticker(bytes);
  }

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  Color get _amber =>
      _isDark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B);

  Color get _cardBg => _isDark ? const Color(0xFF1E222B) : Colors.white;

  Color get _borderColor =>
      _isDark ? const Color(0xFF2C313C) : const Color(0xFFE7E2D8);

  Color get _subColor =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF57534E);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Remove background',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    if (widget.isProcessing) {
      return _processingView();
    }
    final result = widget.resultBytes;
    if (result == null) {
      return _errorView();
    }
    return _resultView(result);
  }

  Widget _processingView() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            children: <Widget>[
              CircularProgressIndicator(color: _amber),
              const SizedBox(height: 20),
              const Text(
                'Removing background…',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                'AI · Works on any subject',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: _subColor),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        OutlinedButton(
          onPressed: widget.onCancel,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: const Text(
            'Cancel',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _errorView() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _amber.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Icon(
                  Icons.person_off_outlined,
                  size: 28,
                  color: _amber,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Could not remove background',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                widget.errorMessage ??
                    'Something went wrong while removing the background.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: _subColor, height: 1.5),
              ),
              const SizedBox(height: 6),
              Text(
                'AI removes any subject — people, products, logos.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: _subColor, height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: widget.onRetry,
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Retry',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: widget.onCancel,
          child: const Text(
            'Cancel',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _resultView(Uint8List resultBytes) {
    final showingBytes = _showOriginal ? widget.sourceBytes : resultBytes;
    final finishBuilder = widget.backgroundFinishBuilder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: GestureDetector(
            onLongPressStart: (_) {
              setState(() {
                _showOriginal = true;
              });
            },
            onLongPressEnd: (_) {
              setState(() {
                _showOriginal = false;
              });
            },
            onLongPressCancel: () {
              setState(() {
                _showOriginal = false;
              });
            },
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _borderColor),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  CustomPaint(
                    painter: _CheckerboardPainter(
                      light: _isDark
                          ? const Color(0xFF292524)
                          : const Color(0xFFE7E2D8),
                      dark: _isDark ? const Color(0xFF1C1917) : Colors.white,
                    ),
                  ),
                  Center(
                    child: Image.memory(
                      showingBytes,
                      fit: BoxFit.contain,
                      cacheWidth: 1080,
                      cacheHeight: 1440,
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    child: _previewChip(
                      _showOriginal ? 'BEFORE' : 'AFTER',
                    ),
                  ),
                  Positioned(
                    bottom: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: _previewChip(
                        'Hold to compare — see the original',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Background removed — free, on your device.',
                style: TextStyle(fontSize: 14, color: _subColor),
              ),
            ),
            TextButton(
              onPressed: () {
                setState(() {
                  _showOriginal = !_showOriginal;
                });
              },
              child: Text(
                _showOriginal ? 'Show cut-out' : 'Show original',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (finishBuilder != null)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (ctx) => finishBuilder(ctx, resultBytes),
                  ),
                );
              },
              icon: const Icon(Icons.wallpaper_rounded, size: 18),
              label: const Text(
                'Background finish',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        if (finishBuilder != null) const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _actionBusy ? null : () => _usePhoto(resultBytes),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Use this photo',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed:
                _actionBusy ? null : () => _saveSticker(resultBytes),
            icon: const Icon(Icons.celebration_outlined, size: 18),
            label: const Text(
              'Save to My stickers',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            TextButton(
              onPressed: widget.onRetry,
              child: const Text(
                'Retry',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton(
              onPressed: widget.onCancel,
              child: const Text(
                'Cancel',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _previewChip(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.65),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// Checkerboard painter for the transparent-background preview.
class _CheckerboardPainter extends CustomPainter {
  /// Creates a checkerboard painter with the two square colours.
  const _CheckerboardPainter({required this.light, required this.dark});

  /// Colour of the even squares.
  final Color light;

  /// Colour of the odd squares.
  final Color dark;

  static const double _square = 14;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    var row = 0;
    for (var y = 0.0; y < size.height; y += _square, row++) {
      var column = row;
      for (var x = 0.0; x < size.width; x += _square, column++) {
        paint.color = column.isEven ? light : dark;
        canvas.drawRect(
          Rect.fromLTWH(x, y, _square, _square),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CheckerboardPainter oldDelegate) {
    return light != oldDelegate.light || dark != oldDelegate.dark;
  }
}
