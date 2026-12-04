import 'package:flutter/material.dart';

import '../online/qalamix_api.dart';
import 'design_system.dart';
import 'motion.dart';
import 'template_data.dart';

const _amber = Color(0xFFF59E0B);

const _categories = <String>[
  'All',
  'Social',
  'Eid & Ramadan',
  'Shaadi',
  'Business',
  'Quotes',
  'Birthday',
  'CV',
];

/// Templates browser: search + category chips filter a grid of 15
/// templates (colours from the shared [qalamixTemplates] source, so
/// Home and Templates can never disagree). Pure UI — tapping a card
/// opens the detail screen ([onOpenTemplate]); "Use this template"
/// inside the detail calls [onUseTemplate] with the template id. The
/// three Business starters (Cash Memo, Letterhead, Urdu Sanad) are
/// REAL designs, not placeholders: using one loads its layers
/// (see [_StudioScreenState._useTemplate] in studio_screen.dart).
/// Quick Fill lives ONLY inside the Studio now (29 Nov 2026,
/// Huzaifa): there is deliberately no Fill button on any card.
///
/// Online mode — the server catalog is the source of truth when it
/// exists ([remoteTemplates] non-empty): the grid shows the server
/// templates (categories derived from the catalog), and the bundled
/// templates disappear. The bundled grid is only the offline
/// fallback, shown when the server list is empty or never fetched.
/// A premium template shows a lock for free users and calls
/// [onPremiumTemplateTap] (the coordinator shows the paywall prompt);
/// premium users — and free templates — call [onUseRemoteTemplate],
/// which downloads the file on demand and opens it. Free users only
/// ever *use* the free templates; premium ones stay locked at the
/// tap, at the open/download flow, and server-side.
class QalamixTemplatesScreen extends StatefulWidget {
  const QalamixTemplatesScreen({
    super.key,
    required this.onUseTemplate,
    this.onOpenTemplate,
    this.remoteTemplates = const <QalamixRemoteTemplate>[],
    this.isPremiumUser = false,
    this.onUseRemoteTemplate,
    this.onPremiumTemplateTap,
  });

  final ValueChanged<String> onUseTemplate;

  /// Card tap → detail screen. Null falls back to [onUseTemplate].
  final ValueChanged<String>? onOpenTemplate;

  /// Server templates (last known list, cached offline). Empty when
  /// the server has none or has never been reached.
  final List<QalamixRemoteTemplate> remoteTemplates;

  /// True when the logged-in user has an active server premium flag.
  /// Offline / logged out → false, and nothing is locked that was
  /// free before: only server templates flagged premium are gated.
  final bool isPremiumUser;

  /// Tap on a usable remote template (free, or premium for a premium
  /// user). The coordinator downloads + opens it.
  final ValueChanged<QalamixRemoteTemplate>? onUseRemoteTemplate;

  /// Tap on a premium remote template by a free user. The coordinator
  /// shows the paywall prompt.
  final ValueChanged<QalamixRemoteTemplate>? onPremiumTemplateTap;

  @override
  State<QalamixTemplatesScreen> createState() => _QalamixTemplatesScreenState();
}

/// Filters the server catalog by search text and category. Pure, so
/// it is unit-tested. A picked category only hides templates whose
/// own category is different; 'All' shows everything.
List<QalamixRemoteTemplate> qalamixFilterRemoteTemplates(
  List<QalamixRemoteTemplate> templates,
  String query,
  String category,
) {
  final q = query.trim().toLowerCase();
  return templates.where((template) {
    final matchesCategory =
        category == 'All' || template.category == category;
    final matchesQuery = q.isEmpty ||
        template.name.toLowerCase().contains(q) ||
        template.category.toLowerCase().contains(q);
    return matchesCategory && matchesQuery;
  }).toList();
}

class _QalamixTemplatesScreenState extends State<QalamixTemplatesScreen> {
  String _selectedCategory = 'All';
  String _query = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// True when the server catalog is available: it is the source of
  /// truth and the bundled templates hide (offline fallback only).
  bool get _onlineMode => widget.remoteTemplates.isNotEmpty;

  /// Category chips: the bundled list offline, the catalog's own
  /// categories online (server categories need not match the bundled
  /// ones — e.g. 'Festive', 'Greeting', 'Wedding').
  List<String> get _effectiveCategories {
    if (!_onlineMode) return _categories;
    final found = <String>{};
    for (final template in widget.remoteTemplates) {
      found.add(template.category);
    }
    final sorted = found.toList()..sort();
    return ['All', ...sorted];
  }

  /// The picked category, or 'All' when the pick is not in the
  /// current list (e.g. a bundled category picked before the server
  /// list arrived) — the grid never goes empty over a stale pick.
  String get _effectiveCategory {
    final categories = _effectiveCategories;
    return categories.contains(_selectedCategory)
        ? _selectedCategory
        : 'All';
  }

  List<QalamixTemplate> get _filtered {
    final query = _query.trim().toLowerCase();
    return qalamixTemplates.where((template) {
      final matchesCategory =
          _selectedCategory == 'All' || template.category == _selectedCategory;
      final matchesQuery =
          query.isEmpty || template.name.toLowerCase().contains(query);
      return matchesCategory && matchesQuery;
    }).toList();
  }

  /// Server templates matching the same search / category filter.
  List<QalamixRemoteTemplate> get _filteredRemote {
    return qalamixFilterRemoteTemplates(
      widget.remoteTemplates,
      _query,
      _effectiveCategory,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final filtered = _filtered;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Templates',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 12),
          SearchBar(
            controller: _searchController,
            hintText: 'Search templates',
            leading: const Icon(Icons.search_rounded),
            elevation: const WidgetStatePropertyAll(0),
            backgroundColor: WidgetStatePropertyAll(colorScheme.surface),
            side: WidgetStatePropertyAll(
              BorderSide(color: colorScheme.outline),
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            onChanged: (value) => setState(() => _query = value),
            trailing: [
              if (_query.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 20),
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _effectiveCategories.length,
              separatorBuilder: (context, index) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final category = _effectiveCategories[index];
                final selected = category == _effectiveCategory;
                return ChoiceChip(
                  label: Text(category),
                  selected: selected,
                  onSelected: (_) =>
                      setState(() => _selectedCategory = category),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  selectedColor: _amber.withOpacity(0.2),
                  backgroundColor: colorScheme.surface,
                  side: BorderSide(
                    color: selected ? _amber : colorScheme.outline,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? colorScheme.onSurface
                        : colorScheme.onSurfaceVariant,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          if (_onlineMode)
            _buildOnlineCatalog(context)
          else if (filtered.isEmpty)
            _buildEmptyState(context)
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 16,
                crossAxisSpacing: 8,
                childAspectRatio: 0.72,
              ),
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final template = filtered[index];
                // Phase E (§7.3): staggered grid entrance — 250 ms each,
                // 40 ms apart, first 6 only; onceKey (template id) so
                // scroll recycling never replays an item.
                return QalamixStaggeredEntrance(
                  index: index,
                  onceKey: 'tpl-${template.id}',
                  child: _TemplateCard(
                    template: template,
                    onTap: () {
                      final open = widget.onOpenTemplate;
                      if (open != null) {
                        open(template.id);
                      } else {
                        widget.onUseTemplate(template.id);
                      }
                    },
                  ),
                );
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Server catalog as the main list (online mode): the server list
  /// is the source of truth when it exists — the bundled templates
  /// only show when there is no server list (offline / never
  /// fetched). Premium templates show locked for free users; the tap,
  /// the open/download flow and the server all enforce the lock.
  Widget _buildOnlineCatalog(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final remote = _filteredRemote;
    if (remote.isEmpty) return _buildEmptyState(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Online catalog',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: _amber.withOpacity(0.16),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${remote.length} templates',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: QalamDesign.accentText(context),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          widget.isPremiumUser
              ? 'All templates unlocked with your PRO account.'
              : 'Premium templates are locked — tap one to see PRO.',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 16,
            crossAxisSpacing: 8,
            childAspectRatio: 0.72,
          ),
          itemCount: remote.length,
          itemBuilder: (context, index) {
            final template = remote[index];
            final locked = template.isPremium && !widget.isPremiumUser;
            return QalamixStaggeredEntrance(
              index: index,
              onceKey: 'tpl-online-${template.id}',
              child: _RemoteTemplateCard(
                template: template,
                locked: locked,
                onTap: () {
                  if (locked) {
                    widget.onPremiumTemplateTap?.call(template);
                  } else {
                    widget.onUseRemoteTemplate?.call(template);
                  }
                },
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final query = _query.trim();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(
        children: [
          Icon(
            Icons.search_off_outlined,
            size: 40,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 8),
          Text(
            query.isEmpty
                ? 'No templates in this category yet'
                : 'No results for \'$query\'',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            query.isEmpty
                ? 'Try another category'
                : 'Try a different search or category',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (query.isNotEmpty) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                _searchController.clear();
                setState(() => _query = '');
              },
              style: FilledButton.styleFrom(
                backgroundColor: _amber,
                foregroundColor: const Color(0xFF1C1917),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                'Clear search',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Placeholder card art: a 3-stop gradient (base → mid → accent), two
/// decorative translucent-white circles, and — for Urdu templates — a
/// real Urdu sample word in the bundled Nastaliq face. The name appears
/// only ONCE, below the block (14px w600); inside the block is artwork.
class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.template,
    required this.onTap,
  });

  final QalamixTemplate template;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mid = Color.lerp(template.base, template.accent, 0.5)!;
    // White Urdu text is unreadable on the light end of some gradients
    // (birthday-card pink, motivational teal, bright amber): use ink
    // when the gradient's light end is bright.
    final urduColor = template.accent.computeLuminance() > 0.5
        ? QalamDesign.ink
        : Colors.white;
    final urduWord = template.urduWord;
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      // Phase E (§7.3 press scale): SpringScale has no onTap here —
      // the InkWell still owns the tap; the scale is press feedback.
      child: SpringScale(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                // Phase E (§7.3 Hero): the thumbnail flies to the
                // detail screen's thumbnail (same tag there).
                child: Hero(
                  tag: 'template-${template.id}',
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [template.base, mid, template.accent],
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      Positioned(
                        right: -28,
                        top: -28,
                        child: Container(
                          width: 110,
                          height: 110,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.22),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Positioned(
                        left: -20,
                        bottom: -32,
                        child: Container(
                          width: 84,
                          height: 84,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.14),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      if (urduWord != null)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              urduWord,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'NotoNastaliqUrdu',
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: urduColor,
                                height: 2.0,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                template.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: colorScheme.outline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  template.size,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
}

/// Server template card: same shape as [_TemplateCard], but the art is
/// the server thumbnail when one exists (network image with a gradient
/// fallback while it loads or when it fails — the grid never shows a
/// broken-image box). Premium templates carry a PRO badge, and a lock
/// badge when [locked] (free user): the tap still fires so the
/// coordinator can show the paywall prompt instead of opening it.
class _RemoteTemplateCard extends StatelessWidget {
  const _RemoteTemplateCard({
    required this.template,
    required this.locked,
    required this.onTap,
  });

  final QalamixRemoteTemplate template;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final thumbnailUrl = template.thumbnailUrl;
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(20),
      child: SpringScale(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Hero(
                  tag: 'template-online-${template.id}',
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFFB45309), Color(0xFFF59E0B)],
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      if (thumbnailUrl != null && thumbnailUrl.isNotEmpty)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: Image.network(
                            thumbnailUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const SizedBox.shrink(),
                          ),
                        ),
                      if (locked)
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.45),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.lock_rounded,
                            size: 32,
                            color: Colors.white,
                          ),
                        ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: locked
                                ? Colors.black.withOpacity(0.6)
                                : const Color(0xFFF59E0B),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            template.isPremium ? 'PRO' : 'FREE',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: locked
                                  ? Colors.white
                                  : QalamDesign.ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                template.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: colorScheme.outline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  template.category,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
}
