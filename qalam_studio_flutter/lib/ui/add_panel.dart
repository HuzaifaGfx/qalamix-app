/// Add panel — Stickers / Calligraphy / Quotes (mockup fix #12, screen ㉙).
///
/// Three tabs. Stickers: category chips (Islamic / Wedding / Business /
/// Birthday) over a 2-column grid of built-in stickers. Calligraphy: Eid /
/// Ramadan / Allah & Prophet names in gold and 3D styles. Quotes: a
/// searchable shayari list — one tap inserts a styled Nastaliq text layer.
/// Plus a "Make your own sticker" entry: the coordinator runs the AI
/// BG remover and saves the cutout to My stickers.
///
/// Honest limits — no download backend exists in the app, so there are no
/// WebP downloads on demand (3 Dec): stickers are Flutter-rendered glyphs
/// plus simple vector shapes drawn with [CustomPaint] (crescent, star,
/// heart, flower), so they add zero APK weight. Each tap reports via
/// [onAddSticker] and the coordinator inserts the layer.
///
/// Cutout flow: tapping Start calls [onMakeCutout]; the coordinator runs
/// the AI background remover on a picked photo and passes the
/// resulting transparent PNG back in as [cutoutBytes]. The panel then
/// shows it under "My stickers" and reports it once via [onCutoutSaved].
///
/// Wiring (coordinator):
/// ```dart
/// AddPanel(
///   onAddSticker: (sticker) => addStickerLayer(sticker),
///   onAddCalligraphy: (text, style) => addCalligraphyLayer(text, style),
///   onAddQuote: (text) => addQuoteLayer(text),
///   onMakeCutout: () => makeStickerCutout(), // AI BG remover
///   cutoutBytes: _latestCutout, // set after the remover finishes
///   onCutoutSaved: (bytes) => saveToMyStickers(bytes),
/// )
/// ```
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../online/qalamix_api.dart';
import 'design_system.dart';

const Color _amber = Color(0xFFF59E0B);

/// Built-in sticker. Either a text [glyph] or a painted [shape] is shown.
class StickerData {
  const StickerData({
    required this.id,
    required this.label,
    required this.category,
    this.glyph,
    this.shape = StickerShape.none,
  });

  final String id;
  final String label;
  final String category;
  final String? glyph;
  final StickerShape shape;
}

enum StickerShape { none, crescent, star, heart, flower }

/// Gold / 3D style for a calligraphy insertion.
class CalligraphyStyle {
  const CalligraphyStyle({required this.name, this.is3d = false});

  final String name;

  /// True renders the text with a heavier offset shadow (the 3D look).
  final bool is3d;

  static const CalligraphyStyle gold = CalligraphyStyle(name: 'Gold');
  static const CalligraphyStyle threeD =
      CalligraphyStyle(name: '3D', is3d: true);
}

/// One searchable quote line (Urdu script + Roman + poet).
class QuoteLine {
  const QuoteLine({
    required this.urdu,
    required this.roman,
    required this.poet,
  });

  final String urdu;
  final String roman;
  final String poet;
}

const List<QuoteLine> kQuoteLines = [
  QuoteLine(
    urdu: 'خودی کو کر بلند اتنا کہ ہر تقدیر سے پہلے',
    roman: 'Khudi ko kar buland itna ke har taqdeer se pehle',
    poet: 'Iqbal',
  ),
  QuoteLine(
    urdu: 'ہزاروں خواہشیں ایسی کہ ہر خواہش پہ دم نکلے',
    roman: 'Hazaron khwahishen aisi ke har khwahish pe dam nikle',
    poet: 'Ghalib',
  ),
  QuoteLine(
    urdu: 'محبت مجھے ان جوانوں سے ہے',
    roman: 'Mohabbat mujhe un jawano se hai',
    poet: 'Iqbal',
  ),
  QuoteLine(
    urdu: 'دل ناداں تجھے ہوا کیا ہے',
    roman: 'Dil-e-nadan tujhe hua kya hai',
    poet: 'Ghalib',
  ),
  QuoteLine(
    urdu: 'ستاروں سے آگے جہاں اور بھی ہیں',
    roman: 'Sitaron se aage jahan aur bhi hain',
    poet: 'Iqbal',
  ),
  QuoteLine(
    urdu: 'ہم کو معلوم ہے جنت کی حقیقت لیکن',
    roman: 'Hum ko maloom hai jannat ki haqeeqat lekin',
    poet: 'Ghalib',
  ),
  QuoteLine(
    urdu: 'نہیں تیرا نشیمن قصرِ سلطانی کے گنبد پر',
    roman: 'Nahi tera nasheman qasr-e-sultani ke gunbad par',
    poet: 'Iqbal',
  ),
  QuoteLine(
    urdu: 'آہ کو چاہیے اک عمر اثر ہونے تک',
    roman: 'Aah ko chahiye ik umar asar hone tak',
    poet: 'Ghalib',
  ),
  QuoteLine(
    urdu: 'تو شاہیں ہے پرواز ہے کام تیرا',
    roman: 'Tu shaheen hai parwaz hai kaam tera',
    poet: 'Iqbal',
  ),
  QuoteLine(
    urdu: 'عشق پر زور نہیں ہے یہ وہ آتش غالب',
    roman: 'Ishq par zor nahi hai ye woh aatish Ghalib',
    poet: 'Ghalib',
  ),
  QuoteLine(
    urdu: 'عمل سے زندگی بنتی ہے جنت بھی جہنم بھی',
    roman: 'Amal se zindagi banti hai jannat bhi jahannum bhi',
    poet: 'Iqbal',
  ),
  QuoteLine(
    urdu: 'رگوں میں دوڑتے پھرنے کے ہم نہیں قائل',
    roman: 'Ragon mein daudte phirne ke hum nahi qail',
    poet: 'Ghalib',
  ),
];

const List<StickerData> _kStickers = [
  StickerData(
    id: 'crescent',
    label: 'Crescent',
    category: 'Islamic',
    shape: StickerShape.crescent,
  ),
  StickerData(
    id: 'masjid',
    label: 'Masjid',
    category: 'Islamic',
    glyph: '🕌',
  ),
  StickerData(
    id: 'star',
    label: 'Star',
    category: 'Islamic',
    shape: StickerShape.star,
  ),
  StickerData(
    id: 'flower',
    label: 'Flower',
    category: 'Wedding',
    shape: StickerShape.flower,
  ),
  StickerData(
    id: 'rings',
    label: 'Rings',
    category: 'Wedding',
    glyph: '💍',
  ),
  StickerData(
    id: 'heart',
    label: 'Heart',
    category: 'Wedding',
    shape: StickerShape.heart,
  ),
  StickerData(
    id: 'sale-tag',
    label: 'Sale tag',
    category: 'Business',
    glyph: '🏷',
  ),
  StickerData(
    id: 'badge',
    label: 'Badge',
    category: 'Business',
    glyph: '🏅',
  ),
  StickerData(
    id: 'balloon',
    label: 'Balloon',
    category: 'Birthday',
    glyph: '🎈',
  ),
  StickerData(
    id: 'cake',
    label: 'Cake',
    category: 'Birthday',
    glyph: '🎂',
  ),
  StickerData(
    id: 'gift',
    label: 'Gift',
    category: 'Birthday',
    glyph: '🎁',
  ),
  StickerData(
    id: 'party-star',
    label: 'Party star',
    category: 'Birthday',
    shape: StickerShape.star,
  ),
];

const List<String> _kCalligraphy = [
  'عید مبارک',
  'رمضان کریم',
  'اللہ',
  'محمد ﷺ',
  'بسم اللہ',
  'ماشاءاللہ',
];

class _StickerShapePainter extends CustomPainter {
  const _StickerShapePainter(this.shape);

  final StickerShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = _amber;
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.36;
    switch (shape) {
      case StickerShape.crescent:
        final outer = Path()
          ..addOval(Rect.fromCircle(center: center, radius: r));
        final inner = Path()
          ..addOval(
            Rect.fromCircle(
              center: center + Offset(r * 0.45, -r * 0.15),
              radius: r * 0.9,
            ),
          );
        canvas.drawPath(
          Path.combine(PathOperation.difference, outer, inner),
          paint,
        );
        final starPaint = Paint()..color = _amber;
        _drawStar(
            canvas, center + Offset(r * 0.75, -r * 0.35), r * 0.35, starPaint);
      case StickerShape.star:
        _drawStar(canvas, center, r, paint);
      case StickerShape.heart:
        final path = Path()
          ..moveTo(center.dx, center.dy + r * 0.9)
          ..cubicTo(
            center.dx - r * 1.2,
            center.dy,
            center.dx - r * 0.7,
            center.dy - r,
            center.dx,
            center.dy - r * 0.3,
          )
          ..cubicTo(
            center.dx + r * 0.7,
            center.dy - r,
            center.dx + r * 1.2,
            center.dy,
            center.dx,
            center.dy + r * 0.9,
          )
          ..close();
        canvas.drawPath(path, paint);
      case StickerShape.flower:
        for (var i = 0; i < 6; i++) {
          final angle = (i / 6) * math.pi * 2;
          final petalCenter = center +
              Offset(
                r * 0.55 * math.cos(angle),
                r * 0.55 * math.sin(angle),
              );
          canvas.drawCircle(petalCenter, r * 0.42, paint);
        }
        canvas.drawCircle(
          center,
          r * 0.38,
          Paint()..color = const Color(0xFFB45309),
        );
      case StickerShape.none:
        break;
    }
  }

  void _drawStar(Canvas canvas, Offset center, double radius, Paint paint) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final isOuter = i.isEven;
      final r = isOuter ? radius : radius * 0.45;
      final angle = (i / 10) * math.pi * 2 - math.pi / 2;
      final point = center +
          Offset(
            r * math.cos(angle),
            r * math.sin(angle),
          );
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_StickerShapePainter oldDelegate) {
    return oldDelegate.shape != shape;
  }
}

class AddPanel extends StatefulWidget {
  const AddPanel({
    super.key,
    this.cutoutBytes,
    required this.onAddSticker,
    required this.onAddCalligraphy,
    required this.onAddQuote,
    required this.onMakeCutout,
    this.onCutoutSaved,
    this.onlineStickers = const <QalamixRemoteSticker>[],
    this.onAddOnlineSticker,
  });

  /// Latest cutout PNG from the coordinator's BG-remover run. When a new
  /// one arrives the panel shows it under My stickers and fires
  /// [onCutoutSaved] once.
  final Uint8List? cutoutBytes;

  /// Server stickers (last known list, cached offline). Empty when the
  /// server has none or has never been reached — the panel then shows
  /// only the built-in stickers, exactly as before.
  final List<QalamixRemoteSticker> onlineStickers;

  /// Tap on an online sticker. The coordinator downloads the file on
  /// demand (cached on device afterwards) and inserts it as an image
  /// layer. Null hides nothing — the section just does nothing on tap.
  final void Function(QalamixRemoteSticker sticker)? onAddOnlineSticker;

  final void Function(StickerData data) onAddSticker;

  final void Function(String text, CalligraphyStyle style) onAddCalligraphy;

  final void Function(String text) onAddQuote;

  /// "Make your own sticker" Start button. The coordinator picks a photo
  /// and runs the AI BG remover.
  final VoidCallback onMakeCutout;

  /// Fires once per newly arrived [cutoutBytes] so the coordinator can
  /// save it to My stickers.
  final void Function(Uint8List cutoutBytes)? onCutoutSaved;

  @override
  State<AddPanel> createState() => _AddPanelState();
}

class _AddPanelState extends State<AddPanel> {
  int _tab = 0;
  String _stickerCategory = 'Islamic';
  CalligraphyStyle _calligraphyStyle = CalligraphyStyle.gold;
  String _quoteQuery = '';
  Uint8List? _reportedCutout;

  @override
  void didUpdateWidget(AddPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bytes = widget.cutoutBytes;
    if (bytes != null && !identical(bytes, _reportedCutout)) {
      _reportedCutout = bytes;
      widget.onCutoutSaved?.call(bytes);
    }
  }

  Widget _tabButton(int index, String label) {
    final selected = _tab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? _amber.withOpacity(0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w800,
              // Theme-aware: the old `Colors.black54` was invisible
              // on a dark sheet.
              color: selected
                  ? QalamDesign.accentText(context)
                  : QalamDesign.muted(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stickerVisual(StickerData sticker) {
    if (sticker.shape != StickerShape.none) {
      return CustomPaint(
        size: const Size(40, 40),
        painter: _StickerShapePainter(sticker.shape),
      );
    }
    return Text(
      sticker.glyph ?? '✦',
      style: const TextStyle(fontSize: 32),
    );
  }

  Widget _stickersTab() {
    const categories = ['Islamic', 'Wedding', 'Business', 'Birthday'];
    final shown =
        _kStickers.where((s) => s.category == _stickerCategory).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final category in categories)
              ChoiceChip(
                label: Text(category),
                selected: _stickerCategory == category,
                onSelected: (_) => setState(() => _stickerCategory = category),
                selectedColor: _amber.withOpacity(0.18),
                labelStyle: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  // Unselected used to be null, which rendered
                  // white-on-white in light theme.
                  color: _stickerCategory == category
                      ? QalamDesign.accentText(context)
                      : QalamDesign.muted(context),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.4,
          ),
          itemCount: shown.length,
          itemBuilder: (context, index) {
            final sticker = shown[index];
            return InkWell(
              onTap: () => widget.onAddSticker(sticker),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _stickerVisual(sticker),
                    const SizedBox(width: 8),
                    Text(
                      sticker.label,
                      style: const TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        if (widget.cutoutBytes != null) ...[
          const SizedBox(height: 10),
          Text(
            'My stickers',
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: QalamDesign.muted(context),
            ),
          ),
          const SizedBox(height: 6),
          GestureDetector(
            onTap: () => widget.onAddSticker(
              const StickerData(
                id: 'my-cutout',
                label: 'My cutout',
                category: 'My stickers',
                glyph: '✂️',
              ),
            ),
            child: Container(
              height: 72,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _amber),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.memory(widget.cutoutBytes!,
                  fit: BoxFit.contain, cacheWidth: 216, cacheHeight: 216),
            ),
          ),
        ],
        // Online stickers from the server (cached list; files download
        // on demand). Shown after the built-in grid so offline use is
        // untouched — when the list is empty this section vanishes.
        if (widget.onlineStickers.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            'Online stickers',
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: QalamDesign.muted(context),
            ),
          ),
          const SizedBox(height: 6),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.4,
            ),
            itemCount: widget.onlineStickers.length,
            itemBuilder: (context, index) {
              final sticker = widget.onlineStickers[index];
              final thumbnailUrl = sticker.thumbnailUrl;
              return InkWell(
                onTap: () => widget.onAddOnlineSticker?.call(sticker),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: thumbnailUrl != null && thumbnailUrl.isNotEmpty
                            ? Image.network(
                                thumbnailUrl,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.image_outlined,
                                  size: 28,
                                ),
                              )
                            : const Icon(
                                Icons.image_outlined,
                                size: 28,
                              ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          sticker.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _calligraphyTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ChoiceChip(
              label: const Text('Gold'),
              selected: !_calligraphyStyle.is3d,
              onSelected: (_) => setState(
                () => _calligraphyStyle = CalligraphyStyle.gold,
              ),
              selectedColor: _amber.withOpacity(0.18),
              labelStyle: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                // The old style had no colour at all, so the label
                // rendered white-on-white in light theme.
                color: !_calligraphyStyle.is3d
                    ? QalamDesign.accentText(context)
                    : QalamDesign.muted(context),
              ),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('3D'),
              selected: _calligraphyStyle.is3d,
              onSelected: (_) => setState(
                () => _calligraphyStyle = CalligraphyStyle.threeD,
              ),
              selectedColor: _amber.withOpacity(0.18),
              labelStyle: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _calligraphyStyle.is3d
                    ? QalamDesign.accentText(context)
                    : QalamDesign.muted(context),
              ),
            ),
            const Spacer(),
            Flexible(
              child: Text(
                'Allah & Prophet ﷺ names',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: QalamDesign.muted(context),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final text in _kCalligraphy)
          InkWell(
            onTap: () => widget.onAddCalligraphy(text, _calligraphyStyle),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                border: Border(
                bottom: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant)),
              ),
              child: Row(
                children: [
                  ShaderMask(
                    shaderCallback: (bounds) {
                      return const LinearGradient(
                        colors: [Color(0xFFB45309), Color(0xFFF59E0B)],
                      ).createShader(bounds);
                    },
                    child: Text(
                      text,
                      textDirection: TextDirection.rtl,
                      style: TextStyle(
                        fontFamily: 'NotoNastaliqUrdu',
                        fontSize: 19,
                        height: 2.0,
                        letterSpacing: 0,
                        color: Colors.white,
                        shadows: _calligraphyStyle.is3d
                            ? [
                                const Shadow(
                                  color: Color(0xFF92400E),
                                  offset: Offset(2, 3),
                                  blurRadius: 0,
                                ),
                                const Shadow(
                                  color: Color(0xFF78350F),
                                  offset: Offset(4, 6),
                                  blurRadius: 0,
                                ),
                              ]
                            : [
                                const Shadow(
                                  color: Color(0x40000000),
                                  offset: Offset(1, 2),
                                  blurRadius: 2,
                                ),
                              ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _calligraphyStyle.name,
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: QalamDesign.accentText(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _quotesTab() {
    final query = _quoteQuery.trim().toLowerCase();
    final shown = query.isEmpty
        ? kQuoteLines
        : kQuoteLines
            .where(
              (q) =>
                  q.urdu.contains(_quoteQuery.trim()) ||
                  q.roman.toLowerCase().contains(query) ||
                  q.poet.toLowerCase().contains(query),
            )
            .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          onChanged: (value) => setState(() => _quoteQuery = value),
          decoration: InputDecoration(
            hintText: 'Search shayari — Iqbal, Ghalib…',
            prefixIcon: const Icon(Icons.search, size: 18),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No shayari matches "$_quoteQuery".',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                color: QalamDesign.muted(context),
              ),
            ),
          ),
        for (final quote in shown)
          InkWell(
            onTap: () => widget.onAddQuote(quote.urdu),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                border: Border(
                bottom: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    quote.urdu,
                    textDirection: TextDirection.rtl,
                    style: const TextStyle(
                      fontFamily: 'NotoNastaliqUrdu',
                      fontSize: 15,
                      height: 2.0,
                      letterSpacing: 0,
                    ),
                  ),
                  Text(
                    '${quote.roman} — ${quote.poet}',
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 12,
                      color: QalamDesign.muted(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 6),
        Text(
          'Tap a line — it drops in as a styled Nastaliq text layer.',
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 12,
            color: QalamDesign.muted(context),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _tabButton(0, 'Stickers'),
            _tabButton(1, 'Calligraphy'),
            _tabButton(2, 'Quotes'),
          ],
        ),
        const SizedBox(height: 12),
        if (_tab == 0) _stickersTab(),
        if (_tab == 1) _calligraphyTab(),
        if (_tab == 2) _quotesTab(),
        const SizedBox(height: 12),
        InkWell(
          onTap: widget.onMakeCutout,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(
                color: _amber.withOpacity(0.55),
                width: 2,
                style: BorderStyle.solid,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.content_cut_rounded,
                  size: 18,
                  color: QalamDesign.accentText(context),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Make your own sticker',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Pick a photo → auto-cutout (AI) → Save to My stickers',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          color: QalamDesign.muted(context),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  'Start',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: QalamDesign.accentText(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
