import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/design_project.dart';
import '../online/qalamix_api.dart';
import 'ai_chat_screen.dart';
import 'design_system.dart';
import 'home_polish.dart';
import 'motion.dart';

/// Grade 1 home screen (mockup screen ① + polish screen ⑳): app top bar,
/// greeting, search, job-first entries, bento grid, recent projects and a
/// Docs Tools entry. Pure UI — every action is a callback.
///
/// Job-first entries (studio simplification, Phase 3 — PhotoRoom pattern):
/// [onShopPhoto], [onEidPost] and [onStatusPost] start a job directly
/// instead of opening the full studio on a blank canvas. Each falls back
/// to an existing flow when the coordinator does not pass it: Shop photo
/// → [onRemoveBackground] (pick a photo, background remover runs,
/// finish strip, Export); Eid post → [onOpenTemplates]; Status →
/// [onCreate]. The coordinator's preferred wiring is:
/// * Shop photo → `_openPhotoWithAiTool(removeBackground: true)`
/// * Eid post → `_useTemplate('eid-post')`
/// * Status → `_createBlankProject(1080, 1920, 'WhatsApp Status')`
///
/// [onFontPicker] opens the FontPickerSheet (wired by the coordinator):
/// pick a font, then open a new project with a sample text layer in it.
class QalamixHomeScreen extends StatelessWidget {
  const QalamixHomeScreen({
    super.key,
    required this.projects,
    required this.thumbnailFor,
    required this.onCreate,
    required this.onRemoveBackground,
    required this.onEnhance,
    required this.onOpenTemplates,
    required this.onUseTemplate,
    required this.onOpenProject,
    required this.onSeeAllProjects,
    required this.onOpenDocsTools,
    required this.onFontPicker,
    required this.onNotificationsTap,
    this.onAccountTap,
    this.accountInitial = 'H',
    this.announcements = const <QalamixAnnouncement>[],
    this.onAnnouncementTap,
    this.onDismissAnnouncement,
    this.onOpenPaperMaker,
    this.onShopPhoto,
    this.onEidPost,
    this.onStatusPost,
    this.onAiChat,
    this.formatRelativeDay,
    this.projectsLoading = false,
    this.onLearnTap,
    this.onSeeSample,
    this.onRenameProject,
    this.onDuplicateProject,
    this.onExportProject,
    this.onDeleteProject,
  });

  final List<DesignProject> projects;
  final Uint8List? Function(DesignProject) thumbnailFor;

  /// Phase E (§7.4 skeleton): while the studio's first async project
  /// load is still running, Home shows skeleton cards in the Recent
  /// Projects grid instead of the empty state (cold start used to flash
  /// "no projects" before the real list popped in).
  final bool projectsLoading;
  final VoidCallback onCreate;
  final VoidCallback onRemoveBackground;
  final VoidCallback onEnhance;
  final VoidCallback onOpenTemplates;
  final ValueChanged<String> onUseTemplate; // template id (unused on Home)
  final ValueChanged<DesignProject> onOpenProject;
  final VoidCallback onSeeAllProjects;
  final VoidCallback onOpenDocsTools;

  /// Opens Paper Maker (My Papers). Null falls back to [onOpenDocsTools].
  final VoidCallback? onOpenPaperMaker;

  final VoidCallback onFontPicker;
  final VoidCallback onNotificationsTap;

  /// Account entry: the avatar opens the login / register / account
  /// screen. Null keeps the avatar decorative (as before).
  final VoidCallback? onAccountTap;

  /// Letter shown in the avatar circle ('H' when logged out, the
  /// user's initial when logged in).
  final String accountInitial;

  /// Latest server announcements. When non-empty the first one is
  /// shown as a banner under the search bar; tap opens the full list.
  final List<QalamixAnnouncement> announcements;

  /// Banner tap — the coordinator opens the announcements sheet.
  final VoidCallback? onAnnouncementTap;

  /// Banner close — the coordinator hides it for this session.
  final VoidCallback? onDismissAnnouncement;

  /// Job-first entries. Null falls back to the existing flows
  /// (see the class doc): Shop photo → [onRemoveBackground],
  /// Eid post → [onOpenTemplates], Status → [onCreate].
  final VoidCallback? onShopPhoto;
  final VoidCallback? onEidPost;
  final VoidCallback? onStatusPost;

  /// Opens AI Chat (chat with the AI assistant, which can also edit
  /// the open design through tools). Null hides the AI Chat tile.
  final VoidCallback? onAiChat;

  /// Formats a project updatedAt (ms) as 'Today' / 'Yesterday' /
  /// '12 Nov'. Falls back to a local formatter when null.
  final String Function(int updatedAtMs)? formatRelativeDay;

  /// "Learn in 30 seconds" strip tap — receives the video title.
  /// Null hides the strip.
  final ValueChanged<String>? onLearnTap;

  /// Ghost empty state "See a sample design →". Null falls back to
  /// [onCreate].
  final VoidCallback? onSeeSample;

  /// Long-press menu on a recent project card.
  final ValueChanged<DesignProject>? onRenameProject;
  final ValueChanged<DesignProject>? onDuplicateProject;
  final ValueChanged<DesignProject>? onExportProject;
  final ValueChanged<DesignProject>? onDeleteProject;

  /// Local relative-day fallback ('Today' / 'Yesterday' / '12 Nov').
  String _relativeDay(int ms) {
    final format = formatRelativeDay;
    if (format != null) return format(ms);
    final now = DateTime.now();
    final date = DateTime.fromMillisecondsSinceEpoch(ms);
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${date.day} ${months[date.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final recent = projects.take(4).toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTopBar(context),
          const SizedBox(height: 12),
          Text(
            'Welcome,',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'What will you design today?',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.42,
              height: 1.15,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 12),
          _buildSearchBar(context),
          if (announcements.isNotEmpty) ...[
            const SizedBox(height: 12),
            _buildAnnouncementBanner(context),
          ],
          const SizedBox(height: 12),
          _buildJobEntries(context),
          const SizedBox(height: 12),
          _buildBentoGrid(context),
          const SizedBox(height: 14),
          _buildSectionHeader(
            context,
            'Recent Projects',
            onSeeAll: onSeeAllProjects,
          ),
          const SizedBox(height: 8),
          if (projectsLoading)
            // Phase E (§7.4): skeleton cards in the exact grid the real
            // projects will use (2 columns, aspect 0.92) — same size as
            // the final cards, so nothing shifts when they arrive.
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.92,
              ),
              itemCount: 4,
              itemBuilder: (context, index) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      child: QalamixSkeleton(
                        width: double.infinity,
                        borderRadius: 16,
                      ),
                    ),
                    const SizedBox(height: 8),
                    QalamixSkeleton(
                      width: 110 - index * 12.0,
                      height: 12,
                      borderRadius: 999,
                    ),
                    const SizedBox(height: 6),
                    const QalamixSkeleton(
                      width: 70,
                      height: 10,
                      borderRadius: 999,
                    ),
                  ],
                );
              },
            )
          else if (recent.isEmpty)
            HomeGhostEmptyState(
              onSeeSample: onSeeSample ?? onCreate,
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.92,
              ),
              itemCount: recent.length,
              itemBuilder: (context, index) {
                final proj = recent[index];
                return SpringScale(
                  child: RecentProjectCardV3(
                    thumbnailBytes: thumbnailFor(proj),
                    name: proj.name,
                    relativeDate: _relativeDay(proj.updatedAt),
                    onOpen: () => onOpenProject(proj),
                    onRename: () => onRenameProject?.call(proj),
                    onDuplicate: () => onDuplicateProject?.call(proj),
                    onExport: () => onExportProject?.call(proj),
                    onDelete: () => onDeleteProject?.call(proj),
                  ),
                );
              },
            ),
          if (recent.isNotEmpty && onLearnTap != null) ...[
            const SizedBox(height: 14),
            LearnStrip(onLearnTap: onLearnTap!),
          ],
          if (!projectsLoading && projects.length < 2) ...[
            const SizedBox(height: 12),
            TemplateTeaserCard(
              projectCount: projects.length,
              onTap: onOpenTemplates,
            ),
          ],
          const SizedBox(height: 24),
          // Phase E (plan H4): the Home "Docs Tools" card is gone —
          // Docs has one entry, More nav, only. Paper Maker keeps its
          // own Home card below.
          Material(
            color: colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: colorScheme.outline),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onOpenPaperMaker ?? onOpenDocsTools,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Make Exam Paper',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'MCQ, Short & Long questions — A4 PDF',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Latest announcement as a banner: amber-tinted card with the
  /// title, tap to open the full list, ✕ to hide it for the session.
  Widget _buildAnnouncementBanner(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final latest = announcements.first;
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onAnnouncementTap,
        child: Container(
          width: double.infinity,
          padding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF59E0B).withOpacity(0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: const Color(0xFFF59E0B).withOpacity(0.35),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.campaign_rounded,
                size: 20,
                color: QalamDesign.accentText(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  latest.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              if (onDismissAnnouncement != null)
                InkWell(
                  onTap: onDismissAnnouncement,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// App top bar: logo left; bell + avatar right.
  /// Phase E: the bell keeps its 36px visual circle but gets a 48px
  /// hit area; the avatar is decorative only (no tap — it used to open
  /// Docs Tools, a mislabelled affordance; Docs has one entry, More
  /// nav, only). No theme pill, no ⋮ menu — theme switching lives in
  /// More > App > Theme.
  Widget _buildTopBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.asset(
            isDark
                ? 'assets/images/qalamix_logo_dark.png'
                : 'assets/images/qalamix_logo.jpg',
            width: 44,
            height: 44,
            fit: BoxFit.cover,
          ),
        ),
        const SizedBox(width: 12),
        Text(
          'Qalamix',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.34,
            color: colorScheme.onSurface,
          ),
        ),
        const Spacer(),
        InkWell(
          onTap: onNotificationsTap,
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: _BellCircle(iconColor: colorScheme.onSurface),
            ),
          ),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: onAccountTap,
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: _AvatarCircle(letter: accountInitial),
            ),
          ),
        ),
      ],
    );
  }

  /// Search bar: 48px, radius 12, theme surface, amber-tinted border.
  /// Search itself lives on the Templates tab, so tapping goes there.
  Widget _buildSearchBar(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpenTemplates,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1C1917) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? const Color(0xFF44403C) : const Color(0xFFFDE68A),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.search_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(
                'Search templates or tools…',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Job-first entries (studio simplification, Phase 3 — PhotoRoom
  /// pattern): three small cards that start a job directly instead of
  /// opening the full studio on a blank canvas.
  ///
  /// * Shop photo — pick a photo → background remover runs → finish
  ///   strip → Export ([onShopPhoto], else [onRemoveBackground]).
  /// * Eid post — a ready Eid design ([onEidPost], else [onOpenTemplates]).
  /// * Status — a 9:16 WhatsApp Status canvas ([onStatusPost], else
  ///   [onCreate]).
  Widget _buildJobEntries(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(context, 'Start a job'),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SpringScale(
                child: _JobCard(
                  icon: Icons.shopping_bag_rounded,
                  title: 'Shop photo',
                  subtitle: 'Remove BG • Export',
                  onTap: onShopPhoto ?? onRemoveBackground,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SpringScale(
                child: _JobCard(
                  icon: Icons.nightlight_round,
                  title: 'Eid post',
                  subtitle: 'Ready Eid design',
                  onTap: onEidPost ?? onOpenTemplates,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SpringScale(
                child: _JobCard(
                  icon: Icons.chat_bubble_rounded,
                  title: 'Status',
                  subtitle: '9:16 WhatsApp',
                  onTap: onStatusPost ?? onCreate,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Mockup bento grid: 2 columns, gap 10. Hero spans both columns.
  /// Tiles are wrapped in [SpringScale] (Grade 2 press feedback).
  ///
  /// No Object Eraser tile here any more (plan H3 — hidden until the
  /// 3 Dec model lands). Urdu Fonts takes the full row instead.
  Widget _buildBentoGrid(BuildContext context) {
    return Column(
      children: [
        QalamixStaggeredEntrance(
          index: 0,
          child: SpringScale(child: _HeroTile(onTap: onRemoveBackground)),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: QalamixStaggeredEntrance(
                index: 1,
                child: SpringScale(
                  child: _BentoTile(
                    icon: Icons.auto_awesome_rounded,
                    title: 'AI Enhance',
                    subtitle: 'Sharpen your photos',
                    tinted: true,
                    onTap: onEnhance,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: QalamixStaggeredEntrance(
                index: 2,
                child: SpringScale(
                  child: _BentoTile(
                    icon: Icons.add_rounded,
                    title: 'New Project',
                    subtitle: 'Start from a blank canvas',
                    onTap: onCreate,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (onAiChat != null)
          QalamixStaggeredEntrance(
            index: 3,
            child: SpringScale(
              child: _BentoTile(
                icon: kAiChatLocked
                    ? Icons.lock_rounded
                    : Icons.chat_rounded,
                title: 'AI Chat',
                subtitle: kAiChatLocked
                    ? 'Locked • Coming in the next update'
                    : 'Ask AI • Edit with chat',
                tinted: true,
                onTap: () {
                  // AI Chat lock: while locked, tapping shows the
                  // unlock message instead of opening the chat.
                  if (kAiChatLocked) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(kAiChatLockedMessage),
                      ),
                    );
                    return;
                  }
                  onAiChat!();
                },
              ),
            ),
          ),
        if (onAiChat != null) const SizedBox(height: 12),
        QalamixStaggeredEntrance(
          index: 4,
          child:
              SpringScale(child: _ReadyTemplatesTile(onTap: onOpenTemplates)),
        ),
        const SizedBox(height: 12),
        QalamixStaggeredEntrance(
          index: 5,
          child: SpringScale(
            child: _BentoTile(
              icon: Icons.text_fields_rounded,
              title: 'Urdu Fonts',
              subtitle: 'Nastaliq + 40 fonts',
              onTap: onFontPicker,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title, {
    VoidCallback? onSeeAll,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        if (onSeeAll != null)
          InkWell(
            onTap: onSeeAll,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Text(
                'See all →',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: QalamDesign.accentText(context),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Mockup hero tile: wide, 135deg amber→orange gradient, white text,
/// min-height 118, radius 22, padding 13.
class _HeroTile extends StatelessWidget {
  const _HeroTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 118),
          padding: const EdgeInsets.all(13),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF92400E), Color(0xFF7C2D12)],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'AI • POPULAR',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF92400E),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.22),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: const Text(
                  '✦',
                  style: TextStyle(fontSize: 16, color: Colors.white),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'AI Background Remover',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'One tap — background removed',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Job-first card (studio simplification, Phase 3): one compact card per
/// job — vector icon, title, one-line subtitle. Same radius / border
/// language as [_BentoTile], amber-tinted so the jobs read as the fast
/// path. Icons are Material vector icons, never emoji (UI/UX Pro Max
/// pro-rules).
class _JobCard extends StatelessWidget {
  const _JobCard({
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
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 84),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF292524) : const Color(0xFFFEF3C7),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark ? const Color(0xFF44403C) : const Color(0xFFFDE68A),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: QalamDesign.iconMedium,
                color: colorScheme.onSurface,
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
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

/// Mockup bento tile: radius 22, padding 13, min-height 92. Tinted tiles
/// use #FEF3C7 (light) / #292524 (dark); plain tiles are white (light) /
/// #1C1917 (dark) with a #FDE68A (light) / #292524 (dark) border.
class _BentoTile extends StatelessWidget {
  const _BentoTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.tinted = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool tinted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = tinted
        ? (isDark ? const Color(0xFF292524) : const Color(0xFFFEF3C7))
        : (isDark ? const Color(0xFF1C1917) : Colors.white);
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 92),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
            border: tinted
                ? null
                : Border.all(
                    color: isDark
                        ? const Color(0xFF292524)
                        : const Color(0xFFFDE68A),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: QalamDesign.iconMedium,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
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

/// Mockup "Ready Templates" wide tile: white + border, subtitle, and a
/// row of 4 colour bars (teal / amber / rose / blue).
class _ReadyTemplatesTile extends StatelessWidget {
  const _ReadyTemplatesTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1C1917) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark ? const Color(0xFF292524) : const Color(0xFFFDE68A),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ready Templates',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Eid card • YouTube thumbnail • Poster • Sale post',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: colorScheme.onSurface.withOpacity(0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '▦',
                    style: TextStyle(
                      fontSize: 20,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: const [
                  _ColourBar(Color(0xFF0F766E)),
                  SizedBox(width: 6),
                  _ColourBar(Color(0xFFF59E0B)),
                  SizedBox(width: 6),
                  _ColourBar(Color(0xFFBE123C)),
                  SizedBox(width: 6),
                  _ColourBar(Color(0xFF2563EB)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColourBar extends StatelessWidget {
  const _ColourBar(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        height: 26,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
        ),
      ),
    );
  }
}

/// Bell visual: 36px circle. The 48px hit area lives in [_buildTopBar];
/// this widget is only the look.
class _BellCircle extends StatelessWidget {
  const _BellCircle({required this.iconColor});

  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: const Color(0xFF78716C).withOpacity(0.12),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.notifications_outlined,
        size: 18,
        color: iconColor,
      ),
    );
  }
}

/// Avatar visual: 34px amber-gradient circle with the user's
/// initial (or "H" when logged out). Tappable when the coordinator
/// passes [onAccountTap] — it opens the account screen.
class _AvatarCircle extends StatelessWidget {
  const _AvatarCircle({this.letter = 'H'});

  final String letter;

  @override
  Widget build(BuildContext context) {
    return Container(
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
      child: Text(
        letter,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: QalamDesign.ink,
        ),
      ),
    );
  }
}
