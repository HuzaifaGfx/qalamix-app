// Paper Maker — S3 Builder + S4 Question sheet + S5 Preview + S6 Bank
// (research plan §8).
//
// S3: sections as collapsible cards (header = "Section A — Multiple
// Choice" + subtotal chip + Add Question + section menu); question
// rows (number, type icon, truncated text, marks chip, drag handle);
// sticky live-total bar (amber on target, red + "N marks short" off
// target); + Add Section, Preview, From Bank, ⋮ menu.
// S4: bottom sheet — type chips, question text, MCQ options A–D +
// correct radio, marks stepper, Save / Save & Add Next / Cancel,
// Delete in edit mode. Save is disabled until the question is valid.
// S5: live A4 preview (PdfPreview, same bytes the printer gets) +
// marks-check banner + Save PDF / Share / Print.
// S6: Question Bank — past questions, filter by subject + class +
// type + search; tap adds a COPY to the current section.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../paper/paper_models.dart';
import '../paper/paper_pdf.dart';
import '../storage/paper_store.dart';
import 'design_system.dart';
import 'paper_screens.dart';

// ---------------------------------------------------------------- S3 ---

class PaperBuilderScreen extends StatefulWidget {
  const PaperBuilderScreen({super.key, required this.paperId});

  final String paperId;

  @override
  State<PaperBuilderScreen> createState() => _PaperBuilderScreenState();
}

class _PaperBuilderScreenState extends State<PaperBuilderScreen> {
  Paper? _paper;
  bool _loading = true;
  final Set<String> _collapsed = <String>{};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final paper = await PaperStore.instance.getPaper(widget.paperId);
    if (!mounted) return;
    setState(() {
      _paper = paper;
      _loading = false;
    });
  }

  Future<void> _openPreview() async {
    if (_paper == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PaperPreviewScreen(paperId: _paper!.id),
      ),
    );
    await _reload();
  }

  Future<void> _openSettings() async {
    if (_paper == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PaperSetupScreen(paper: _paper),
      ),
    );
    await _reload();
  }

  Future<void> _duplicate() async {
    if (_paper == null) return;
    await PaperStore.instance.duplicatePaper(_paper!.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Paper duplicated — find it in My Papers')),
    );
  }

  Future<void> _deletePaper() async {
    final paper = _paper;
    if (paper == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete paper?'),
        content: Text(
          '"${paper.title}" and all its questions will be deleted. '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: QalamDesign.danger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await PaperStore.instance.deletePaper(paper.id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _addSection() async {
    final paper = _paper;
    if (paper == null) return;
    final titleController = TextEditingController();
    final marksController = TextEditingController(text: '2');
    final result = await showDialog<(String, int)?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Section'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Section title',
                hintText: 'e.g. True / False',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: marksController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Marks per question',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final title = titleController.text.trim();
              final marks =
                  (int.tryParse(marksController.text.trim()) ?? 2)
                      .clamp(1, 100);
              Navigator.of(ctx).pop(title.isEmpty ? null : (title, marks));
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    titleController.dispose();
    marksController.dispose();
    if (result == null) return;
    await PaperStore.instance.addSection(
      paperId: paper.id,
      title: result.$1,
      marksPerQuestionDefault: result.$2,
    );
    await _reload();
  }

  Future<void> _renameSection(PaperSection section) async {
    final controller = TextEditingController(text: section.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename section'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (title == null || title.isEmpty || title == section.title) return;
    await PaperStore.instance.updateSection(section.copyWith(title: title));
    await _reload();
  }

  Future<void> _editSectionInstruction(PaperSection section) async {
    final controller = TextEditingController(text: section.instruction);
    final instruction = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Section instruction'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'e.g. Attempt all questions.',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (instruction == null || instruction == section.instruction) return;
    await PaperStore.instance
        .updateSection(section.copyWith(instruction: instruction));
    await _reload();
  }

  Future<void> _deleteSection(PaperSection section) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete section?'),
        content: Text(
          '"${section.title}" and its ${section.questions.length} '
          'question(s) will be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: QalamDesign.danger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await PaperStore.instance.deleteSection(section.id);
    await _reload();
  }

  Future<void> _editQuestion(
    PaperSection section,
    PaperQuestion question,
  ) async {
    await showPaperQuestionSheet(
      context: context,
      paper: _paper!,
      section: section,
      question: question,
    );
    await _reload();
  }

  Future<void> _addQuestion(PaperSection section) async {
    await showPaperQuestionSheet(
      context: context,
      paper: _paper!,
      section: section,
    );
    await _reload();
  }

  /// New Paper with no sections yet: create the first section
  /// automatically and open the question sheet straight away, so the
  /// user never lands on an empty screen with no way to add a question.
  Future<void> _addFirstQuestion() async {
    final paper = _paper;
    if (paper == null) return;
    final section = await PaperStore.instance.addSection(
      paperId: paper.id,
      title: 'Section A',
      marksPerQuestionDefault: 2,
    );
    await _addQuestion(section);
  }

  Future<void> _openBank(PaperSection section) async {
    await showPaperBankSheet(
      context: context,
      paper: _paper!,
      section: section,
    );
    await _reload();
  }

  Future<void> _deleteQuestion(PaperQuestion question) async {
    final text = question.text.trim();
    final shown = text.length > 80 ? '${text.substring(0, 80)}…' : text;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete question?'),
        content: Text(
          '"$shown" will be deleted. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: QalamDesign.danger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await PaperStore.instance.deleteQuestion(question.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final paper = _paper;
    return Scaffold(
      appBar: AppBar(
        title: Text(paper?.title ?? 'Paper Builder'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'duplicate':
                  _duplicate();
                case 'settings':
                  _openSettings();
                case 'delete':
                  _deletePaper();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'duplicate', child: Text('Duplicate paper')),
              PopupMenuItem(value: 'settings', child: Text('Paper settings')),
              PopupMenuItem(value: 'delete', child: Text('Delete paper')),
            ],
          ),
        ],
      ),
      body: _loading || paper == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    children: [
                      _PaperSummaryCard(paper: paper),
                      const SizedBox(height: 8),
                      if (paper.sections.isEmpty)
                        _EmptyPaperCard(onAddQuestion: _addFirstQuestion),
                      ...paper.sections.map(
                        (section) => _SectionCard(
                          section: section,
                          paper: paper,
                          collapsed: _collapsed.contains(section.id),
                          onToggleCollapse: () => setState(() {
                            if (_collapsed.contains(section.id)) {
                              _collapsed.remove(section.id);
                            } else {
                              _collapsed.add(section.id);
                            }
                          }),
                          onAddQuestion: () => _addQuestion(section),
                          onFromBank: () => _openBank(section),
                          onRename: () => _renameSection(section),
                          onInstruction: () => _editSectionInstruction(section),
                          onDelete: () => _deleteSection(section),
                          onEditQuestion: (q) => _editQuestion(section, q),
                          onDeleteQuestion: _deleteQuestion,
                          onReorder: (orderedIds) async {
                            await PaperStore.instance.reorderQuestions(
                              section.id,
                              orderedIds,
                            );
                            await _reload();
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _addSection,
                        icon: const Icon(Icons.add),
                        label: const Text('Add Section'),
                      ),
                    ],
                  ),
                ),
                _TotalBar(paper: paper, onPreview: _openPreview),
              ],
            ),
    );
  }
}

class _PaperSummaryCard extends StatelessWidget {
  const _PaperSummaryCard({required this.paper});

  final Paper paper;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.school_outlined,
                color: QalamDesign.accentText(context)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${paper.schoolName} · Class ${paper.className} · '
                '${paper.subject}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Chip(
              label: Text(PaperTemplate.byId(paper.templateId).name),
            ),
          ],
        ),
      ),
    );
  }
}

class _TotalBar extends StatelessWidget {
  const _TotalBar({required this.paper, required this.onPreview});

  final Paper paper;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final target = paper.targetMarks;
    final total = paper.totalMarks;
    final matches = target == null || target == 0 || total == target;
    final label = target == null || target == 0
        ? 'Total: $total marks'
        : matches
            ? 'Total: $total / $target marks'
            : total > target
                ? 'Total: $total / $target marks — '
                    '${total - target} marks over'
                : 'Total: $total / $target marks — '
                    '${target - total} marks short';
    // Preview of an empty paper shows nothing, so keep it disabled
    // until at least one question exists.
    final canPreview = paper.questionCount > 0;
    final labelText = Text(
      label,
      softWrap: true,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 14,
        color: matches ? QalamDesign.success : QalamDesign.danger,
      ),
    );
    final previewButton = FilledButton.icon(
      onPressed: canPreview ? onPreview : null,
      style: FilledButton.styleFrom(backgroundColor: QalamDesign.accent),
      icon: const Icon(Icons.visibility_outlined),
      label: const Text('Preview'),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: SafeArea(
        top: false,
        // Defensive layout: on a narrow screen the label and the
        // Preview button stack instead of the label being squeezed
        // to one-character width (the vertical total bar seen on
        // Lee's phone). The bar can never render vertically now.
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 380) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  labelText,
                  const SizedBox(height: 8),
                  previewButton,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: labelText),
                const SizedBox(width: 12),
                previewButton,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Shown when a paper has no sections yet: explains the step and
/// offers a direct Add Question action (which auto-creates the
/// first section) instead of an empty screen.
class _EmptyPaperCard extends StatelessWidget {
  const _EmptyPaperCard({required this.onAddQuestion});

  final VoidCallback onAddQuestion;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'No questions yet',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            const SizedBox(height: 6),
            Text(
              'Add your first question — a section will be created '
              'for it automatically. You can rename the section later.',
              style: TextStyle(
                fontSize: 13,
                color: QalamDesign.muted(context),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onAddQuestion,
              icon: const Icon(Icons.add),
              label: const Text('Add Question'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.section,
    required this.paper,
    required this.collapsed,
    required this.onToggleCollapse,
    required this.onAddQuestion,
    required this.onFromBank,
    required this.onRename,
    required this.onInstruction,
    required this.onDelete,
    required this.onEditQuestion,
    required this.onDeleteQuestion,
    required this.onReorder,
  });

  final PaperSection section;
  final Paper paper;
  final bool collapsed;
  final VoidCallback onToggleCollapse;
  final VoidCallback onAddQuestion;
  final VoidCallback onFromBank;
  final VoidCallback onRename;
  final VoidCallback onInstruction;
  final VoidCallback onDelete;
  final ValueChanged<PaperQuestion> onEditQuestion;
  final ValueChanged<PaperQuestion> onDeleteQuestion;
  final ValueChanged<List<String>> onReorder;

  int _numberOffset() {
    var offset = 0;
    for (final s in paper.sections) {
      if (s.id == section.id) break;
      offset += s.questions.length;
    }
    return offset;
  }

  @override
  Widget build(BuildContext context) {
    final isSimple = paper.templateId == PaperTemplate.simpleId;
    final headerTitle = isSimple
        ? section.title
        : 'Section ${section.letter} — ${section.title}';
    final offset = _numberOffset();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        children: [
          ListTile(
            onTap: onToggleCollapse,
            leading: Icon(
              collapsed ? Icons.chevron_right : Icons.expand_more,
            ),
            title: Text(
              headerTitle,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${section.questions.length} questions · '
              '${section.subtotal} marks',
            ),
            trailing: PopupMenuButton<String>(
              onSelected: (value) {
                switch (value) {
                  case 'rename':
                    onRename();
                  case 'instruction':
                    onInstruction();
                  case 'delete':
                    onDelete();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(
                  value: 'instruction',
                  child: Text('Instruction'),
                ),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ),
          if (!collapsed) ...[
            if (section.instruction.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    section.instruction,
                    style: TextStyle(
                      fontSize: 12,
                      color: QalamDesign.muted(context),
                    ),
                  ),
                ),
              ),
            if (section.questions.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'No questions yet — tap Add Question to start.',
                    style: TextStyle(
                      fontSize: 12,
                      color: QalamDesign.muted(context),
                    ),
                  ),
                ),
              ),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: section.questions.length,
              onReorder: (oldIndex, newIndex) {
                final ids = section.questions.map((q) => q.id).toList();
                if (newIndex > oldIndex) newIndex -= 1;
                final moved = ids.removeAt(oldIndex);
                ids.insert(newIndex, moved);
                onReorder(ids);
              },
              itemBuilder: (context, i) {
                final q = section.questions[i];
                return _QuestionRow(
                  key: ValueKey(q.id),
                  number: offset + i + 1,
                  question: q,
                  index: i,
                  onTap: () => onEditQuestion(q),
                  onDelete: () => onDeleteQuestion(q),
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: onAddQuestion,
                    style: FilledButton.styleFrom(
                      foregroundColor: Theme.of(context)
                          .colorScheme
                          .onSecondaryContainer,
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add Question'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onFromBank,
                    icon: const Icon(Icons.folder_open_outlined, size: 18),
                    label: const Text('From Bank'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuestionRow extends StatelessWidget {
  const _QuestionRow({
    super.key,
    required this.number,
    required this.question,
    required this.index,
    required this.onTap,
    required this.onDelete,
  });

  final int number;
  final PaperQuestion question;
  final int index;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  IconData get _typeIcon => switch (question.type) {
        PaperQuestionType.mcq => Icons.list,
        PaperQuestionType.short => Icons.short_text,
        PaperQuestionType.long => Icons.notes,
      };

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
        foregroundColor: QalamDesign.accentText(context),
        child: Text(
          '$number',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
        ),
      ),
      title: Row(
        children: [
          Icon(
            _typeIcon,
            size: QalamDesign.iconMedium,
            color: QalamDesign.muted(context),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              question.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      subtitle: Text(
        '${question.type.label} · ${question.marks} mark${question.marks == 1 ? '' : 's'}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: onDelete,
          ),
          ReorderableDragStartListener(
            index: index,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(
                  Icons.drag_handle,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- S4 ---

/// Bottom sheet for adding / editing one question. Returns after the
/// sheet closes; the caller reloads from the store.
Future<void> showPaperQuestionSheet({
  required BuildContext context,
  required Paper paper,
  required PaperSection section,
  PaperQuestion? question,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(ctx).viewInsets.bottom,
      ),
      child: _QuestionSheet(
        paper: paper,
        section: section,
        question: question,
      ),
    ),
  );
}

class _QuestionSheet extends StatefulWidget {
  const _QuestionSheet({
    required this.paper,
    required this.section,
    this.question,
  });

  final Paper paper;
  final PaperSection section;
  final PaperQuestion? question;

  @override
  State<_QuestionSheet> createState() => _QuestionSheetState();
}

class _QuestionSheetState extends State<_QuestionSheet> {
  late PaperQuestionType _type;
  final _textController = TextEditingController();
  final _optionControllers = List.generate(4, (_) => TextEditingController());
  final _answerController = TextEditingController();
  int? _correctIndex;
  late int _marks;
  bool _saving = false;

  bool get _isEdit => widget.question != null;

  @override
  void initState() {
    super.initState();
    final q = widget.question;
    _type = q?.type ?? PaperQuestionType.mcq;
    _marks = q?.marks ?? widget.section.marksPerQuestionDefault;
    if (q != null) {
      _textController.text = q.text;
      _answerController.text = q.answerKeyText ?? '';
      _correctIndex = q.correctOptionIndex;
      for (var i = 0; i < 4; i++) {
        if (i < q.options.length) _optionControllers[i].text = q.options[i];
      }
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    for (final c in _optionControllers) {
      c.dispose();
    }
    _answerController.dispose();
    super.dispose();
  }

  bool get _valid {
    if (_textController.text.trim().isEmpty || _marks < 1) return false;
    if (_type == PaperQuestionType.mcq) {
      if (_optionControllers.any((c) => c.text.trim().isEmpty)) {
        return false;
      }
      if (_correctIndex == null) return false;
    }
    return true;
  }

  String? get _invalidHint {
    if (_textController.text.trim().isEmpty) {
      return 'Write the question first.';
    }
    if (_type == PaperQuestionType.mcq) {
      if (_optionControllers.any((c) => c.text.trim().isEmpty)) {
        return 'Fill all 4 options.';
      }
      if (_correctIndex == null) {
        return 'Mark the correct option.';
      }
    }
    return null;
  }

  PaperQuestion _buildQuestion({required int order}) {
    final section = widget.section;
    return PaperQuestion(
      id: widget.question?.id ?? newPaperId(),
      sectionId: section.id,
      paperId: widget.paper.id,
      type: _type,
      text: _textController.text.trim(),
      marks: _marks,
      order: order,
      options: _type == PaperQuestionType.mcq
          ? _optionControllers.map((c) => c.text.trim()).toList()
          : const <String>[],
      correctOptionIndex: _type == PaperQuestionType.mcq ? _correctIndex : null,
      answerKeyText: _type == PaperQuestionType.mcq
          ? null
          : (_answerController.text.trim().isEmpty
              ? null
              : _answerController.text.trim()),
      subject: widget.paper.subject,
      className: widget.paper.className,
      createdAt:
          widget.question?.createdAt ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<bool> _saveOnce() async {
    if (!_valid || _saving) return false;
    setState(() => _saving = true);
    if (_isEdit) {
      final q = _buildQuestion(order: widget.question!.order);
      await PaperStore.instance.updateQuestion(q);
    } else {
      final order = widget.section.questions.length;
      final q = _buildQuestion(order: order);
      await PaperStore.instance.addQuestion(q);
    }
    if (!mounted) return false;
    setState(() => _saving = false);
    return true;
  }

  Future<void> _saveAndClose() async {
    if (await _saveOnce() && mounted) Navigator.of(context).pop();
  }

  Future<void> _saveAndAddNext() async {
    if (!await _saveOnce()) return;
    // Reset the form, keep the sheet open — 10 MCQs in ~3 min.
    // Marks go back to the current type's default so the next
    // question does not inherit the last one's marks.
    setState(() {
      _textController.clear();
      for (final c in _optionControllers) {
        c.clear();
      }
      _answerController.clear();
      _correctIndex = null;
      _marks = _defaultMarksFor(_type);
    });
  }

  static int _defaultMarksFor(PaperQuestionType type) => switch (type) {
        PaperQuestionType.mcq => 1,
        PaperQuestionType.short => 2,
        PaperQuestionType.long => 5,
      };

  Future<void> _delete() async {
    final q = widget.question;
    if (q == null) return;
    await PaperStore.instance.deleteQuestion(q.id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _maybeSetType(PaperQuestionType type) async {
    if (type == _type) return;
    // Switching away from MCQ discards the 4 options — confirm first.
    if (_type == PaperQuestionType.mcq &&
        _optionControllers.any((c) => c.text.trim().isNotEmpty)) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Switch question type?'),
          content: const Text(
            'The 4 MCQ options will be discarded. This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: QalamDesign.accent,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Discard & switch'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }
    _setType(type);
  }

  void _setType(PaperQuestionType type) {
    setState(() {
      _type = type;
      // Marks default follows the type when switching on a new question.
      if (!_isEdit) {
        _marks = _defaultMarksFor(type);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final hint = _invalidHint;
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _isEdit ? 'Edit Question' : 'Add Question',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: PaperQuestionType.values
                .map(
                  (t) => ChoiceChip(
                    label: Text(t.label),
                    selected: _type == t,
                    onSelected: (_) => _maybeSetType(t),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _textController,
            maxLines: 4,
            minLines: 2,
            autofocus: !_isEdit,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Question',
              hintText: 'Type the question…',
              border: OutlineInputBorder(),
            ),
          ),
          if (_type == PaperQuestionType.mcq) ...[
            const SizedBox(height: 12),
            const Text(
              'Options — tap the circle to mark the correct one',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            ...List.generate(4, (i) {
              const labels = ['A', 'B', 'C', 'D'];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Radio<int>(
                      value: i,
                      groupValue: _correctIndex,
                      onChanged: (v) => setState(() => _correctIndex = v),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _optionControllers[i],
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Option ${labels[i]}',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          if (_type != PaperQuestionType.mcq) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _answerController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Answer (teacher only, optional)',
                hintText: 'Short answer for the answer key',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              const Text(
                'Marks',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 12),
              IconButton(
                onPressed: _marks > 1 ? () => setState(() => _marks--) : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text(
                '$_marks',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              IconButton(
                onPressed: _marks < 20 ? () => setState(() => _marks++) : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                hint,
                style: TextStyle(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFFF87171)
                      : const Color(0xFFB91C1C),
                  fontSize: 13,
                ),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _valid && !_saving ? _saveAndClose : null,
            style: FilledButton.styleFrom(
              backgroundColor: QalamDesign.accent,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: const Text('Save'),
          ),
          if (!_isEdit) ...[
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: _valid && !_saving ? _saveAndAddNext : null,
              child: const Text('Save & Add Next'),
            ),
          ],
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          if (_isEdit) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _delete,
              icon: Icon(Icons.delete_outline, color: QalamDesign.danger),
              label: Text(
                'Delete question',
                style: TextStyle(color: QalamDesign.danger),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- S5 ---

class PaperPreviewScreen extends StatefulWidget {
  const PaperPreviewScreen({super.key, required this.paperId});

  final String paperId;

  @override
  State<PaperPreviewScreen> createState() => _PaperPreviewScreenState();
}

class _PaperPreviewScreenState extends State<PaperPreviewScreen> {
  Paper? _paper;
  Uint8List? _bytes;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final paper = await PaperStore.instance.getPaper(widget.paperId);
    if (paper == null) {
      if (mounted) setState(() => _error = 'Paper not found.');
      return;
    }
    try {
      final bytes = await buildPaperPdfBytes(paper);
      if (!mounted) return;
      setState(() {
        _paper = paper;
        _bytes = bytes;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not build the PDF: $e');
    }
  }

  Future<void> _save() async {
    final paper = _paper;
    final bytes = _bytes;
    if (paper == null || bytes == null) return;
    final fileName = paperPdfFileName(paper);
    final loc = await savePaperPdf(bytes, fileName);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('PDF saved: $loc')),
    );
  }

  Future<void> _share() async {
    final paper = _paper;
    final bytes = _bytes;
    if (paper == null || bytes == null) return;
    await sharePaperPdf(bytes, paperPdfFileName(paper), text: paper.title);
  }

  Future<void> _print() async {
    final bytes = _bytes;
    if (bytes == null) return;
    await printPaperPdf(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final paper = _paper;
    final bytes = _bytes;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Preview'),
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : bytes == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    if (paper != null && paper.hasMarksMismatch)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        color: Theme.of(context).brightness ==
                                Brightness.dark
                            ? const Color(0xFFDC2626).withOpacity(0.16)
                            : Colors.red.shade50,
                        child: Text(
                          'Marks check: total is ${paper.totalMarks} marks, '
                          'but the target is ${paper.targetMarks}. '
                          'The paper prints the computed total.',
                          style: TextStyle(
                            color: Theme.of(context).brightness ==
                                    Brightness.dark
                                ? const Color(0xFFF87171)
                                : Colors.red.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    Expanded(
                      child: PdfPreview(
                        build: (_) async => bytes,
                        allowPrinting: false,
                        allowSharing: false,
                        canChangeOrientation: false,
                        canChangePageFormat: false,
                        canDebug: false,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        border: Border(
                          top: BorderSide(
                            color: Theme.of(context).dividerColor,
                          ),
                        ),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _save,
                                style: FilledButton.styleFrom(
                                  backgroundColor: QalamDesign.accent,
                                  // Compact: three icon buttons share one
                                  // row — the default 20px padding clipped
                                  // the "Save PDF" label on narrow phones.
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.save_outlined,
                                  size: 18,
                                ),
                                label: const Text('Save PDF'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: _share,
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  // Tonal buttons used to inherit the
                                  // filled-button ink foreground over a
                                  // dark-amber container — unreadable.
                                  // Now an explicit onSecondaryContainer
                                  // over the light-amber container.
                                  foregroundColor: Theme.of(context)
                                      .colorScheme
                                      .onSecondaryContainer,
                                ),
                                icon: const Icon(
                                  Icons.share_outlined,
                                  size: 18,
                                ),
                                label: const Text('Share'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _print,
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  // Default foreground was primary amber
                                  // (#F59E0B) on white — unreadable.
                                  foregroundColor:
                                      QalamDesign.accentText(context),
                                ),
                                icon: const Icon(
                                  Icons.print_outlined,
                                  size: 18,
                                ),
                                label: const Text('Print'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}

// ---------------------------------------------------------------- S6 ---

/// Question Bank sheet. Tap a past question to add a COPY to [section]
/// (marks editable after, via the question sheet).
Future<void> showPaperBankSheet({
  required BuildContext context,
  required Paper paper,
  required PaperSection section,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) => _BankSheet(
        paper: paper,
        section: section,
        scrollController: scrollController,
      ),
    ),
  );
}

class _BankSheet extends StatefulWidget {
  const _BankSheet({
    required this.paper,
    required this.section,
    required this.scrollController,
  });

  final Paper paper;
  final PaperSection section;
  final ScrollController scrollController;

  @override
  State<_BankSheet> createState() => _BankSheetState();
}

class _BankSheetState extends State<_BankSheet> {
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  String? _subject;
  String? _className;
  PaperQuestionType? _type;
  List<PaperQuestion> _questions = const <PaperQuestion>[];
  List<String> _subjects = const <String>[];
  List<String> _classes = const <String>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadSubjects();
    _loadClasses();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), _load);
  }

  Future<void> _loadSubjects() async {
    final subjects = await PaperStore.instance.bankSubjects();
    if (mounted) setState(() => _subjects = subjects);
  }

  Future<void> _loadClasses() async {
    final classes = await PaperStore.instance.bankClasses();
    if (mounted) setState(() => _classes = classes);
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final questions = await PaperStore.instance.bankQuestions(
      subject: _subject,
      className: _className,
      type: _type,
      search: _searchController.text.trim().isEmpty
          ? null
          : _searchController.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _questions = questions;
      _loading = false;
    });
  }

  Future<void> _addFromBank(PaperQuestion bankQuestion) async {
    final order = widget.section.questions.length;
    final copy = PaperQuestion(
      id: newPaperId(),
      sectionId: widget.section.id,
      paperId: widget.paper.id,
      type: bankQuestion.type,
      text: bankQuestion.text,
      marks: bankQuestion.marks,
      order: order,
      options: List<String>.from(bankQuestion.options),
      correctOptionIndex: bankQuestion.correctOptionIndex,
      answerKeyText: bankQuestion.answerKeyText,
      subject: widget.paper.subject,
      className: widget.paper.className,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await PaperStore.instance.addQuestion(copy);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Added from bank — tap it in the builder to edit'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 12),
        Center(
          child: Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.outlineVariant,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Question Bank',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search past questions…',
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        _load();
                      },
                    ),
            ),
            onChanged: (v) {
              setState(() {});
              _onSearchChanged(v);
            },
            onSubmitted: (_) {
              _searchDebounce?.cancel();
              _load();
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  value: _subject,
                  hint: const Text('Subject'),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<String>(
                      value: null,
                      child: Text('All subjects'),
                    ),
                    ..._subjects.map(
                      (s) => DropdownMenuItem(value: s, child: Text(s)),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _subject = v);
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<String>(
                  value: _className,
                  hint: const Text('Class'),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<String>(
                      value: null,
                      child: Text('All classes'),
                    ),
                    ..._classes.map(
                      (c) => DropdownMenuItem(value: c, child: Text(c)),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _className = v);
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<PaperQuestionType>(
                  value: _type,
                  hint: const Text('Type'),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<PaperQuestionType>(
                      value: null,
                      child: Text('All types'),
                    ),
                    ...PaperQuestionType.values.map(
                      (t) => DropdownMenuItem(value: t, child: Text(t.label)),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _type = v);
                    _load();
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _questions.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _searchController.text.trim().isNotEmpty ||
                                  _subject != null ||
                                  _className != null ||
                                  _type != null
                              ? 'No questions match — try a different '
                                  'search or filter.'
                              : 'No past questions yet.\nQuestions you '
                                  'save appear here automatically.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: widget.scrollController,
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
                      itemCount: _questions.length,
                      itemBuilder: (context, i) {
                        final q = _questions[i];
                        return ListTile(
                          leading: Icon(
                            switch (q.type) {
                              PaperQuestionType.mcq => Icons.list,
                              PaperQuestionType.short => Icons.short_text,
                              PaperQuestionType.long => Icons.notes,
                            },
                            color: QalamDesign.accentText(context),
                          ),
                          title: Text(
                            q.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${q.subject} · Class ${q.className} · '
                            '${q.type.label} · ${q.marks} marks',
                          ),
                          trailing: const Icon(Icons.add_circle_outline),
                          onTap: () => _addFromBank(q),
                        );
                      },
                    ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: SafeArea(
            top: false,
            child: QalamPrimaryButton(
              label: 'Done',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      ],
    );
  }
}
