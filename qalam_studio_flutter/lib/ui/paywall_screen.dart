import 'package:flutter/material.dart';

import 'design_system.dart';
import 'flag_store.dart';

const _amber = Color(0xFFF59E0B);

/// Pro paywall — mockup screen ⑱.
///
/// Monthly Rs 299 pre-selected vs Yearly Rs 1,999 "Save 44%", a 7-day free
/// trial with a Day-0 / Day-5 / Day-7 timeline.
///
/// Locked (PRO) — object eraser, premium templates/fonts, premium presets,
/// HD export, ad-free.
/// NEVER locked — background remover, Enhance, basic templates/fonts,
/// watermark-free export. These are listed under "Free forever" so the
/// user sees the free version is not being taken away.
///
/// Gentle exit: the ✕ button does NOT close straight away — it opens the
/// [PaywallExitSheet] ("No worries … Go back / Keep free").
///
/// **No real purchase code, and the CTA never pretends to buy.**
/// Real payments need Play Billing (3 Dec work). Until the coordinator
/// passes `paymentsAvailable: true`, the screen shows an amber banner —
/// "Pro payments open with the Play Store launch — prices below are a
/// preview. Nothing is charged today." — the trial timeline says charging
/// starts only once payments open, and the CTA is DISABLED with the label
/// "Pro opens with the Play Store launch". [onChoosePlan] only fires once
/// payments are available, so no tap can produce a fake purchase
/// SnackBar. The coordinator's current `_onChoosePlan` already answers
/// with an honest "Pro is coming on 3 Dec" note; it needs no change.
///
/// Wiring:
///
/// ```dart
/// // From a locked feature, a crown button, or after the 2nd export:
/// PaywallTriggers.showIfLockedFeature(context);
/// // …or push the screen directly:
/// Navigator.of(context).push(
///   MaterialPageRoute(
///     builder: (_) => ProPaywallScreen(
///       onChoosePlan: (planId) {
///         // TODO (3 Dec): real purchase. For now show a note.
///       },
///     ),
///   ),
/// );
/// ```
class ProPaywallScreen extends StatefulWidget {
  const ProPaywallScreen({
    super.key,
    this.initialPlanId = 'monthly',
    required this.onChoosePlan,
    this.onKeepFree,
    this.paymentsAvailable = false,
  });

  /// 'monthly' (pre-selected, as in the mockup) or 'yearly'.
  final String initialPlanId;

  /// Called with 'monthly' or 'yearly' when the user taps the CTA.
  /// Only fires while [paymentsAvailable] is true — until Play Billing
  /// lands (3 Dec) the CTA is disabled and this never fires.
  final ValueChanged<String> onChoosePlan;

  /// Called when the user leaves via "Keep free" in the exit sheet.
  final VoidCallback? onKeepFree;

  /// True once Play Billing is wired up (3 Dec). False (default) means
  /// the paywall is a pricing preview: banner shown, CTA disabled.
  final bool paymentsAvailable;

  @override
  State<ProPaywallScreen> createState() => _ProPaywallScreenState();
}

class _ProPaywallScreenState extends State<ProPaywallScreen> {
  late String _planId;

  @override
  void initState() {
    super.initState();
    _planId = widget.initialPlanId;
  }

  Future<void> _tryExit() async {
    final keepFree = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => const PaywallExitSheet(),
    );
    if (keepFree == true && mounted) {
      widget.onKeepFree?.call();
      Navigator.of(context).pop();
    }
  }

  Widget _planCard({
    required String id,
    required String title,
    required String price,
    required String sub,
    String? saveBadge,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final selected = _planId == id;
    return InkWell(
      onTap: () => setState(() => _planId = id),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? _amber : colorScheme.outline,
            width: selected ? 2 : 1,
          ),
          color: selected ? _amber.withOpacity(0.08) : null,
        ),
        child: Row(
          children: [
            Radio<String>(
              value: id,
              groupValue: _planId,
              activeColor: _amber,
              onChanged: (v) => setState(() => _planId = v!),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (saveBadge != null) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFF047857),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                saveBadge,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            price,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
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

  Widget _timelineRow(String day, String title, String body) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: _amber,
            shape: BoxShape.circle,
          ),
          child: Text(
            day,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: Color(0xFF1C1917),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$title  ',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  TextSpan(
                    text: body,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _featureRow(IconData icon, String label, {bool free = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon,
              size: 18,
              color: free
                  ? (Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF4ADE80)
                      : const Color(0xFF047857))
                  : QalamDesign.accentText(context)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (free)
            Text(
              'Free forever',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF4ADE80)
                    : const Color(0xFF047857),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: 'Qalamix '),
              TextSpan(
                text: 'PRO',
                style: TextStyle(color: QalamDesign.accentText(context)),
              ),
            ],
          ),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: _tryExit,
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'All PRO templates, fonts and AI tools — with no limits.',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (!widget.paymentsAvailable) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _amber.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Pro payments open with the Play Store launch — '
                    'prices below are a preview. Nothing is charged today.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: QalamDesign.accentText(context),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _planCard(
                id: 'monthly',
                title: 'Monthly',
                price: 'Rs 299',
                sub: 'Every month • cancel anytime',
              ),
              const SizedBox(height: 8),
              _planCard(
                id: 'yearly',
                title: 'Yearly',
                price: 'Rs 1,999',
                sub: 'A full year • only Rs 167 / month',
                saveBadge: 'Save 44%',
              ),
              const SizedBox(height: 16),
              const Text(
                'How the Trial Works',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              _timelineRow('0', 'Today — Day 0', 'All PRO features unlock'),
              const SizedBox(height: 8),
              _timelineRow(
                  '5', 'Day 5', 'Check back before the trial ends'),
              const SizedBox(height: 8),
              _timelineRow(
                '7',
                'Day 7',
                widget.paymentsAvailable
                    ? 'The trial ends — you are charged then, and can cancel before that'
                    : 'The trial ends — charging starts only once payments open',
              ),
              const SizedBox(height: 14),
              const Text(
                'Unlock with PRO',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              _featureRow(Icons.auto_fix_high_rounded, 'Object eraser'),
              _featureRow(Icons.grid_view_rounded, 'Premium templates'),
              _featureRow(Icons.font_download_rounded, 'Premium fonts'),
              _featureRow(
                  Icons.auto_awesome_rounded, 'Premium presets & effects'),
              _featureRow(Icons.hd_rounded, 'HD export'),
              _featureRow(Icons.block_rounded, 'Ad-free'),
              const SizedBox(height: 12),
              const Text(
                'Always free — never locked',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              _featureRow(
                  Icons.remove_circle_outline_rounded, 'Background remover',
                  free: true),
              _featureRow(Icons.auto_fix_high_outlined, 'Enhance', free: true),
              _featureRow(Icons.grid_view_outlined, 'Basic templates & fonts',
                  free: true),
              _featureRow(Icons.verified_outlined, 'Watermark-free export',
                  free: true),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: widget.paymentsAvailable
                      ? () => widget.onChoosePlan(_planId)
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: _amber,
                    foregroundColor: const Color(0xFF1C1917),
                    disabledBackgroundColor:
                        colorScheme.onSurface.withOpacity(0.12),
                    disabledForegroundColor:
                        colorScheme.onSurface.withOpacity(0.5),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    widget.paymentsAvailable
                        ? 'Try free for 7 days'
                        : 'Pro opens with the Play Store launch',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  widget.paymentsAvailable
                      ? 'No charge for 7 days • Cancel anytime'
                      : 'No payment is taken — Pro is not for sale yet',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Gentle exit sheet for the paywall (mockup ⑱).
///
/// Shown instead of closing the paywall outright. Returns `true` from
/// the bottom sheet when the user taps "Keep free", `null` when they tap
/// "Go back".
class PaywallExitSheet extends StatelessWidget {
  const PaywallExitSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.onSurfaceVariant.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'No worries',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'The free version still has plenty — BG Remover and 100+ '
              'templates stay free.',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    style: FilledButton.styleFrom(
                      backgroundColor: _amber,
                      foregroundColor: const Color(0xFF1C1917),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Go back',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Keep free',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the paywall is allowed to appear.
///
/// The paywall NEVER shows on first launch: every trigger below is only
/// called from an explicit user action (tapping a locked feature, the
/// crown, or after an export). There is no launch-time call.
class PaywallTriggers {
  const PaywallTriggers._();

  static const String _exportCountFile = 'qalamix_export_count.txt';

  /// Pushes the paywall. The coordinator wires [onChoosePlan] to the
  /// 3 Dec payment flow; until then it should show a short note.
  /// Pass [paymentsAvailable] true only once Play Billing is wired up —
  /// until then the paywall is a pricing preview with a disabled CTA.
  static Future<String?> show(
    BuildContext context, {
    required ValueChanged<String> onChoosePlan,
    bool paymentsAvailable = false,
  }) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => ProPaywallScreen(
          onChoosePlan: onChoosePlan,
          paymentsAvailable: paymentsAvailable,
        ),
      ),
    );
  }

  /// Call when the user taps a PRO-locked feature (object eraser, a PRO
  /// template/font, a premium preset, HD export). Shows immediately —
  /// this is the value moment.
  static Future<String?> showIfLockedFeature(
    BuildContext context, {
    required ValueChanged<String> onChoosePlan,
    bool paymentsAvailable = false,
  }) {
    return show(
      context,
      onChoosePlan: onChoosePlan,
      paymentsAvailable: paymentsAvailable,
    );
  }

  /// Call when the user taps the PRO crown anywhere in the app.
  static Future<String?> showFromCrown(
    BuildContext context, {
    required ValueChanged<String> onChoosePlan,
    bool paymentsAvailable = false,
  }) {
    return show(
      context,
      onChoosePlan: onChoosePlan,
      paymentsAvailable: paymentsAvailable,
    );
  }

  /// Call after every successful export. The export counter is persisted
  /// with the same flag-file mechanism as `qalamix_true_black.txt`.
  /// Shows the paywall only after the 2nd export (count == 2) — the
  /// first export is never interrupted. Returns true when the paywall
  /// was shown.
  static Future<bool> showAfterExport(
    BuildContext context, {
    required ValueChanged<String> onChoosePlan,
    bool paymentsAvailable = false,
  }) async {
    final count = await QalamixFlagStore.readInt(_exportCountFile);
    final next = count + 1;
    await QalamixFlagStore.writeInt(_exportCountFile, next);
    if (next == 2) {
      await show(
        context,
        onChoosePlan: onChoosePlan,
        paymentsAvailable: paymentsAvailable,
      );
      return true;
    }
    return false;
  }

  /// Reads the persisted export count (for tests / debugging).
  static Future<int> exportCount() =>
      QalamixFlagStore.readInt(_exportCountFile);
}
