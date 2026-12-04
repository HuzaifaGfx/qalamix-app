// Paper Maker — PDF builder smoke test (research plan §8).
//
// Builds a BISE-style English paper and an Urdu (Naskh) paper through
// the real buildPaperPdfBytes and checks the bytes are a valid PDF.
// This also proves the fonts load via rootBundle (they are declared
// under `fonts:` in pubspec, not under `assets:`).

import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/paper/paper_models.dart';
import 'package:qalam_studio/paper/paper_pdf.dart';

Paper _samplePaper({required bool urdu}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final mcqs = <PaperQuestion>[
    PaperQuestion(
      id: 'q1',
      sectionId: 's1',
      paperId: 'p1',
      type: PaperQuestionType.mcq,
      text: urdu ? 'قوت کی SI اکائی کیا ہے؟' : 'What is the SI unit of force?',
      marks: 1,
      order: 0,
      options: urdu
          ? const ['نیوٹن', 'جول', 'واٹ', 'پاسکل']
          : const ['Newton', 'Joule', 'Watt', 'Pascal'],
      correctOptionIndex: 0,
      subject: urdu ? 'فزکس' : 'Physics',
      className: '10',
      createdAt: now,
    ),
    PaperQuestion(
      id: 'q2',
      sectionId: 's1',
      paperId: 'p1',
      type: PaperQuestionType.mcq,
      text: urdu
          ? 'مندرجہ ذیل میں سے کون سی مقداری سمتیہ ہے؟'
          : 'Which of the following is a vector quantity?',
      marks: 1,
      order: 1,
      options: urdu
          ? const ['رفتار', 'فاصلہ', 'سمتار', 'وقت']
          : const ['Speed', 'Distance', 'Velocity', 'Time'],
      correctOptionIndex: 2,
      subject: urdu ? 'فزکس' : 'Physics',
      className: '10',
      createdAt: now,
    ),
  ];
  return Paper(
    id: 'p1',
    title: urdu ? 'ماہانہ ٹیسٹ — فزکس' : 'Monthly Test — Physics',
    schoolName: urdu ? 'گورنمنٹ ہائی سکول، لاہور' : 'Government High School, Lahore',
    className: '10',
    subject: urdu ? 'فزکس' : 'Physics',
    dateMs: now,
    timeAllowedMin: 60,
    targetMarks: 50,
    instructions: 'Attempt all questions.',
    showMarksOnPaper: true,
    showRollNoNameLines: true,
    includeAnswerKey: true,
    templateId: PaperTemplate.biseId,
    createdAt: now,
    updatedAt: now,
    sections: <PaperSection>[
      PaperSection(
        id: 's1',
        paperId: 'p1',
        letter: 'A',
        title: urdu ? 'کثیر الانتخابی سوالات' : 'Multiple Choice',
        order: 0,
        marksPerQuestionDefault: 1,
        questions: mcqs,
      ),
      PaperSection(
        id: 's2',
        paperId: 'p1',
        letter: 'B',
        title: urdu ? 'مختصر سوالات' : 'Short Questions',
        order: 1,
        marksPerQuestionDefault: 2,
        questions: <PaperQuestion>[
          PaperQuestion(
            id: 'q3',
            sectionId: 's2',
            paperId: 'p1',
            type: PaperQuestionType.short,
            text: urdu
                ? 'نیوٹن کا دوسرا قانون بیان کریں۔'
                : 'Define Newton\u2019s second law of motion.',
            marks: 2,
            order: 0,
            answerKeyText: urdu ? 'F = ma' : 'F = ma',
            subject: urdu ? 'فزکس' : 'Physics',
            className: '10',
            createdAt: now,
          ),
        ],
      ),
    ],
  );
}

void main() {
  // rootBundle.load needs the test binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('builds a BISE-style English paper PDF', () async {
    final bytes = await buildPaperPdfBytes(_samplePaper(urdu: false));
    expect(bytes.isNotEmpty, isTrue);
    expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    // 2 content pages + 1 answer-key page is 3+ pages; the file must
    // be a real multi-page document, not a stub.
    expect(bytes.length, greaterThan(10000));
  });

  test('builds an Urdu (Naskh) paper PDF', () async {
    final bytes = await buildPaperPdfBytes(_samplePaper(urdu: true));
    expect(bytes.isNotEmpty, isTrue);
    expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(10000));
  });

  test('paper file name is human-readable', () {
    final name = paperPdfFileName(_samplePaper(urdu: false));
    expect(name.startsWith('Qalamix_Physics_10_'), isTrue);
    expect(name.endsWith('.pdf'), isTrue);
  });
}
