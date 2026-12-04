/// Settings screen for Qalamix (Track E).
///
/// The mockup's More > App > Settings row has no detailed screen, so this
/// screen is designed to the mockup's tokens: 22px w800 title, 20px radius
/// cards, 13px rows, amber #F59E0B accents, PlusJakartaSans (from the app
/// theme), English copy.
///
/// Wiring — this screen owns NO storage and changes NO defaults itself.
/// Every row reports through a callback and the coordinator owns the effect:
/// * Appearance — [themeMode] / [trueBlack] are the app-level
///   `appThemeMode` / `appTrueBlackMode` ValueNotifiers from `main.dart`,
///   passed in as listenables (not snapshots) so the rows rebuild live
///   and the toggles animate when the value changes. The coordinator
///   applies a change exactly the way `_buildModernThemeToggle` in
///   `studio_screen.dart` does: `appThemeMode.value = mode;
///   unawaited(saveAppThemeMode(mode));` and for true black
///   `appTrueBlackMode.value = next; unawaited(saveAppTrueBlackMode(next));`
///   (turning true black on while Light is active also switches the theme
///   to Dark — true black only has an effect in dark mode).
///   Before 2 Dec 2026 this screen took plain snapshot values captured
///   when the route was pushed, so a tap changed the setting globally
///   but the Switch thumb / segmented pill in this screen never moved —
///   the toggle looked dead. That is fixed by the listenables below.
///   Margin guides ([marginGuides] / [onMarginGuidesChanged]) live here
///   too — moved from the More sheet on 28 Nov 2026, where normal users
///   never toggled them. The row is hidden when [onMarginGuidesChanged]
///   is null; the coordinator wires it to the studio's `_showGuides`.
///   Margin guides and the export defaults have no app-level notifier,
///   so this screen mirrors them in local state and animates from that.
/// * Export — there is NO persisted export-defaults store in the app today:
///   the export sheet in `studio_screen.dart` starts from PNG / JPG
///   quality 85 on every open, and `_executeExport` takes
///   `format` ('jpg' / 'png') and `jpgQuality` (default 85) per call.
///   [onExportDefaultsChanged] reports the user's pick; the coordinator
///   must add storage on 3 Dec before these settings can take effect.
/// * Storage — thumbnails live in `<docs>/qalamix_thumbs/<id>.png` +
///   `.stamp` and picked images in `<docs>/qalamix_images/` (see
///   `studio_screen.dart`). There is no cache-size API, so the caller
///   measures the cache and passes it as [cacheSizeBytes] (null while it
///   is being measured); [onClearCache] does the actual clearing.
/// * Pro — no paywall exists in the app yet; [onProTap] opens whatever
///   the coordinator wires up (mockup: "Qalamix Pro — Rs 299/month").
/// * About — version comes from `pubspec.yaml` (1.0.29+30 at the time of
///   writing); [onRateTap] / [onShareTap] are coordinator actions.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'design_system.dart';
import 'motion.dart';

/// Image format used for JPG/PNG exports.
///
/// The [code] matches the `format` argument of `_executeExport` in
/// `studio_screen.dart` ('jpg' / 'png').
enum QalamixExportFormat { jpg, png }

/// Extension on [QalamixExportFormat] exposing the export-sheet code.
extension QalamixExportFormatCode on QalamixExportFormat {
  /// 'jpg' or 'png', as `_executeExport` expects.
  String get code => name;
}

/// Export defaults shown in Settings > Export.
///
/// The defaults match the export sheet's per-open values today: PNG
/// format, JPG quality 85. This object is only a value: the screen never
/// stores it, it reports changes via
/// [SettingsScreen.onExportDefaultsChanged].
class ExportDefaults {
  /// Creates export defaults (PNG, JPG quality 85 by default).
  const ExportDefaults({
    this.format = QalamixExportFormat.png,
    this.jpgQuality = 85,
  });

  /// Default image format for exports.
  final QalamixExportFormat format;

  /// JPG quality, 50–100. Only used when [format] is JPG.
  final int jpgQuality;

  /// Returns a copy with the given fields replaced.
  ExportDefaults copyWith({
    QalamixExportFormat? format,
    int? jpgQuality,
  }) {
    return ExportDefaults(
      format: format ?? this.format,
      jpgQuality: jpgQuality ?? this.jpgQuality,
    );
  }
}

/// Full Settings screen: Appearance, Export, Storage, Pro and About.
///
/// All rows are functional through callbacks — there are no dead rows and
/// no fake toggles. Optional rows ([onHelpTap]) are only shown when their
/// callback is provided.
class SettingsScreen extends StatefulWidget {
  /// Creates the Settings screen with the app's current values.
  const SettingsScreen({
    super.key,
    required this.themeMode,
    required this.trueBlack,
    required this.onThemeChanged,
    required this.onTrueBlackChanged,
    this.marginGuides = false,
    this.onMarginGuidesChanged,
    required this.exportDefaults,
    required this.onExportDefaultsChanged,
    required this.cacheSizeBytes,
    required this.onClearCache,
    this.isClearingCache = false,
    this.isPro = false,
    required this.onProTap,
    this.appVersion = '1.0.30+31',
    required this.onRateTap,
    required this.onShareTap,
    this.onHelpTap,
  });

  /// Live theme mode (Light / Dark / System), from the app-level
  /// `appThemeMode` notifier. A listenable, not a snapshot — the rows
  /// below rebuild (and animate) whenever the value changes.
  final ValueListenable<ThemeMode> themeMode;

  /// Live true-black state, from the app-level `appTrueBlackMode`
  /// notifier. Same live pattern as [themeMode].
  final ValueListenable<bool> trueBlack;

  /// Called when the user picks a theme mode.
  final ValueChanged<ThemeMode> onThemeChanged;

  /// Called when the user toggles true black.
  final ValueChanged<bool> onTrueBlackChanged;

  /// Current margin-guides state (safe-margin frame on the canvas).
  /// Defaults to false; the coordinator passes the studio's `_showGuides`.
  final bool marginGuides;

  /// Called when the user toggles margin guides. When null the row is
  /// hidden (same pattern as [onHelpTap]).
  final ValueChanged<bool>? onMarginGuidesChanged;

  /// Current export defaults (format + JPG quality).
  final ExportDefaults exportDefaults;

  /// Called when the user changes an export default.
  final ValueChanged<ExportDefaults> onExportDefaultsChanged;

  /// Measured cache size in bytes, or null while it is being measured.
  final int? cacheSizeBytes;

  /// Called when the user taps "Clear cache".
  final VoidCallback onClearCache;

  /// True while a cache clear is running (button shows a spinner).
  final bool isClearingCache;

  /// True when Pro is active on this device.
  final bool isPro;

  /// Called when the user taps the Qalamix Pro row.
  final VoidCallback onProTap;

  /// App version string shown in About (from `pubspec.yaml`).
  final String appVersion;

  /// Called when the user taps "Rate Qalamix".
  final VoidCallback onRateTap;

  /// Called when the user taps "Share Qalamix".
  final VoidCallback onShareTap;

  /// Called when the user taps "Help / Quick Guide", if provided.
  /// The row is hidden when null.
  final VoidCallback? onHelpTap;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late double _quality;

  /// Local mirror of [SettingsScreen.marginGuides] — the coordinator
  /// only passes a snapshot, so the toggle animates from this state
  /// and reports through [SettingsScreen.onMarginGuidesChanged].
  late bool _marginGuides;

  /// Local mirror of [SettingsScreen.exportDefaults] — same snapshot
  /// reason as [_marginGuides]; the format pill animates from this.
  late ExportDefaults _exportDefaults;

  @override
  void initState() {
    super.initState();
    _quality =
        widget.exportDefaults.jpgQuality.toDouble().clamp(50, 100);
    _marginGuides = widget.marginGuides;
    _exportDefaults = widget.exportDefaults;
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.exportDefaults != oldWidget.exportDefaults) {
      _exportDefaults = widget.exportDefaults;
      _quality =
          widget.exportDefaults.jpgQuality.toDouble().clamp(50, 100);
    }
    if (widget.marginGuides != oldWidget.marginGuides) {
      _marginGuides = widget.marginGuides;
    }
  }

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  Color get _amber =>
      _isDark ? QalamDesign.accentDark : QalamDesign.accent;

  Color get _cardBg => Theme.of(context).colorScheme.surface;

  Color get _borderColor => Theme.of(context).colorScheme.outlineVariant;

  Color get _subColor => Theme.of(context).colorScheme.onSurfaceVariant;

  Color get _tintBg => Theme.of(context).colorScheme.surfaceContainerHighest;

  String _formatBytes(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _confirmClearCache(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear cache?'),
        content: const Text(
          'Project thumbnails and temporary files will be deleted. '
          'Your projects are kept.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Clear cache'),
          ),
        ],
      ),
    );
    if (confirmed == true) widget.onClearCache();
  }

  void _onQualityChanged(double value) {
    setState(() {
      _quality = value;
    });
  }

  void _onQualityChangeEnd(double value) {
    widget.onExportDefaultsChanged(
      _exportDefaults.copyWith(jpgQuality: value.round()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          _sectionLabel('Appearance'),
          _card(
            <Widget>[
              // Live listenable: the pill rebuilds (and animates) when
              // the theme changes, instead of showing the value that
              // was current when this route was pushed.
              ValueListenableBuilder<ThemeMode>(
                valueListenable: widget.themeMode,
                builder: (context, mode, _) => _segmentedRow(
                  <_SegmentOption<ThemeMode>>[
                    _SegmentOption<ThemeMode>(
                      value: ThemeMode.light,
                      icon: Icons.light_mode_rounded,
                      label: 'Light',
                    ),
                    _SegmentOption<ThemeMode>(
                      value: ThemeMode.dark,
                      icon: Icons.dark_mode_rounded,
                      label: 'Dark',
                    ),
                    _SegmentOption<ThemeMode>(
                      value: ThemeMode.system,
                      icon: Icons.settings_brightness_rounded,
                      label: 'System',
                    ),
                  ],
                  selected: mode,
                  onSelected: widget.onThemeChanged,
                ),
              ),
              const SizedBox(height: 4),
              // Live listenable: the Switch thumb slides because the
              // same Switch element receives the new value.
              ValueListenableBuilder<bool>(
                valueListenable: widget.trueBlack,
                builder: (context, trueBlack, _) => _switchRow(
                  icon: Icons.contrast,
                  title: 'True black',
                  subtitle: 'Pure black dark theme. '
                      'Turning it on switches Light to Dark.',
                  value: trueBlack,
                  onChanged: widget.onTrueBlackChanged,
                ),
              ),
              if (widget.onMarginGuidesChanged != null) ...[
                const SizedBox(height: 4),
                _switchRow(
                  icon: Icons.crop_free_rounded,
                  title: 'Margin guides',
                  subtitle: 'Show the safe-margin frame on the canvas.',
                  value: _marginGuides,
                  onChanged: (v) {
                    setState(() => _marginGuides = v);
                    widget.onMarginGuidesChanged!(v);
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
          _sectionLabel('Export'),
          _card(
            <Widget>[
              _segmentedRow(
                <_SegmentOption<QalamixExportFormat>>[
                  _SegmentOption<QalamixExportFormat>(
                    value: QalamixExportFormat.jpg,
                    icon: Icons.image_rounded,
                    label: 'JPG',
                  ),
                  _SegmentOption<QalamixExportFormat>(
                    value: QalamixExportFormat.png,
                    icon: Icons.image_outlined,
                    label: 'PNG',
                  ),
                ],
                selected: _exportDefaults.format,
                onSelected: (format) {
                  setState(() {
                    _exportDefaults =
                        _exportDefaults.copyWith(format: format);
                  });
                  widget.onExportDefaultsChanged(_exportDefaults);
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'JPG quality',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '${_quality.round()}%',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: QalamDesign.accentText(context),
                    ),
                  ),
                ],
              ),
              Slider(
                value: _quality,
                min: 50,
                max: 100,
                divisions: 10,
                label: '${_quality.round()}%',
                activeColor: _amber,
                onChanged: _exportDefaults.format == QalamixExportFormat.jpg
                    ? _onQualityChanged
                    : null,
                onChangeEnd:
                    _exportDefaults.format == QalamixExportFormat.jpg
                        ? _onQualityChangeEnd
                        : null,
              ),
              if (_exportDefaults.format != QalamixExportFormat.jpg)
                Text(
                  'Quality applies to JPG exports only.',
                  style: TextStyle(fontSize: 13, color: _subColor),
                ),
            ],
          ),
          const SizedBox(height: 20),
          _sectionLabel('Storage'),
          _card(
            <Widget>[
              _infoRow(
                icon: Icons.storage_rounded,
                title: 'Cache',
                subtitle: 'Project thumbnails and temporary files.',
                trailing: widget.cacheSizeBytes == null
                    ? 'Calculating…'
                    : _formatBytes(widget.cacheSizeBytes!),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: widget.isClearingCache
                      ? null
                      : () => _confirmClearCache(context),
                  icon: widget.isClearingCache
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline_rounded, size: 18),
                  label: Text(
                    widget.isClearingCache ? 'Clearing…' : 'Clear cache',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _sectionLabel('Pro'),
          _card(
            <Widget>[
              _tapRow(
                icon: Icons.workspace_premium_rounded,
                title: 'Qalamix Pro',
                subtitle: widget.isPro
                    ? 'Pro is active on this device.'
                    : 'Rs 299/month · Multi-size export and more',
                trailing: widget.isPro ? 'Active' : null,
                onTap: widget.onProTap,
              ),
            ],
          ),
          const SizedBox(height: 20),
          _sectionLabel('About'),
          _card(
            <Widget>[
              _infoRow(
                icon: Icons.info_outline_rounded,
                title: 'Qalamix',
                subtitle: 'Design editor — Urdu & English',
                trailing: 'v${widget.appVersion}',
              ),
              const SizedBox(height: 10),
              Text(
                'Qalamix is an offline-first design editor for Urdu and '
                'English — posters, Eid cards, thumbnails, documents and '
                'more, made on your phone.',
                style: TextStyle(fontSize: 13, color: _subColor, height: 1.5),
              ),
              const SizedBox(height: 8),
              _tapRow(
                icon: Icons.star_outline_rounded,
                title: 'Rate Qalamix',
                subtitle: 'Tell us what you think.',
                onTap: widget.onRateTap,
              ),
              _tapRow(
                icon: Icons.share_outlined,
                title: 'Share Qalamix',
                subtitle: 'Send the app to a friend.',
                onTap: widget.onShareTap,
              ),
              if (widget.onHelpTap != null)
                _tapRow(
                  icon: Icons.help_outline_rounded,
                  title: 'Help / Quick Guide',
                  subtitle: 'Learn the basics of Qalamix.',
                  onTap: widget.onHelpTap!,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: _subColor,
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _segmentedRow<T>(
    List<_SegmentOption<T>> options, {
    required T selected,
    required ValueChanged<T> onSelected,
  }) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: _tintBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderColor),
      ),
      child: Row(
        children: <Widget>[
          for (final option in options)
            Expanded(
              child: InkWell(
                onTap: option.value == selected
                    ? null
                    : () => onSelected(option.value),
                borderRadius: BorderRadius.circular(16),
                // Animated pill: the amber background fades/slides in
                // over QalamixSpring.standard instead of snapping.
                // (The 15px icon colour still snaps; the pill and the
                // label are what the eye tracks.)
                child: AnimatedContainer(
                  duration: QalamixSpring.standard,
                  curve: QalamixSpring.springSnappy,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color:
                        option.value == selected ? _amber : Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        option.icon,
                        size: 15,
                        color: option.value == selected
                            ? QalamDesign.ink
                            : _subColor,
                      ),
                      const SizedBox(width: 5),
                      AnimatedDefaultTextStyle(
                        duration: QalamixSpring.standard,
                        curve: QalamixSpring.springSnappy,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: option.value == selected
                              ? QalamDesign.ink
                              : _subColor,
                        ),
                        child: Text(option.label),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _switchRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: <Widget>[
        _rowIcon(icon),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(fontSize: 13, color: _subColor),
              ),
            ],
          ),
        ),
        Switch(
          value: value,
          activeColor: _amber,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _infoRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required String trailing,
  }) {
    return Row(
      children: <Widget>[
        _rowIcon(icon),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(fontSize: 13, color: _subColor),
              ),
            ],
          ),
        ),
        Text(
          trailing,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: _subColor,
          ),
        ),
      ],
    );
  }

  Widget _tapRow({
    required IconData icon,
    required String title,
    required String subtitle,
    String? trailing,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: <Widget>[
            _rowIcon(icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 13, color: _subColor),
                  ),
                ],
              ),
            ),
            if (trailing != null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: _amber.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  trailing,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: QalamDesign.accentText(context),
                  ),
                ),
              ),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: _subColor,
            ),
          ],
        ),
      ),
    );
  }

  Widget _rowIcon(IconData icon) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: _amber.withOpacity(0.16),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 18, color: QalamDesign.accentText(context)),
    );
  }
}

class _SegmentOption<T> {
  const _SegmentOption({
    required this.value,
    required this.icon,
    required this.label,
  });

  final T value;
  final IconData icon;
  final String label;
}
