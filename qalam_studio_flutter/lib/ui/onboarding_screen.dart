// Grade 2 — template-first onboarding (mockup screens 16-17).
//
// Replaces the old Quick Guide dialog on first launch: the user picks
// their first design right away instead of only reading. The Quick Guide
// itself is NOT re-enabled here — it stays reachable only from the menu,
// exactly as before.
//
// Wiring (one call, from the app coordinator / home entry point):
//   await OnboardingFlow.showIfNeeded(context, onPick: (pick) {
//     // open the right flow for `pick`, e.g. photo picker for
//     // OnboardingPick.photoEdit, Eid template, status template, ...
//   });
//
// Persistence reuses the app's existing flag mechanism (see main.dart):
// a plain text file in getApplicationDocumentsDirectory(), the same
// approach as `qalamix_true_black.txt` / `qalamix_theme_mode.txt`.
// No new packages, no SharedPreferences.

import 'dart:io';

import 'package:flutter/material.dart';

import 'design_system.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// What the user picked as their first design.
///
/// [blankCanvas] is the "start from a blank canvas" row on screen 2 and
/// [skipped] is the Skip link — both still count as "onboarding done".
enum OnboardingPick {
  photoEdit,
  eidPost,
  whatsappStatus,
  birthdayCard,
  blankCanvas,
  skipped,
}

/// Show-once gate + persistence for the onboarding flow.
///
/// The seen-flag lives in `qalamix_onboarding_seen.txt` next to the
/// other simple flags (`qalamix_true_black.txt`, `qalamix_theme_mode.txt`).
class OnboardingFlow {
  OnboardingFlow._();

  static const String _flagFileName = 'qalamix_onboarding_seen.txt';

  /// True when onboarding has NOT been completed yet.
  ///
  /// Missing file, unreadable file, or anything other than the exact
  /// string `true` all mean "show it" — first launch must never be
  /// blocked by a corrupt flag.
  static Future<bool> shouldShow() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, _flagFileName));
      if (!file.existsSync()) {
        return true;
      }
      return file.readAsStringSync().trim() != 'true';
    } catch (_) {
      return true;
    }
  }

  /// Persist that onboarding was completed (picked or skipped).
  static Future<void> markSeen() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, _flagFileName));
      await file.writeAsString('true');
    } catch (_) {}
  }

  /// Push the onboarding flow if it has not been seen yet.
  ///
  /// Returns true when the flow was shown, false when it was already
  /// seen and nothing was pushed. The [onPick] callback fires when the
  /// user picks a design (or taps Skip / blank canvas) — the caller
  /// opens the matching flow. The seen-flag is written before [onPick]
  /// fires, so the flow never shows twice.
  static Future<bool> showIfNeeded(
    BuildContext context, {
    required ValueChanged<OnboardingPick> onPick,
  }) async {
    if (!await shouldShow()) {
      return false;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        fullscreenDialog: true,
        builder: (_) => OnboardingScreen(onPick: onPick),
      ),
    );
    return true;
  }
}

/// Two-screen template-first onboarding (mockup screens 16-17).
///
/// Screen 1 — Welcome: the original Q + pen-nib logo big, one headline,
/// three benefit rows, amber Continue button, Skip link.
/// Screen 2 — Pick your first design: four tappable cards. Tapping one
/// finishes onboarding and reports the pick through [onPick].
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onPick,
  });

  /// Called exactly once, when the user picks a design, taps the blank
  /// canvas row, or taps Skip. The seen-flag is already written by then.
  final ValueChanged<OnboardingPick> onPick;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _page = 0;
  bool _finished = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finish(OnboardingPick pick) async {
    if (_finished) {
      return;
    }
    _finished = true;
    await OnboardingFlow.markSeen();
    widget.onPick(pick);
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  void _goToPickScreen() {
    _pageController.nextPage(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final ColorScheme colors = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colors.surface,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // Skip link — top corner on both screens, so someone in a
            // hurry is never stopped (mockup 16-17).
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _finish(OnboardingPick.skipped),
                child: Text(
                  'Skip →',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageController,
                onPageChanged: (int index) {
                  setState(() {
                    _page = index;
                  });
                },
                children: <Widget>[
                  _WelcomePage(
                    isDark: isDark,
                    onContinue: _goToPickScreen,
                  ),
                  _PickPage(onPick: _finish),
                ],
              ),
            ),
            // Page dots.
            Padding(
              padding: const EdgeInsets.only(bottom: 16, top: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  _Dot(active: _page == 0),
                  const SizedBox(width: 6),
                  _Dot(active: _page == 1),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: active ? 20 : 7,
      height: 7,
      decoration: BoxDecoration(
        color: active
            ? const Color(0xFFF59E0B)
            : Theme.of(context).colorScheme.outline,
        borderRadius: BorderRadius.circular(999),
      ),
    );
  }
}

/// Screen 1 — Welcome (mockup 16).
class _WelcomePage extends StatelessWidget {
  const _WelcomePage({
    required this.isDark,
    required this.onContinue,
  });

  final bool isDark;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: <Widget>[
          const SizedBox(height: 8),
          // Original Q + pen-nib logo, shown big. Never redesigned.
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              isDark
                  ? 'assets/images/qalamix_logo_dark.png'
                  : 'assets/images/qalamix_logo.jpg',
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Welcome to Qalamix',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.02,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Designing is now super easy — posters, status, cards, '
            'everything in one app, in Urdu and English.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          const _BenefitRow(
            icon: Icons.grid_view_rounded,
            text: '500+ ready templates — change the name, share',
          ),
          const SizedBox(height: 8),
          const _BenefitRow(
            icon: Icons.auto_awesome_rounded,
            text: 'AI Background Remover — completely free',
          ),
          const SizedBox(height: 8),
          const _BenefitRow(
            icon: Icons.font_download_rounded,
            text: 'Urdu Nastaliq fonts — correct and beautiful',
          ),
          const Spacer(),
          // Amber Continue button: radius 14, 13.5px, w800.
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onContinue,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
                foregroundColor: QalamDesign.ink,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                'Continue →',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          const SizedBox(height: 9),
          Text(
            'No account needed • No watermark',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _BenefitRow extends StatelessWidget {
  const _BenefitRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;

    return Row(
      children: <Widget>[
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: const Color(0xFFF59E0B).withOpacity(0.14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, size: 18, color: QalamDesign.accentTextLight),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colors.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

/// Screen 2 — Pick your first design (mockup 17).
class _PickPage extends StatelessWidget {
  const _PickPage({required this.onPick});

  final ValueChanged<OnboardingPick> onPick;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'STEP 2 OF 2',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: QalamDesign.accentTextLight,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Pick your first\ndesign',
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.02,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Tap one — the template opens straight in the editor',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.55,
              physics: const NeverScrollableScrollPhysics(),
              children: <Widget>[
                _PickCard(
                  icon: Icons.photo_library_rounded,
                  title: 'Photo Edit',
                  subtitle: 'Start with your own photo',
                  onTap: () => onPick(OnboardingPick.photoEdit),
                ),
                _PickCard(
                  icon: Icons.nightlight_round,
                  title: 'Eid Post',
                  subtitle: 'A ready Eid design',
                  onTap: () => onPick(OnboardingPick.eidPost),
                ),
                _PickCard(
                  icon: Icons.chat_bubble_rounded,
                  title: 'WhatsApp Status',
                  subtitle: '9:16 — your daily status',
                  onTap: () => onPick(OnboardingPick.whatsappStatus),
                ),
                _PickCard(
                  icon: Icons.cake_rounded,
                  title: 'Birthday Card',
                  subtitle: 'Add a name + photo',
                  onTap: () => onPick(OnboardingPick.birthdayCard),
                ),
              ],
            ),
          ),
          // Template-first, but never forced: blank canvas below.
          InkWell(
            onTap: () => onPick(OnboardingPick.blankCanvas),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12,
              ),
              decoration: BoxDecoration(
                border: Border.all(color: colors.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Or start from a blank canvas',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Choose your own size — Post, Story, A4…',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'This is the template-first way — your first design is '
            'ready on day one.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _PickCard extends StatelessWidget {
  const _PickCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 24, color: QalamDesign.accentTextLight),
            const SizedBox(height: 6),
            Text(
              title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// First-project coach marks (studio simplification, Phase 3).
//
// A 3-step tour shown on the user's FIRST project only — research: 3-step
// tours complete at 72% vs 7-step tours at 16%, so this is deliberately
// kept to three steps and nothing more:
//   1. "Tap to change the photo"
//   2. "Tap to change the text"
//   3. "Tap Export"
//
// Same persistence style as [OnboardingFlow]: a plain text flag file
// (`qalamix_coach_marks_seen.txt`) in the app documents directory, no new
// packages. The tour is a dimmed overlay with one bottom card per step —
// it points at nothing on screen (no anchor geometry is exposed by the
// canvas), so each step names the exact thing to tap instead of drawing
// an arrow at a guessed position.
//
// Wiring (one call, from the coordinator when a project is opened):
//   await CoachMarks.showIfNeeded(context);
// Call it when the studio opens a project the user just created from a
// template or a job entry; it returns false (and shows nothing) once the
// flag is set, so later projects are never interrupted.
// ---------------------------------------------------------------------------

/// Show-once gate + persistence for the first-project coach marks.
class CoachMarks {
  CoachMarks._();

  static const String _flagFileName = 'qalamix_coach_marks_seen.txt';

  /// The three steps, in order. Kept to 3 on purpose (see above).
  static const List<({String title, String body})> steps =
      <({String title, String body})>[
    (
      title: 'Tap to change the photo',
      body: 'Tap any photo on the canvas to swap it for one of yours. '
          'The size and place stay the same.',
    ),
    (
      title: 'Tap to change the text',
      body: 'Tap any text to edit it — font, size and colour are right '
          'there. Type in Roman Urdu and it converts live.',
    ),
    (
      title: 'Tap Export',
      body: 'When it looks right, tap Export at the top right to save '
          'it or share it straight to WhatsApp.',
    ),
  ];

  /// True when the coach marks have NOT been shown yet.
  static Future<bool> shouldShow() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, _flagFileName));
      if (!file.existsSync()) {
        return true;
      }
      return file.readAsStringSync().trim() != 'true';
    } catch (_) {
      return true;
    }
  }

  /// Persist that the coach marks were shown (finished or skipped).
  static Future<void> markSeen() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, _flagFileName));
      await file.writeAsString('true');
    } catch (_) {}
  }

  /// Push the coach-marks overlay if it has not been seen yet.
  ///
  /// Returns true when the overlay was shown, false when it was already
  /// seen and nothing was pushed. The seen-flag is written before the
  /// overlay appears, so the tour never shows twice.
  static Future<bool> showIfNeeded(BuildContext context) async {
    if (!await shouldShow()) {
      return false;
    }
    await markSeen();
    await Navigator.of(context).push<bool>(
      PageRouteBuilder<bool>(
        opaque: false,
        barrierDismissible: false,
        pageBuilder: (_, __, ___) => const CoachMarksOverlay(),
      ),
    );
    return true;
  }
}

/// The coach-marks overlay: dimmed scrim + one bottom card per step,
/// with step dots ("1 of 3"), Next / "Got it" and a Skip link.
class CoachMarksOverlay extends StatefulWidget {
  const CoachMarksOverlay({super.key});

  @override
  State<CoachMarksOverlay> createState() => _CoachMarksOverlayState();
}

class _CoachMarksOverlayState extends State<CoachMarksOverlay> {
  int _step = 0;
  bool _finished = false;

  void _finish() {
    if (_finished) {
      return;
    }
    _finished = true;
    Navigator.of(context).pop(true);
  }

  void _next() {
    if (_step >= CoachMarks.steps.length - 1) {
      _finish();
      return;
    }
    setState(() {
      _step += 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final step = CoachMarks.steps[_step];
    final bool isLast = _step == CoachMarks.steps.length - 1;

    return Scaffold(
      backgroundColor: Colors.black.withOpacity(0.6),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _finish,
                child: const Text(
                  'Skip tour →',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const Spacer(),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'STEP ${_step + 1} OF ${CoachMarks.steps.length}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: QalamDesign.accentTextLight,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    step.title,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.02,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    step.body,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      for (int i = 0; i < CoachMarks.steps.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: _Dot(active: i == _step),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _next,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF59E0B),
                        foregroundColor: QalamDesign.ink,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        isLast ? 'Got it ✓' : 'Next →',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
