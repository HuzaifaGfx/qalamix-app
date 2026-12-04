// Qalamix design system.
//
// One place for the visual tokens every screen shares, following the
// professional modern UI skill and UI/UX Pro Max (downloaded from
// GitHub, nextlevelbuilder/ui-ux-pro-max-skill): calm editorial style, one accent,
// an 8 point spacing scale, a type scale with a 12 point floor, and
// accessible contrast in both light and dark mode.
//
// The amber brand colour is kept. What changed is how it is used:
// amber is the primary action colour, while text on light surfaces
// uses the darker amber (0xFFB45309) so it still reads at small sizes.
// Muted text is a solid colour, never a low opacity white or black,
// so its contrast stays above 4.5 to 1.
//
// Usage:
//   import 'design_system.dart';
//   Text('Recent Projects', style: QalamDesign.title(context));
//   QalamPrimaryButton(label: 'Create design', onPressed: _create);
//   QalamSectionHeader(title: 'Start a job', onSeeAll: _seeAll);

import 'package:flutter/material.dart';

/// Design tokens for Qalamix. Colours, spacing, radius and type live
/// here so a screen never invents its own values.
class QalamDesign {
  QalamDesign._();

  // Brand accent. Kept from the original theme.
  static const Color accent = Color(0xFFF59E0B);
  static const Color accentDark = Color(0xFFFBBF24);
  static const Color accentTextLight = Color(0xFFB45309);
  static const Color accentTextDark = Color(0xFFFBBF24);
  static const Color ink = Color(0xFF1C1917);

  // Light mode.
  static const Color lightBackground = Color(0xFFFAFAF9);
  static const Color lightSurface = Colors.white;
  static const Color lightOnSurface = Color(0xFF1C1917);
  static const Color lightMuted = Color(0xFF57534E);
  static const Color lightOutline = Color(0xFFE7E5E4);
  static const Color lightOutlineVariant = Color(0xFFF5F5F4);

  // Dark mode.
  static const Color darkBackground = Color(0xFF0C0A09);
  static const Color darkSurface = Color(0xFF1C1917);
  static const Color darkOnSurface = Color(0xFFFAFAF9);
  static const Color darkMuted = Color(0xFFD6D3D1);
  static const Color darkOutline = Color(0xFF44403C);
  static const Color darkOutlineVariant = Color(0xFF292524);

  // Status colours. Always paired with a label or an icon, never
  // with colour alone.
  static const Color success = Color(0xFF16A34A);
  static const Color warning = Color(0xFFD97706);
  static const Color danger = Color(0xFFDC2626);

  // Spacing, 8 point scale in logical pixels.
  static const double space4 = 4;
  static const double space8 = 8;
  static const double space12 = 12;
  static const double space16 = 16;
  static const double space24 = 24;
  static const double space32 = 32;
  static const double space48 = 48;

  // Radius.
  static const double radiusSmall = 8;
  static const double radiusMedium = 12;
  static const double radiusLarge = 16;
  static const double radiusXLarge = 20;
  static const double radiusPill = 999;

  // Touch targets. Primary actions are 48, secondary targets are
  // at least 44.
  static const double primaryButtonHeight = 48;
  static const double minTouchTarget = 44;

  // Icon sizes. One family, one size per level (UI/UX Pro Max
  // pro-rules: consistent icon sizing, 24 for tile glyphs).
  static const double iconMedium = 24;

  // Type scale. The smallest size in the system is 12, so no label
  // in the app should go below it.
  static TextStyle display(BuildContext context) =>
      Theme.of(context).textTheme.displayLarge!;
  static TextStyle headline(BuildContext context) =>
      Theme.of(context).textTheme.headlineMedium!;
  static TextStyle title(BuildContext context) =>
      Theme.of(context).textTheme.titleLarge!;
  static TextStyle body(BuildContext context) =>
      Theme.of(context).textTheme.bodyLarge!;
  static TextStyle small(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium!;
  static TextStyle caption(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall!;

  /// Muted text in the current theme, at full opacity so its
  /// contrast does not drop below the accessible range.
  static Color muted(BuildContext context) =>
      Theme.of(context).colorScheme.onSurfaceVariant;

  /// The darker amber for small text and links on light surfaces.
  static Color accentText(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? accentTextDark
          : accentTextLight;
}

/// Primary action button. One per screen, 48 pixels tall, radius 12,
/// label names the result. The label is 16 point so it reads at a
/// glance and the button never relies on colour alone.
class QalamPrimaryButton extends StatelessWidget {
  const QalamPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final style = FilledButton.styleFrom(
      minimumSize:
          const Size.fromHeight(QalamDesign.primaryButtonHeight),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(QalamDesign.radiusMedium),
      ),
    );
    final child = icon == null
        ? Text(label)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Text(label),
            ],
          );
    return FilledButton(
      onPressed: onPressed,
      style: style,
      child: child,
    );
  }
}

/// Secondary action button. Same size as the primary button, with a
/// border instead of a fill, so the hierarchy stays clear.
class QalamSecondaryButton extends StatelessWidget {
  const QalamSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final child = icon == null
        ? Text(label)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Text(label),
            ],
          );
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize:
            const Size.fromHeight(QalamDesign.primaryButtonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: RoundedRectangleBorder(
          borderRadius:
              BorderRadius.circular(QalamDesign.radiusMedium),
        ),
      ),
      child: child,
    );
  }
}

/// Section header. Title at 16 point, optional "See all" action at
/// 12 point with generous padding so its touch target is easy to hit.
class QalamSectionHeader extends StatelessWidget {
  const QalamSectionHeader({
    super.key,
    required this.title,
    this.onSeeAll,
  });

  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: QalamDesign.title(context),
          ),
        ),
        if (onSeeAll != null)
          InkWell(
            onTap: onSeeAll,
            borderRadius: BorderRadius.circular(
              QalamDesign.radiusSmall,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 10,
              ),
              child: Text(
                'See all',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: QalamDesign.accentText(context),
                ),
              ),
            ),
          ),
        if (onSeeAll != null)
          Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: colorScheme.onSurfaceVariant,
          ),
      ],
    );
  }
}
