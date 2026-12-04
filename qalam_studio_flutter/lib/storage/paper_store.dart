// Paper Maker — storage (research plan §8, build order step 2).
//
// Own database file (qalamix_papers.db) so the projects DB is never
// touched — no migration risk. Tables: papers, sections, questions.
// The Question Bank IS the questions table: every saved question is
// automatically in the bank (no separate "add to bank" step), filtered
// by subject + class + type + search text, de-duplicated by text.

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../paper/paper_models.dart';

class PaperStore {
  PaperStore._();
  static final PaperStore instance = PaperStore._();
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(docsDir.path, 'qalamix_papers.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE papers (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            school_name TEXT NOT NULL,
            class_name TEXT NOT NULL,
            subject TEXT NOT NULL,
            date_ms INTEGER NOT NULL,
            time_allowed_min INTEGER NOT NULL,
            target_marks INTEGER,
            instructions TEXT NOT NULL,
            show_marks INTEGER NOT NULL,
            show_roll_no INTEGER NOT NULL,
            include_answer_key INTEGER NOT NULL,
            template_id TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE sections (
            id TEXT PRIMARY KEY,
            paper_id TEXT NOT NULL,
            letter TEXT NOT NULL,
            title TEXT NOT NULL,
            instruction TEXT NOT NULL,
            sort_order INTEGER NOT NULL,
            marks_default INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE questions (
            id TEXT PRIMARY KEY,
            section_id TEXT NOT NULL,
            paper_id TEXT NOT NULL,
            type TEXT NOT NULL,
            text TEXT NOT NULL,
            marks INTEGER NOT NULL,
            sort_order INTEGER NOT NULL,
            options_json TEXT NOT NULL,
            correct_option INTEGER,
            answer_key_text TEXT,
            subject TEXT NOT NULL,
            class_name TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_sections_paper ON sections(paper_id, sort_order)',
        );
        await db.execute(
          'CREATE INDEX idx_questions_section ON questions(section_id, sort_order)',
        );
        // The bank index: filter by subject + class + type.
        await db.execute(
          'CREATE INDEX idx_questions_bank ON questions(subject, class_name, type)',
        );
      },
    );
    return _db!;
  }

  // ----- Papers -----

  /// Creates a paper WITH its default sections (per template). The
  /// teacher deletes what they don't need — 1 tap each.
  Future<Paper> createPaper(Paper paper) async {
    final db = await database;
    await db.insert('papers', paper.toMap());
    final specs = defaultSectionSpecs(paper.templateId);
    for (var i = 0; i < specs.length; i++) {
      final spec = specs[i];
      await db.insert(
        'sections',
        PaperSection(
          id: newPaperId(),
          paperId: paper.id,
          letter: spec.letter,
          title: spec.title,
          instruction: spec.instruction,
          order: i,
          marksPerQuestionDefault: spec.marksPerQuestionDefault,
        ).toMap(),
      );
    }
    return (await getPaper(paper.id))!;
  }

  Future<Paper?> getPaper(String id) async {
    final db = await database;
    final paperRows =
        await db.query('papers', where: 'id = ?', whereArgs: [id]);
    if (paperRows.isEmpty) return null;
    final paper = Paper.fromMap(paperRows.first);
    final sectionRows = await db.query(
      'sections',
      where: 'paper_id = ?',
      whereArgs: [id],
      orderBy: 'sort_order ASC',
    );
    final sections = <PaperSection>[];
    for (final sRow in sectionRows) {
      final section = PaperSection.fromMap(sRow);
      final qRows = await db.query(
        'questions',
        where: 'section_id = ?',
        whereArgs: [section.id],
        orderBy: 'sort_order ASC',
      );
      sections.add(
        section.copyWith(
          questions: qRows.map(PaperQuestion.fromMap).toList(),
        ),
      );
    }
    return paper.copyWith(sections: sections);
  }

  Future<List<Paper>> listPapers() async {
    final db = await database;
    final rows = await db.query('papers', orderBy: 'updated_at DESC');
    final papers = <Paper>[];
    for (final row in rows) {
      final paper = Paper.fromMap(row);
      // List rows need counts only — one cheap query per paper.
      final counts = await db.rawQuery(
        'SELECT COUNT(*) AS qc, COALESCE(SUM(marks), 0) AS tm '
        'FROM questions WHERE paper_id = ?',
        [paper.id],
      );
      final qc = counts.first['qc'] as int? ?? 0;
      final tm = counts.first['tm'] as int? ?? 0;
      papers.add(_PaperListView(paper, qc, tm));
    }
    return papers;
  }

  Future<void> updatePaper(Paper paper) async {
    final db = await database;
    await db.update(
      'papers',
      paper.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch).toMap(),
      where: 'id = ?',
      whereArgs: [paper.id],
    );
  }

  Future<void> deletePaper(String id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('questions', where: 'paper_id = ?', whereArgs: [id]);
      await txn.delete('sections', where: 'paper_id = ?', whereArgs: [id]);
      await txn.delete('papers', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Deep copy: "(Copy)" in the title, new ids everywhere, same
  /// questions. The reuse loop is the retention feature — duplicate,
  /// edit 3 questions, export: ~2 minutes.
  Future<Paper> duplicatePaper(String id) async {
    final source = await getPaper(id);
    if (source == null) throw StateError('Paper not found: $id');
    final now = DateTime.now().millisecondsSinceEpoch;
    final copy = Paper(
      id: newPaperId(),
      title: '${source.title} (Copy)',
      schoolName: source.schoolName,
      className: source.className,
      subject: source.subject,
      dateMs: now,
      timeAllowedMin: source.timeAllowedMin,
      targetMarks: source.targetMarks,
      instructions: source.instructions,
      showMarksOnPaper: source.showMarksOnPaper,
      showRollNoNameLines: source.showRollNoNameLines,
      includeAnswerKey: source.includeAnswerKey,
      templateId: source.templateId,
      createdAt: now,
      updatedAt: now,
    );
    final db = await database;
    await db.insert('papers', copy.toMap());
    for (final section in source.sections) {
      final newSectionId = newPaperId();
      await db.insert(
        'sections',
        PaperSection(
          id: newSectionId,
          paperId: copy.id,
          letter: section.letter,
          title: section.title,
          instruction: section.instruction,
          order: section.order,
          marksPerQuestionDefault: section.marksPerQuestionDefault,
        ).toMap(),
      );
      for (final q in section.questions) {
        // Fresh id per copied question — reusing the source id would
        // collide on the PRIMARY KEY.
        await db.insert(
          'questions',
          PaperQuestion(
            id: newPaperId(),
            sectionId: newSectionId,
            paperId: copy.id,
            type: q.type,
            text: q.text,
            marks: q.marks,
            order: q.order,
            options: List<String>.from(q.options),
            correctOptionIndex: q.correctOptionIndex,
            answerKeyText: q.answerKeyText,
            subject: q.subject,
            className: q.className,
            createdAt: now,
          ).toMap(),
        );
      }
    }
    return (await getPaper(copy.id))!;
  }

  /// School name remembered from the last paper — prefill on Setup.
  Future<String?> lastSchoolName() async {
    final db = await database;
    final rows = await db.query(
      'papers',
      columns: ['school_name'],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final name = rows.first['school_name'] as String?;
    return (name == null || name.trim().isEmpty) ? null : name;
  }

  // ----- Sections -----

  Future<PaperSection> addSection({
    required String paperId,
    required String title,
    int marksPerQuestionDefault = 2,
    String instruction = '',
  }) async {
    final db = await database;
    final rows = await db.query(
      'sections',
      where: 'paper_id = ?',
      whereArgs: [paperId],
      orderBy: 'sort_order DESC',
      limit: 1,
    );
    final order =
        rows.isEmpty ? 0 : (rows.first['sort_order'] as int? ?? 0) + 1;
    // Letters follow the count: A, B, C, D… (simple template keeps '').
    final paper = await getPaper(paperId);
    final letter = paper != null && paper.templateId == PaperTemplate.simpleId
        ? ''
        : String.fromCharCode('A'.codeUnitAt(0) + order);
    final section = PaperSection(
      id: newPaperId(),
      paperId: paperId,
      letter: letter,
      title: title,
      instruction: instruction,
      order: order,
      marksPerQuestionDefault: marksPerQuestionDefault,
    );
    await db.insert('sections', section.toMap());
    await _touchPaper(db, paperId);
    return section;
  }

  Future<void> updateSection(PaperSection section) async {
    final db = await database;
    await db.update(
      'sections',
      section.toMap(),
      where: 'id = ?',
      whereArgs: [section.id],
    );
    await _touchPaper(db, section.paperId);
  }

  Future<void> deleteSection(String sectionId) async {
    final db = await database;
    final rows = await db.query(
      'sections',
      columns: ['paper_id'],
      where: 'id = ?',
      whereArgs: [sectionId],
    );
    final paperId = rows.isEmpty ? null : rows.first['paper_id'] as String?;
    await db.transaction((txn) async {
      await txn.delete(
        'questions',
        where: 'section_id = ?',
        whereArgs: [sectionId],
      );
      await txn.delete('sections', where: 'id = ?', whereArgs: [sectionId]);
    });
    if (paperId != null) await _touchPaper(db, paperId);
  }

  // ----- Questions -----

  Future<PaperQuestion> addQuestion(PaperQuestion question) async {
    final db = await database;
    await db.insert('questions', question.toMap());
    await _touchPaper(db, question.paperId);
    return question;
  }

  Future<void> updateQuestion(PaperQuestion question) async {
    final db = await database;
    await db.update(
      'questions',
      question.toMap(),
      where: 'id = ?',
      whereArgs: [question.id],
    );
    await _touchPaper(db, question.paperId);
  }

  Future<void> deleteQuestion(String questionId) async {
    final db = await database;
    final rows = await db.query(
      'questions',
      columns: ['paper_id'],
      where: 'id = ?',
      whereArgs: [questionId],
    );
    final paperId = rows.isEmpty ? null : rows.first['paper_id'] as String?;
    await db.delete('questions', where: 'id = ?', whereArgs: [questionId]);
    if (paperId != null) await _touchPaper(db, paperId);
  }

  /// Reorder questions inside one section (drag handle). [orderedIds]
  /// is the full new order for that section.
  Future<void> reorderQuestions(
    String sectionId,
    List<String> orderedIds,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      for (var i = 0; i < orderedIds.length; i++) {
        await txn.update(
          'questions',
          {'sort_order': i},
          where: 'id = ? AND section_id = ?',
          whereArgs: [orderedIds[i], sectionId],
        );
      }
    });
  }

  // ----- Question Bank -----

  /// The teacher's past questions: every saved question, newest first,
  /// de-duplicated by text + subject + class + type. Tap adds a COPY
  /// to the current section (marks editable after).
  Future<List<PaperQuestion>> bankQuestions({
    String? subject,
    String? className,
    PaperQuestionType? type,
    String? search,
    int limit = 100,
  }) async {
    final db = await database;
    final where = <String>[];
    final args = <Object?>[];
    if (subject != null && subject.trim().isNotEmpty) {
      where.add('subject = ?');
      args.add(subject.trim());
    }
    if (className != null && className.trim().isNotEmpty) {
      where.add('class_name = ?');
      args.add(className.trim());
    }
    if (type != null) {
      where.add('type = ?');
      args.add(type.dbValue);
    }
    if (search != null && search.trim().isNotEmpty) {
      where.add('text LIKE ?');
      args.add('%${search.trim()}%');
    }
    final rows = await db.query(
      'questions',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
      limit: limit * 3, // over-fetch, then de-duplicate below
    );
    final seen = <String>{};
    final out = <PaperQuestion>[];
    for (final row in rows) {
      final q = PaperQuestion.fromMap(row);
      final key =
          '${q.text.trim().toLowerCase()}|${q.subject}|${q.className}|${q.type.name}';
      if (seen.add(key)) out.add(q);
      if (out.length >= limit) break;
    }
    return out;
  }

  Future<List<String>> bankSubjects() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT subject FROM questions '
      'WHERE subject != "" ORDER BY subject ASC',
    );
    return rows.map((r) => r['subject'] as String).toList();
  }

  /// Distinct classes present in the bank, for the bank Class filter.
  Future<List<String>> bankClasses() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT class_name FROM questions '
      'WHERE class_name != "" ORDER BY class_name ASC',
    );
    return rows.map((r) => r['class_name'] as String).toList();
  }

  Future<void> _touchPaper(Database db, String paperId) async {
    await db.update(
      'papers',
      {'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [paperId],
    );
  }
}

/// List view: a paper with its question count and computed total,
/// without loading every question.
class _PaperListView extends Paper {
  _PaperListView(Paper paper, this.questionCountValue, this.totalMarksValue)
      : super(
          id: paper.id,
          title: paper.title,
          schoolName: paper.schoolName,
          className: paper.className,
          subject: paper.subject,
          dateMs: paper.dateMs,
          timeAllowedMin: paper.timeAllowedMin,
          targetMarks: paper.targetMarks,
          instructions: paper.instructions,
          showMarksOnPaper: paper.showMarksOnPaper,
          showRollNoNameLines: paper.showRollNoNameLines,
          includeAnswerKey: paper.includeAnswerKey,
          templateId: paper.templateId,
          createdAt: paper.createdAt,
          updatedAt: paper.updatedAt,
          sections: paper.sections,
        );

  final int questionCountValue;
  final int totalMarksValue;

  @override
  int get questionCount => questionCountValue;

  @override
  int get totalMarks => totalMarksValue;
}
