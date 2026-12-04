// Paper Maker — vector A4 PDF builder (research plan §8).
//
// True A4 via PdfPageFormat.a4, margins 48 pt sides (~17 mm, safe for
// photocopy shops) / 36 pt top-bottom, pw.MultiPage auto-pagination,
// VECTOR text (pw.Text / Column / Row), NOT the raster path — sharp at
// any print size, selectable text, ~100–300 KB for a 3-page paper.
// Preview via PdfPreview (same bytes the printer gets).
//
// Fonts: PlusJakartaSans (already bundled) for English; Urdu default =
// Noto Naskh Arabic (compact, standard for exam papers). Nastaliq is
// NOT used — the prototype proved it overlaps/stacks in the stock `pdf`
// package (NO-GO, 29 Nov 2026).
//
// *** BUILD FLAG (prototype verdict, 29 Nov 2026): Urdu papers need
// `flutter build apk --dart-define=use_arabic=true`. The `pdf`
// package's `useArabic` defaults to false (useBidi=true); without the
// flag, letters still join but dates reverse (2026-11-29), equations
// jumble (10 = 1 × 10) and parentheses swap. The flag turns on the
// package's arabic.convert shaper. Release builds (CI included) MUST
// pass it, or Urdu papers print wrong. ***

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'paper_models.dart';

bool _containsUrdu(String s) {
  for (final c in s.runes) {
    if ((c >= 0x0600 && c <= 0x06FF) ||
        (c >= 0x0750 && c <= 0x077F) ||
        (c >= 0xFB50 && c <= 0xFDFF) ||
        (c >= 0xFE70 && c <= 0xFEFF)) {
      return true;
    }
  }
  return false;
}

String _safeExportFilePart(String name) {
  final cleaned = name
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (cleaned.isEmpty) return 'project';
  return cleaned.length > 40 ? cleaned.substring(0, 40) : cleaned;
}

/// Qalamix_<Subject>_<Class>_<yyyyMMdd_HHmm>.pdf — human-readable,
// as the plan requires.
String paperPdfFileName(Paper paper) {
  final now = DateTime.now();
  final stamp =
      '${now.year}${_two(now.month)}${_two(now.day)}_${_two(now.hour)}${_two(now.minute)}';
  return 'Qalamix_${_safeExportFilePart(paper.subject)}_'
      '${_safeExportFilePart(paper.className)}_$stamp.pdf';
}

String _two(int v) => v.toString().padLeft(2, '0');

String _dateLabel(int dateMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(dateMs);
  return '${_two(d.day)}-${_two(d.month)}-${d.year}';
}

String _timeLabel(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h hour${h > 1 ? 's' : ''}' : '$h hr $m min';
}

String _timeLabelUrdu(int minutes) {
  switch (minutes) {
    case 30:
      return '30 منٹ';
    case 60:
      return '1 گھنٹہ';
    case 90:
      return 'ڈیڑھ گھنٹہ';
    case 120:
      return '2 گھنٹے';
    case 180:
      return '3 گھنٹے';
    default:
      return '$minutes منٹ';
  }
}

/// Class number → Urdu class name (جماعت دہم etc.). Unknown values fall
/// back to the number itself.
const Map<String, String> _urduClassNames = <String, String>{
  '1': 'اول',
  '2': 'دوم',
  '3': 'سوم',
  '4': 'چہارم',
  '5': 'پنجم',
  '6': 'ششم',
  '7': 'ہفتم',
  '8': 'ہشتم',
  '9': 'نہم',
  '10': 'دہم',
  '11': 'گیارہویں',
  '12': 'بارہویں',
};

String _classLabel(String className, bool urdu) {
  if (!urdu) return '(Class $className)';
  final name = _urduClassNames[className.trim()];
  return name == null ? '(جماعت $className)' : '(جماعت $name)';
}

class _PaperFonts {
  static pw.Font? _jakarta;
  static pw.Font? _jakartaBold;
  static pw.Font? _naskh;
  static pw.Font? _naskhBold;

  static Future<void> _load() async {
    if (_jakarta != null) return;
    Future<pw.Font> load(String path) async =>
        pw.Font.ttf(await rootBundle.load(path));
    _jakarta = await load('assets/fonts/PlusJakartaSans-Regular.ttf');
    _jakartaBold = await load('assets/fonts/PlusJakartaSans-Bold.ttf');
    _naskh = await load('assets/fonts/NotoNaskhArabic-Regular.ttf');
    _naskhBold = await load('assets/fonts/NotoNaskhArabic-Bold.ttf');
  }

  static pw.Font jakarta(bool bold) => bold ? _jakartaBold! : _jakarta!;
  static pw.Font naskh(bool bold) => bold ? _naskhBold! : _naskh!;
}

/// Builds the full paper PDF. [includeAnswerKey] adds a clearly-marked
/// "Answer Key — Teacher's Copy" last page (never silently bundled:
/// the teacher removes it before photocopying).
Future<Uint8List> buildPaperPdfBytes(
  Paper paper, {
  bool? includeAnswerKey,
}) async {
  await _PaperFonts._load();
  final useKey = includeAnswerKey ?? paper.includeAnswerKey;

  // A paper is "Urdu" when its subject/title/school is Urdu — the whole
  // page then reads right-to-left with Urdu labels (وقت / کل نمبر /
  // تاریخ / نام / رول نمبر / نمبر), not just the questions. (Huzaifa's
  // correction, 29 Nov 2026: "Urdu right side se start honi chahiye".)
  final paperIsUrdu = _containsUrdu(paper.subject) ||
      _containsUrdu(paper.title) ||
      _containsUrdu(paper.schoolName);
  String marksLabel(int n) =>
      // No parentheses for Urdu: "(1 نمبر)" scrambles to ")نمبر (1" in
      // this PDF library's bidi pass (the number jumps outside the
      // brackets). "1 نمبر" reads correctly on its own.
      paperIsUrdu ? '$n نمبر' : '($n mark${n == 1 ? '' : 's'})';

  final doc = pw.Document();
  var questionNumber = 0;

  pw.TextStyle style(bool rtl, bool bold, double size, {double height = 1.4}) {
    final font = rtl ? _PaperFonts.naskh(bold) : _PaperFonts.jakarta(bold);
    return pw.TextStyle(font: font, fontSize: size, height: height);
  }

  pw.Widget urduAwareText(
    String text, {
    bool bold = false,
    double size = 11,
    double height = 1.4,
    pw.TextAlign? align,
  }) {
    final rtl = _containsUrdu(text);
    return pw.Text(
      text,
      textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
      // An RTL line left-aligned as a block looks like a mistake —
      // right-align it so the block hugs the right margin too.
      textAlign: align ?? (rtl ? pw.TextAlign.right : pw.TextAlign.left),
      style: style(rtl, bold, size, height: height),
    );
  }

  // One question block = one widget, so MultiPage keeps it together
  // (a long question's answer lines may still flow — allowed).
  // Marks are a SEPARATE widget, never appended to the question text:
  // "(1 mark)" inside an RTL line renders reversed ("(mark 1)").
  pw.Widget questionBlock(
    PaperQuestion q,
    PaperSection section,
    int number, {
    required bool twoColumnMcq,
  }) {
    final rtl = _containsUrdu(q.text);
    final children = <pw.Widget>[
      pw.Directionality(
        textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: urduAwareText('$number. ${q.text}', size: 11, height: 1.5),
            ),
            if (paper.showMarksOnPaper) ...[
              pw.SizedBox(width: 8),
              pw.Text(
                marksLabel(q.marks),
                // "(1 نمبر)" needs an explicit RTL direction: without
                // it the parens flip and it prints ")نمبر (1".
                textDirection:
                    paperIsUrdu ? pw.TextDirection.rtl : pw.TextDirection.ltr,
                style: style(paperIsUrdu, false, 10, height: 1.5),
              ),
            ],
          ],
        ),
      ),
    ];
    if (q.type == PaperQuestionType.mcq) {
      const labels = ['A', 'B', 'C', 'D'];
      final optionWidgets = <pw.Widget>[
        for (var i = 0; i < q.options.length; i++)
          pw.Expanded(
            child: pw.Text(
              '${labels[i]}. ${q.options[i]}',
              textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              style: style(rtl, false, 11, height: 1.5),
            ),
          ),
      ];
      children.add(pw.SizedBox(height: 3));
      if (twoColumnMcq) {
        // 2 × 2 grid for long MCQ sections.
        children.add(
          pw.Directionality(
            textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
            child: pw.Column(
              children: [
                pw.Row(children: optionWidgets.sublist(0, 2)),
                pw.SizedBox(height: 2),
                pw.Row(children: optionWidgets.sublist(2, 4)),
              ],
            ),
          ),
        );
      } else {
        children.add(
          pw.Directionality(
            textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
            child: pw.Row(children: optionWidgets),
          ),
        );
      }
    } else {
      // Ruled answer lines: 5 for short, 10 for long.
      final lines = q.type == PaperQuestionType.long ? 10 : 5;
      for (var i = 0; i < lines; i++) {
        children.add(
          pw.Container(
            height: 22,
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.5),
              ),
            ),
          ),
        );
      }
    }
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [...children, pw.SizedBox(height: 10)],
    );
  }

  final pageWidgets = <pw.Widget>[];
  for (final section in paper.sections) {
    if (section.questions.isEmpty) continue;
    final isSimple = paper.templateId == PaperTemplate.simpleId;
    if (!isSimple) {
      final subtotal = section.subtotal;
      // Section header is a Row (title + marks chip as separate
      // widgets): "(10 marks)" inside an RTL line renders reversed.
      // Urdu sections use "حصہ" + the Urdu letter (الف / ب / ج),
      // not the Latin A/B/C stored in the database.
      final sectionRtl = _containsUrdu(section.title);
      const urduLetters = <String, String>{
        'A': 'الف',
        'B': 'ب',
        'C': 'ج',
        'D': 'د',
        'E': 'ہ',
      };
      final sectionLetter = sectionRtl
          ? (urduLetters[section.letter] ?? section.letter)
          : section.letter;
      final sectionLabel = sectionRtl
          ? 'حصہ $sectionLetter — ${section.title}'
          : 'Section ${section.letter} — ${section.title}';
      pageWidgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6, bottom: 6),
          child: pw.Directionality(
            textDirection:
                sectionRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    sectionLabel,
                    textDirection: sectionRtl
                        ? pw.TextDirection.rtl
                        : pw.TextDirection.ltr,
                    style: style(sectionRtl, true, 12, height: 1.5),
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Text(
                  marksLabel(subtotal),
                  // Same paren rule as the question chip: explicit RTL.
                  textDirection:
                      paperIsUrdu ? pw.TextDirection.rtl : pw.TextDirection.ltr,
                  style: style(paperIsUrdu, false, 11, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      );
      if (section.instruction.trim().isNotEmpty) {
        pageWidgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: urduAwareText(section.instruction, size: 10),
          ),
        );
      }
    }
    final mcqCount =
        section.questions.where((q) => q.type == PaperQuestionType.mcq).length;
    final twoColumnMcq = mcqCount > 8;
    for (final q in section.questions) {
      questionNumber++;
      pageWidgets.add(
        questionBlock(
          q,
          section,
          questionNumber,
          // 2-column grid only when the question has all 4 options;
          // anything else falls back to the single row.
          twoColumnMcq: twoColumnMcq && q.options.length == 4,
        ),
      );
    }
  }

  final headerRtl = paperIsUrdu;
  // The title usually already contains the subject ("Monthly Test —
  // Physics"); appending it again prints it twice.
  final headerSubtitle = paper.title.contains(paper.subject)
      ? '${paper.title} ${_classLabel(paper.className, paperIsUrdu)}'
      : '${paper.title} — ${paper.subject} '
          '${_classLabel(paper.className, paperIsUrdu)}';

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(48, 36, 48, 36),
      header: (context) {
        final widgets = <pw.Widget>[
          pw.Center(
            child: pw.Text(
              paper.schoolName,
              textDirection:
                  headerRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              style: style(headerRtl, true, 16, height: 1.5),
            ),
          ),
          pw.Center(
            child: pw.Text(
              headerSubtitle,
              textDirection:
                  headerRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              style: style(headerRtl, false, 12, height: 1.5),
            ),
          ),
          pw.SizedBox(height: 4),
        ];
        if (context.pageNumber == 1) {
          // First page adds Time / Total Marks / Date + Name / Roll No.
          // For an Urdu paper the whole row reads right-to-left with
          // Urdu labels (وقت right, تاریخ left — BISE order).
          widgets.add(
            pw.Directionality(
              textDirection:
                  paperIsUrdu ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    paperIsUrdu
                        ? 'وقت: ${_timeLabelUrdu(paper.timeAllowedMin)}'
                        : 'Time: ${_timeLabel(paper.timeAllowedMin)}',
                    style: style(paperIsUrdu, false, 11),
                  ),
                  pw.Text(
                    paperIsUrdu
                        ? 'کل نمبر: ${paper.totalMarks}'
                        : 'Total Marks: ${paper.totalMarks}',
                    style: style(paperIsUrdu, false, 11),
                  ),
                  pw.Text(
                    paperIsUrdu
                        ? 'تاریخ: ${_dateLabel(paper.dateMs)}'
                        : 'Date: ${_dateLabel(paper.dateMs)}',
                    style: style(paperIsUrdu, false, 11),
                  ),
                ],
              ),
            ),
          );
          if (paper.showRollNoNameLines) {
            widgets.add(pw.SizedBox(height: 8));
            widgets.add(
              pw.Directionality(
                textDirection:
                    paperIsUrdu ? pw.TextDirection.rtl : pw.TextDirection.ltr,
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      paperIsUrdu
                          ? 'نام: ______________________'
                          : 'Name: ______________________',
                      style: style(paperIsUrdu, false, 11),
                    ),
                    pw.Text(
                      paperIsUrdu
                          ? 'رول نمبر: __________'
                          : 'Roll No: __________',
                      style: style(paperIsUrdu, false, 11),
                    ),
                  ],
                ),
              ),
            );
          }
          if (paper.instructions.trim().isNotEmpty) {
            widgets.add(pw.SizedBox(height: 6));
            widgets.add(
              urduAwareText(
                paperIsUrdu
                    ? 'ہدایات: ${paper.instructions}'
                    : 'Instructions: ${paper.instructions}',
                size: 10,
                height: 1.4,
              ),
            );
          }
        }
        widgets.add(pw.SizedBox(height: 6));
        widgets.add(pw.Divider(thickness: 1));
        return pw.Column(children: widgets);
      },
      footer: (context) => pw.Directionality(
        textDirection:
            paperIsUrdu ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              paper.schoolName,
              // The footer used to always use Jakarta — an Urdu school
              // name rendered as tofu boxes. Pick the font by language.
              style: pw.TextStyle(
                font: _containsUrdu(paper.schoolName)
                    ? _PaperFonts.naskh(false)
                    : _PaperFonts.jakarta(false),
                fontSize: 9,
                color: PdfColors.grey600,
              ),
            ),
            pw.Text(
              'Page ${context.pageNumber} of ${context.pagesCount}',
              style: pw.TextStyle(
                font: _PaperFonts.jakarta(false),
                fontSize: 9,
                color: PdfColors.grey600,
              ),
            ),
          ],
        ),
      ),
      build: (context) => pageWidgets,
    ),
  );

  if (useKey) {
    // Answer key as a clearly-marked last page — the teacher removes
    // it before photocopying. Never silently bundled.
    final keyWidgets = <pw.Widget>[
      pw.Center(
        child: pw.Text(
          paperIsUrdu
              ? 'جوابی کلید — استاد کی نقل'
              : 'Answer Key — Teacher\u2019s Copy',
          textDirection:
              paperIsUrdu ? pw.TextDirection.rtl : pw.TextDirection.ltr,
          style: style(paperIsUrdu, true, 14),
        ),
      ),
      pw.Center(
        child: pw.Text(
          paperIsUrdu
              ? 'سوالنامے کے ساتھ تقسیم نہ کریں۔'
              : 'Do not distribute with the question paper.',
          textDirection:
              paperIsUrdu ? pw.TextDirection.rtl : pw.TextDirection.ltr,
          style: pw.TextStyle(
            font: paperIsUrdu
                ? _PaperFonts.naskh(false)
                : _PaperFonts.jakarta(false),
            fontSize: 10,
            color: PdfColors.grey600,
          ),
        ),
      ),
      pw.SizedBox(height: 10),
      pw.Divider(thickness: 1),
      pw.SizedBox(height: 6),
    ];
    var n = 0;
    for (final section in paper.sections) {
      for (final q in section.questions) {
        n++;
        String answer;
        String prefix = '$n. ';
        if (q.type == PaperQuestionType.mcq) {
          const labels = ['A', 'B', 'C', 'D'];
          final idx = q.correctOptionIndex;
          if (idx == null) {
            answer = '—';
          } else {
            prefix = '$n. ${labels[idx]}. ';
            answer = q.options[idx];
          }
        } else {
          answer = (q.answerKeyText ?? '').trim().isEmpty
              ? '—'
              : q.answerKeyText!.trim();
        }
        // Number + option letter in their own LTR text, answer in its
        // own text: "1. A. نیوٹن" in one string scrambles to
        // "A. 1. نیوٹن" in this PDF library's bidi pass.
        keyWidgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Directionality(
              textDirection: _containsUrdu(answer)
                  ? pw.TextDirection.rtl
                  : pw.TextDirection.ltr,
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    prefix,
                    style: style(false, false, 11, height: 1.5),
                  ),
                  pw.Expanded(
                    child: urduAwareText(answer, size: 11, height: 1.5),
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(48, 36, 48, 36),
        build: (context) => keyWidgets,
      ),
    );
  }

  return doc.save();
}

// ----- Export trio (same patterns as the studio export) -----

const _mediaChannel = MethodChannel('com.qalam.studio/media');

Future<String> savePaperPdf(Uint8List bytes, String fileName) async {
  String savedLoc = '';
  if (Platform.isAndroid) {
    savedLoc = await _mediaChannel.invokeMethod<String>(
          'savePdfToDownloads',
          {'bytes': bytes, 'name': fileName},
        ) ??
        '';
  }
  if (savedLoc.isEmpty) {
    final extDir = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final outDir = Directory(p.join(extDir.path, 'Qalamix'));
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    final outPath = p.join(outDir.path, fileName);
    await File(outPath).writeAsBytes(bytes);
    savedLoc = outPath;
  }
  return savedLoc;
}

Future<void> sharePaperPdf(
  Uint8List bytes,
  String fileName, {
  String? text,
}) async {
  final tmpDir = await getTemporaryDirectory();
  final tmpPath = p.join(tmpDir.path, fileName);
  await File(tmpPath).writeAsBytes(bytes);
  await Share.shareXFiles([XFile(tmpPath)], text: text ?? fileName);
}

Future<void> printPaperPdf(Uint8List bytes) async {
  await Printing.layoutPdf(onLayout: (_) async => bytes);
}
