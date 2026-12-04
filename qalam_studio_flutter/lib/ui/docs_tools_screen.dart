import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'design_system.dart';
import 'motion.dart';

const _amber = Color(0xFFF59E0B);

/// Docs Tools hub — the More tab (mockup screen ⑨): "More" header, app
/// identity row with the PRO pill, Docs Tools grid, and the App section
/// (Settings / Theme / Help / About). Pure UI — every row is a callback.
///
/// [onProTap] and [onSettings] are TODO-wired by the coordinator (see the
/// empty handlers passed in `studio_screen.dart`): the ProPaywallScreen
/// and SettingsScreen already exist, they just need to be opened.
///
/// Quick Fill is deliberately NOT here — it lives ONLY inside the
/// Studio now (29 Nov 2026, Huzaifa). The "Scanner" card opens the
/// scans view: the document scanner + the scans of this session
/// (`_scannedPages` in `studio_screen.dart`). There is no separate
/// "My Scans" card — it was removed on 2 Dec 2026 because it
/// duplicated the Scanner entry; the saved-scans list lives in the
/// scans view, which the Scanner card opens.
class QalamixDocsToolsScreen extends StatelessWidget {
  const QalamixDocsToolsScreen({
    super.key,
    required this.onScanner,
    required this.onSignSeal,
    required this.onPaperMaker,
    required this.onProTap,
    required this.onSettings,
    required this.onHelp,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.trueBlackMode,
    required this.onTrueBlackChanged,
  });

  final VoidCallback onScanner;
  final VoidCallback onSignSeal;

  /// Opens Paper Maker (My Papers) — exam papers, BISE-style.
  final VoidCallback onPaperMaker;

  /// Opens the Pro paywall (TODO-wired by the coordinator).
  final VoidCallback onProTap;

  /// Opens the Settings screen (TODO-wired by the coordinator).
  final VoidCallback onSettings;

  /// Opens the Quick Guide.
  final VoidCallback onHelp;

  /// Current theme mode, from the app-level `appThemeMode` notifier.
  final ValueListenable<ThemeMode> themeMode;

  /// Called when the user picks Light / Dark / System.
  final ValueChanged<ThemeMode> onThemeModeChanged;

  /// Current true-black state, from `appTrueBlackMode`.
  final ValueListenable<bool> trueBlackMode;

  /// Called when the user toggles true black.
  final ValueChanged<bool> onTrueBlackChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'More',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.44,
                  color: colorScheme.onSurface,
                ),
              ),
              const Spacer(),
              Container(
                width: 34,
                height: 34,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFF59E0B), Color(0xFF92400E)],
                  ),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.person_rounded,
                  size: 20,
                  color: Color(0xFF1C1917),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  Theme.of(context).brightness == Brightness.dark
                      ? 'assets/images/qalamix_logo_dark.png'
                      : 'assets/images/qalamix_logo.jpg',
                  width: 34,
                  height: 34,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Qalamix',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    Text(
                      'Design editor — Urdu & English',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface.withOpacity(0.6),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: onProTap,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _amber,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'PRO Rs 299',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1C1917),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          _buildSectionLabel(context, 'Docs Tools'),
          const SizedBox(height: 8),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 0.95,
            children: [
              _DocsToolCard(
                icon: Icons.document_scanner_outlined,
                title: 'Scanner',
                description: 'Scan documents & see your scans',
                onTap: onScanner,
              ),
              _DocsToolCard(
                icon: Icons.draw_outlined,
                title: 'Sign & Seal',
                description: 'Add a signature and stamp',
                onTap: onSignSeal,
              ),
              _DocsToolCard(
                icon: Icons.quiz_outlined,
                title: 'Paper Maker',
                description: 'Make exam papers (BISE-style)',
                onTap: onPaperMaker,
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildSectionLabel(context, 'App'),
          const SizedBox(height: 8),
          _buildAppCard(context),
          const SizedBox(height: 12),
          Center(
            child: Text(
              'Sign & Seal and your scanned documents live here now — '
              'nothing is lost, only moved.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface.withOpacity(0.55),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(BuildContext context, String label) {
    final colorScheme = Theme.of(context).colorScheme;
    return Text(
      label.toUpperCase(),
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.95,
        color: colorScheme.onSurface.withOpacity(0.55),
      ),
    );
  }

  Widget _buildAppCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.outline),
      ),
      child: Column(
        children: [
          _AppRow(
            icon: Icons.settings_outlined,
            label: 'Settings',
            onTap: onSettings,
          ),
          Divider(height: 1, color: colorScheme.outline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.brightness_6_outlined,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Theme',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                ValueListenableBuilder<ThemeMode>(
                  valueListenable: themeMode,
                  builder: (context, current, _) {
                    return Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: colorScheme.outline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final entry in <(ThemeMode, String)>[
                            (ThemeMode.light, 'Light'),
                            (ThemeMode.dark, 'Dark'),
                            (ThemeMode.system, 'System'),
                          ])
                            InkWell(
                              onTap: () {
                                if (current != entry.$1) {
                                  onThemeModeChanged(entry.$1);
                                }
                              },
                              borderRadius: BorderRadius.circular(999),
                              // Animated pill (2 Dec 2026): the amber
                              // background and label colour tween over
                              // QalamixSpring.standard instead of snapping.
                              child: AnimatedContainer(
                                duration: QalamixSpring.standard,
                                curve: QalamixSpring.springSnappy,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: current == entry.$1
                                      ? _amber
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: AnimatedDefaultTextStyle(
                                  duration: QalamixSpring.standard,
                                  curve: QalamixSpring.springSnappy,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: current == entry.$1
                                        ? const Color(0xFF1C1917)
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                  child: Text(entry.$2),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colorScheme.outline),
          _AppRow(
            icon: Icons.help_outline_rounded,
            label: 'Help / Quick Guide',
            onTap: onHelp,
          ),
          Divider(height: 1, color: colorScheme.outline),
          _AppRow(
            icon: Icons.info_outline_rounded,
            label: 'About Qalamix',
            onTap: () => _showAboutDialog(context),
          ),
          Divider(height: 1, color: colorScheme.outline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Icon(
                  Icons.contrast,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'True black',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: trueBlackMode,
                  builder: (context, value, _) {
                    return Switch(
                      value: value,
                      activeColor: _amber,
                      onChanged: onTrueBlackChanged,
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAboutDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Qalamix'),
        content: const Text(
          'Design editor app\nVersion 1.0.29+30',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _DocsToolCard extends StatelessWidget {
  const _DocsToolCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colorScheme.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF292524)
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon,
                        size: 22, color: QalamDesign.accentText(context)),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppRow extends StatelessWidget {
  const _AppRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
