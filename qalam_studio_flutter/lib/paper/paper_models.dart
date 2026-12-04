// Paper Maker — models (research plan §8).
//
// Paper: id, title (exam title), schoolName, className, subject,
// dateMs, timeAllowedMin, targetMarks (Setup target — the header prints
// the COMPUTED total; a mismatch shows a warning, never a wrong total),
// instructions, showMarksOnPaper, showRollNoNameLines,
// includeAnswerKey (last page, teacher-only), templateId
// (bise | school | simple), createdAt, updatedAt.
// Section: id, paperId, letter (A/B/C), title, instruction, order,
// marksPerQuestionDefault. Question: id, sectionId, paperId (denormalised
// for the bank), type (mcq | short | long), text, marks, order,
// options[4] (mcq only), correctOptionIndex, answerKeyText
// (teacher-only), subject + className (denormalised for the bank).
//
// Question numbers are continuous 1…N across the whole paper (BISE
// convention) — computed at render time, never stored.

import 'dart:convert';

String newPaperId() =>
    '${DateTime.now().microsecondsSinceEpoch}_${(1000 + DateTime.now().millisecond % 9000)}';

int _asInt(dynamic raw, int fallback) {
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim()) ?? fallback;
  return fallback;
}

bool _asBool(dynamic raw, bool fallback) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  if (raw is String) {
    final v = raw.trim().toLowerCase();
    if (v == 'true' || v == '1' || v == 'yes') return true;
    if (v == 'false' || v == '0' || v == 'no') return false;
  }
  return fallback;
}

String _asString(dynamic raw, String fallback) {
  if (raw == null) return fallback;
  if (raw is String) return raw;
  return raw.toString();
}

enum PaperQuestionType { mcq, short, long }

extension PaperQuestionTypeLabel on PaperQuestionType {
  String get label => switch (this) {
        PaperQuestionType.mcq => 'MCQ',
        PaperQuestionType.short => 'Short',
        PaperQuestionType.long => 'Long',
      };

  String get dbValue => name;
}

PaperQuestionType paperQuestionTypeFromDb(String raw) =>
    PaperQuestionType.values.firstWhere(
      (t) => t.name == raw,
      orElse: () => PaperQuestionType.short,
    );

class PaperQuestion {
  const PaperQuestion({
    required this.id,
    required this.sectionId,
    required this.paperId,
    required this.type,
    required this.text,
    required this.marks,
    required this.order,
    this.options = const <String>[],
    this.correctOptionIndex,
    this.answerKeyText,
    this.subject = '',
    this.className = '',
    required this.createdAt,
  });

  final String id;
  final String sectionId;
  final String paperId;
  final PaperQuestionType type;
  final String text;
  final int marks;
  final int order;
  final List<String> options;
  final int? correctOptionIndex;
  final String? answerKeyText;
  final String subject;
  final String className;
  final int createdAt;

  /// MCQ needs 4 options and exactly one correct answer; every
  /// question needs text and marks >= 1. Save is disabled until valid.
  bool get isValid {
    if (text.trim().isEmpty || marks < 1) return false;
    if (type == PaperQuestionType.mcq) {
      if (options.length != 4) return false;
      if (options.any((o) => o.trim().isEmpty)) return false;
      if (correctOptionIndex == null ||
          correctOptionIndex! < 0 ||
          correctOptionIndex! > 3) {
        return false;
      }
    }
    return true;
  }

  PaperQuestion copyWith({
    String? sectionId,
    PaperQuestionType? type,
    String? text,
    int? marks,
    int? order,
    List<String>? options,
    int? correctOptionIndex,
    String? answerKeyText,
    String? subject,
    String? className,
  }) =>
      PaperQuestion(
        id: id,
        sectionId: sectionId ?? this.sectionId,
        paperId: paperId,
        type: type ?? this.type,
        text: text ?? this.text,
        marks: marks ?? this.marks,
        order: order ?? this.order,
        options: options ?? this.options,
        correctOptionIndex: correctOptionIndex ?? this.correctOptionIndex,
        answerKeyText: answerKeyText ?? this.answerKeyText,
        subject: subject ?? this.subject,
        className: className ?? this.className,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'section_id': sectionId,
        'paper_id': paperId,
        'type': type.dbValue,
        'text': text,
        'marks': marks,
        'sort_order': order,
        'options_json': jsonEncode(options),
        'correct_option': correctOptionIndex,
        'answer_key_text': answerKeyText,
        'subject': subject,
        'class_name': className,
        'created_at': createdAt,
      };

  factory PaperQuestion.fromMap(Map<String, Object?> map) {
    List<String> options = const <String>[];
    final rawOptions = map['options_json'];
    if (rawOptions is String && rawOptions.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawOptions);
        if (decoded is List) {
          options = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
    }
    return PaperQuestion(
      id: _asString(map['id'], ''),
      sectionId: _asString(map['section_id'], ''),
      paperId: _asString(map['paper_id'], ''),
      type: paperQuestionTypeFromDb(_asString(map['type'], 'short')),
      text: _asString(map['text'], ''),
      marks: _asInt(map['marks'], 1),
      order: _asInt(map['sort_order'], 0),
      options: options,
      correctOptionIndex: map['correct_option'] == null
          ? null
          : _asInt(map['correct_option'], -1) < 0
              ? null
              : _asInt(map['correct_option'], 0),
      answerKeyText: map['answer_key_text'] as String?,
      subject: _asString(map['subject'], ''),
      className: _asString(map['class_name'], ''),
      createdAt: _asInt(map['created_at'], 0),
    );
  }
}

class PaperSection {
  const PaperSection({
    required this.id,
    required this.paperId,
    required this.letter,
    required this.title,
    this.instruction = '',
    required this.order,
    required this.marksPerQuestionDefault,
    this.questions = const <PaperQuestion>[],
  });

  final String id;
  final String paperId;
  final String letter;
  final String title;
  final String instruction;
  final int order;
  final int marksPerQuestionDefault;
  final List<PaperQuestion> questions;

  int get subtotal => questions.fold<int>(0, (sum, q) => sum + q.marks);

  PaperSection copyWith({
    String? letter,
    String? title,
    String? instruction,
    int? order,
    int? marksPerQuestionDefault,
    List<PaperQuestion>? questions,
  }) =>
      PaperSection(
        id: id,
        paperId: paperId,
        letter: letter ?? this.letter,
        title: title ?? this.title,
        instruction: instruction ?? this.instruction,
        order: order ?? this.order,
        marksPerQuestionDefault:
            marksPerQuestionDefault ?? this.marksPerQuestionDefault,
        questions: questions ?? this.questions,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'paper_id': paperId,
        'letter': letter,
        'title': title,
        'instruction': instruction,
        'sort_order': order,
        'marks_default': marksPerQuestionDefault,
      };

  factory PaperSection.fromMap(Map<String, Object?> map) => PaperSection(
        id: _asString(map['id'], ''),
        paperId: _asString(map['paper_id'], ''),
        letter: _asString(map['letter'], ''),
        title: _asString(map['title'], ''),
        instruction: _asString(map['instruction'], ''),
        order: _asInt(map['sort_order'], 0),
        marksPerQuestionDefault: _asInt(map['marks_default'], 1),
      );
}

class Paper {
  const Paper({
    required this.id,
    required this.title,
    required this.schoolName,
    required this.className,
    required this.subject,
    required this.dateMs,
    required this.timeAllowedMin,
    this.targetMarks,
    this.instructions = 'Attempt all questions.',
    this.showMarksOnPaper = true,
    this.showRollNoNameLines = true,
    this.includeAnswerKey = false,
    this.templateId = PaperTemplate.biseId,
    required this.createdAt,
    required this.updatedAt,
    this.sections = const <PaperSection>[],
  });

  final String id;
  final String title;
  final String schoolName;
  final String className;
  final String subject;
  final int dateMs;
  final int timeAllowedMin;
  final int? targetMarks;
  final String instructions;
  final bool showMarksOnPaper;
  final bool showRollNoNameLines;
  final bool includeAnswerKey;
  final String templateId;
  final int createdAt;
  final int updatedAt;
  final List<PaperSection> sections;

  /// Computed total — the header prints THIS, never the target.
  int get totalMarks => sections.fold<int>(0, (sum, s) => sum + s.subtotal);

  int get questionCount =>
      sections.fold<int>(0, (sum, s) => sum + s.questions.length);

  /// True when the computed total disagrees with the Setup target.
  bool get hasMarksMismatch =>
      targetMarks != null && targetMarks! > 0 && totalMarks != targetMarks;

  Paper copyWith({
    String? title,
    String? schoolName,
    String? className,
    String? subject,
    int? dateMs,
    int? timeAllowedMin,
    int? targetMarks,
    // copyWith uses `?? this.targetMarks`, so clearing the Total
    // Marks field in edit mode used to silently keep the old target.
    bool clearTargetMarks = false,
    String? instructions,
    bool? showMarksOnPaper,
    bool? showRollNoNameLines,
    bool? includeAnswerKey,
    String? templateId,
    int? updatedAt,
    List<PaperSection>? sections,
  }) =>
      Paper(
        id: id,
        title: title ?? this.title,
        schoolName: schoolName ?? this.schoolName,
        className: className ?? this.className,
        subject: subject ?? this.subject,
        dateMs: dateMs ?? this.dateMs,
        timeAllowedMin: timeAllowedMin ?? this.timeAllowedMin,
        targetMarks:
            clearTargetMarks ? null : (targetMarks ?? this.targetMarks),
        instructions: instructions ?? this.instructions,
        showMarksOnPaper: showMarksOnPaper ?? this.showMarksOnPaper,
        showRollNoNameLines: showRollNoNameLines ?? this.showRollNoNameLines,
        includeAnswerKey: includeAnswerKey ?? this.includeAnswerKey,
        templateId: templateId ?? this.templateId,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        sections: sections ?? this.sections,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'school_name': schoolName,
        'class_name': className,
        'subject': subject,
        'date_ms': dateMs,
        'time_allowed_min': timeAllowedMin,
        'target_marks': targetMarks,
        'instructions': instructions,
        'show_marks': showMarksOnPaper ? 1 : 0,
        'show_roll_no': showRollNoNameLines ? 1 : 0,
        'include_answer_key': includeAnswerKey ? 1 : 0,
        'template_id': templateId,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory Paper.fromMap(Map<String, Object?> map) => Paper(
        id: _asString(map['id'], ''),
        title: _asString(map['title'], ''),
        schoolName: _asString(map['school_name'], ''),
        className: _asString(map['class_name'], ''),
        subject: _asString(map['subject'], ''),
        dateMs: _asInt(map['date_ms'], 0),
        timeAllowedMin: _asInt(map['time_allowed_min'], 60),
        targetMarks:
            map['target_marks'] == null ? null : _asInt(map['target_marks'], 0),
        instructions: _asString(map['instructions'], 'Attempt all questions.'),
        showMarksOnPaper: _asBool(map['show_marks'], true),
        showRollNoNameLines: _asBool(map['show_roll_no'], true),
        includeAnswerKey: _asBool(map['include_answer_key'], false),
        templateId: _asString(map['template_id'], PaperTemplate.biseId),
        createdAt: _asInt(map['created_at'], 0),
        updatedAt: _asInt(map['updated_at'], 0),
      );
}

/// The 3 paper templates (plan §8.5). BISE-style is the default:
/// A: 10 × 1 MCQ, B: 10 × 2 short, C: 4 × 5 long = 50 marks.
/// (Arithmetic verified: 10 + 20 + 20 = 50.)
class PaperTemplate {
  const PaperTemplate({
    required this.id,
    required this.name,
    required this.description,
  });

  static const String biseId = 'bise';
  static const String schoolId = 'school';
  static const String simpleId = 'simple';

  final String id;
  final String name;
  final String description;

  static const List<PaperTemplate> all = <PaperTemplate>[
    PaperTemplate(
      id: biseId,
      name: 'BISE-style',
      description: 'Sections A (MCQ), B (Short), C (Long) — 50 marks',
    ),
    PaperTemplate(
      id: schoolId,
      name: 'School-style',
      description: 'MCQ + Short questions only',
    ),
    PaperTemplate(
      id: simpleId,
      name: 'Simple',
      description: 'One numbered list, no sections',
    ),
  ];

  static PaperTemplate byId(String id) => all.firstWhere(
        (t) => t.id == id,
        orElse: () => all.first,
      );
}

/// Default sections a new paper ships with, per template. The teacher
/// deletes what they don't need (1 tap each) — the single biggest
/// time-saver in the whole flow.
class PaperSectionSpec {
  const PaperSectionSpec({
    required this.letter,
    required this.title,
    this.instruction = '',
    required this.marksPerQuestionDefault,
  });

  final String letter;
  final String title;
  final String instruction;
  final int marksPerQuestionDefault;
}

List<PaperSectionSpec> defaultSectionSpecs(String templateId) {
  switch (templateId) {
    case PaperTemplate.schoolId:
      return const <PaperSectionSpec>[
        PaperSectionSpec(
          letter: 'A',
          title: 'Multiple Choice',
          marksPerQuestionDefault: 1,
        ),
        PaperSectionSpec(
          letter: 'B',
          title: 'Short Questions',
          marksPerQuestionDefault: 2,
        ),
      ];
    case PaperTemplate.simpleId:
      return const <PaperSectionSpec>[
        PaperSectionSpec(
          letter: '',
          title: 'Questions',
          marksPerQuestionDefault: 2,
        ),
      ];
    case PaperTemplate.biseId:
    default:
      return const <PaperSectionSpec>[
        PaperSectionSpec(
          letter: 'A',
          title: 'Multiple Choice',
          marksPerQuestionDefault: 1,
        ),
        PaperSectionSpec(
          letter: 'B',
          title: 'Short Questions',
          marksPerQuestionDefault: 2,
        ),
        PaperSectionSpec(
          letter: 'C',
          title: 'Long Questions',
          marksPerQuestionDefault: 5,
        ),
      ];
  }
}
