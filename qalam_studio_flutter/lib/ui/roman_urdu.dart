/// Roman -> Urdu live conversion text panel (mockup fix #1, screens ②⑫).
///
/// A 3-way toggle (Roman -> اردو | اردو | English), a text field, and a live
/// preview. In Roman mode every word converts to Urdu script as you type,
/// using [RomanUrduConverter] (a word-by-word map; unknown words pass
/// through unchanged). Urdu preview renders in Noto Nastaliq with
/// line-height 2.0 and no letter-spacing, per the mockup rule.
///
/// Voice typing: REMOVED. There is no stock Flutter API for
/// speech-to-text and no new packages are allowed, so the mic button
/// used to sit here showing only a "coming on 3 Dec" SnackBar — a button
/// that pretends to work. It was removed on 28 Nov 2026; real voice
/// typing returns with its own package on 3 Dec.
///
/// Wiring (coordinator): drop [RomanUrduTextPanel] into the Text inspector.
/// `onTextChanged` reports the final layer text: in Roman mode that is the
/// converted Urdu text with script `'urdu'`; in Urdu mode the typed text
/// with `'urdu'`; in English mode the typed text with `'english'`.
library;

import 'package:flutter/material.dart';

import 'design_system.dart';

/// Word-by-word Roman Urdu -> Urdu script map.
///
/// Covers the mockup's own map plus greetings, common verbs, Eid / shaadi
/// words and shop words. Lookup is case-insensitive; punctuation and
/// spacing are preserved; words not in the map pass through unchanged.
class RomanUrduConverter {
  const RomanUrduConverter._();

  static const Map<String, String> wordMap = {
    // Greetings & blessings (mockup map, kept verbatim).
    'salam': 'سلام',
    'salaam': 'سلام',
    'assalam': 'السلام',
    'alaikum': 'علیکم',
    'walaikum': 'وعلیکم',
    'adaab': 'آداب',
    'shukriya': 'شکریہ',
    'meherbani': 'مہربانی',
    'maaf': 'معاف',
    'khush': 'خوش',
    'aamdeed': 'آمدید',
    'khuda': 'خدا',
    'hafiz': 'حافظ',
    'bismillah': 'بسم اللہ',
    'alhamdulillah': 'الحمدللہ',
    'mashallah': 'ماشاءاللہ',
    'inshallah': 'ان شاءاللہ',
    'subhanallah': 'سبحان اللہ',
    'ameen': 'آمین',
    'dua': 'دعا',
    'khair': 'خیر',
    'shukr': 'شکر',
    'sabar': 'صبر',
    // Faith.
    'allah': 'اللہ',
    'muhammad': 'محمد',
    'rasool': 'رسول',
    'nabi': 'نبی',
    'islam': 'اسلام',
    'quran': 'قرآن',
    'masjid': 'مسجد',
    'namaz': 'نماز',
    'roza': 'روزہ',
    'umrah': 'عمرہ',
    'hajj': 'حج',
    'jummah': 'جمعہ',
    'jumma': 'جمعہ',
    // Eid & Ramadan (mockup map, kept verbatim).
    'eid': 'عید',
    'mubarak': 'مبارک',
    'ramadan': 'رمضان',
    'ramzan': 'رمضان',
    'kareem': 'کریم',
    'iftar': 'افطار',
    'sehri': 'سحری',
    'taraveeh': 'تراویح',
    // Shaadi & family.
    'shaadi': 'شادی',
    'shadi': 'شادی',
    'nikkah': 'نکاح',
    'walima': 'ولیمہ',
    'barat': 'بارات',
    'mehndi': 'مہندی',
    'dholki': 'ڈھولکی',
    'saalgirah': 'سالگرہ',
    'dulhan': 'دلہن',
    'dulha': 'دولہا',
    'mehfil': 'محفل',
    'dawat': 'دعوت',
    'tohfa': 'تحفہ',
    'mithai': 'مٹھائی',
    'bhai': 'بھائی',
    'behen': 'بہن',
    'ammi': 'امی',
    'abbu': 'ابو',
    'beta': 'بیٹا',
    'beti': 'بیٹی',
    'bacha': 'بچہ',
    // Feelings & everyday words.
    'mohabbat': 'محبت',
    'pyaar': 'پیار',
    'dost': 'دوست',
    'zindagi': 'زندگی',
    'dil': 'دل',
    'khushi': 'خوشی',
    'gham': 'غم',
    'jeet': 'جیت',
    'kamyabi': 'کامیابی',
    'din': 'دن',
    'raat': 'رات',
    'subah': 'صبح',
    'shaam': 'شام',
    'bakhair': 'بخیر',
    'aaj': 'آج',
    'kal': 'کل',
    'abhi': 'ابھی',
    'yeh': 'یہ',
    'woh': 'وہ',
    'mera': 'میرا',
    'meri': 'میری',
    'tumhara': 'تمہارا',
    'tumhari': 'تمہاری',
    'aap': 'آپ',
    'hum': 'ہم',
    // Common verbs.
    'hai': 'ہے',
    'hain': 'ہیں',
    'tha': 'تھا',
    'hoga': 'ہوگا',
    'karo': 'کرو',
    'karna': 'کرنا',
    'jao': 'جاؤ',
    'aao': 'آؤ',
    'dekho': 'دیکھو',
    'suno': 'سنو',
    'bolo': 'بولو',
    'likho': 'لکھو',
    'parho': 'پڑھو',
    'chalo': 'چلو',
    'rukoo': 'رکو',
    'betho': 'بیٹھو',
    'utho': 'اٹھو',
    'khao': 'کھاؤ',
    'piyo': 'پیو',
    // Shop words.
    'dukan': 'دکان',
    'sale': 'سیل',
    'offer': 'آفر',
    'discount': 'ڈسکاؤنٹ',
    'kimat': 'قیمت',
    'khareedo': 'خریدو',
    'naya': 'نیا',
    'sasta': 'سستا',
    'muft': 'مفت',
    'delivery': 'ڈیلیوری',
    'order': 'آرڈر',
    'cash': 'کیش',
    'customer': 'کسٹمر',
    // App & country.
    'qalam': 'قلم',
    'qalamix': 'قلمکس',
    'pakistan': 'پاکستان',
    'zindabad': 'زندہ باد',
  };

  /// Converts Roman Urdu [input] word-by-word. Only `[A-Za-z]+` tokens are
  /// looked up, so punctuation, numbers and spacing survive untouched.
  static String convert(String input) {
    return input.replaceAllMapped(RegExp(r'[A-Za-z]+'), (match) {
      final word = match.group(0)!;
      return wordMap[word.toLowerCase()] ?? word;
    });
  }
}

/// The three input scripts the panel supports.
enum RomanUrduScript { roman, urdu, english }

const Color _amber = Color(0xFFF59E0B);

/// Text panel with the mockup's 3-way script toggle and live conversion.
///
/// Place inside the Text inspector (inspector tab 0). Reports the final
/// text on every keystroke via [onTextChanged]; see the file doc comment
/// for what `text` / `script` carry in each mode.
class RomanUrduTextPanel extends StatefulWidget {
  const RomanUrduTextPanel({
    super.key,
    this.initialText = '',
    this.initialScript = RomanUrduScript.roman,
    required this.onTextChanged,
  });

  final String initialText;

  final RomanUrduScript initialScript;

  /// Called with the final layer text and the script name
  /// (`'roman'`, `'urdu'` or `'english'`). In Roman mode the text is the
  /// converted Urdu text and the script is `'urdu'`.
  final void Function(String text, String script) onTextChanged;

  @override
  State<RomanUrduTextPanel> createState() => _RomanUrduTextPanelState();
}

class _RomanUrduTextPanelState extends State<RomanUrduTextPanel> {
  late final TextEditingController _controller;
  late RomanUrduScript _script;

  @override
  void initState() {
    super.initState();
    _script = widget.initialScript;
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _converted => RomanUrduConverter.convert(_controller.text);

  String get _finalText {
    return _script == RomanUrduScript.roman ? _converted : _controller.text;
  }

  String get _finalScript {
    return _script == RomanUrduScript.english ? 'english' : 'urdu';
  }

  void _emit() {
    widget.onTextChanged(_finalText, _finalScript);
  }

  void _setScript(RomanUrduScript script) {
    if (_script == script) return;
    setState(() {
      _script = script;
    });
    _emit();
  }

  Widget _toggleButton(RomanUrduScript script, String label) {
    final selected = _script == script;
    return Expanded(
      child: InkWell(
        onTap: () => _setScript(script),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13),
          decoration: BoxDecoration(
            color: selected ? _amber : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: selected
                  ? Theme.of(context).colorScheme.onPrimary
                  : Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = _script != RomanUrduScript.english;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            children: [
              _toggleButton(RomanUrduScript.roman, 'Roman → اردو'),
              _toggleButton(RomanUrduScript.urdu, 'اردو'),
              _toggleButton(RomanUrduScript.english, 'English'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _controller,
          onChanged: (_) => setState(_emit),
          maxLines: 3,
          minLines: 1,
          textDirection: isUrdu ? TextDirection.rtl : TextDirection.ltr,
          style: TextStyle(
            fontFamily: isUrdu ? 'NotoNastaliqUrdu' : 'PlusJakartaSans',
            fontSize: isUrdu ? 18 : 15,
            height: isUrdu ? 2.0 : 1.4,
            letterSpacing: 0,
          ),
          decoration: InputDecoration(
            hintText: _script == RomanUrduScript.roman
                ? 'Type Roman — words turn Urdu as you type'
                : _script == RomanUrduScript.urdu
                    ? 'اردو میں لکھیں'
                    : 'Type here',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        if (_script == RomanUrduScript.roman) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _amber.withOpacity(0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _controller.text.trim().isEmpty ? 'عید مبارک' : _converted,
              textDirection: TextDirection.rtl,
              style: TextStyle(
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 20,
                height: 2.0,
                letterSpacing: 0,
                color: QalamDesign.accentText(context),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Type “Eid Mubarak” — it becomes عید مبارک. Words not in the '
            'dictionary stay as typed.',
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              color: QalamDesign.muted(context),
            ),
          ),
        ],
      ],
    );
  }
}
