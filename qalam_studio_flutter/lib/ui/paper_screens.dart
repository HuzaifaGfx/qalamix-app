// Paper Maker — S1 My Papers + S2 Paper Setup (research plan §8).
//
// S1: rows (title, class · subject, total marks, date, question
// count); tap → Builder; overflow: Edit / Duplicate / Rename /
// Delete / Share PDF. Search filters by title/subject/class.
// S2: one screen, defaults prefilled; school/class/subject required
// (inline error, no dialog); template picker (3 thumbnails).
// School name is remembered from the last paper (prefill).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../paper/paper_models.dart';
import '../paper/paper_pdf.dart';
import '../storage/paper_store.dart';
import 'design_system.dart';
import 'paper_builder.dart';

const List<String> _classOptions = <String>[
  '1',
  '2',
  '3',
  '4',
  '5',
  '6',
  '7',
  '8',
  '9',
  '10',
  '11',
  '12',
  'Custom',
];

const List<String> _subjectOptions = <String>[
  'English',
  'Urdu',
  'Mathematics',
  'Physics',
  'Chemistry',
  'Biology',
  'Islamiat',
  'Pakistan Studies',
  'Computer Science',
  'Custom',
];

String _dateShort(int dateMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(dateMs);
  return '${d.day.toString().padLeft(2, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-${d.year}';
}

// ---------------------------------------------------------------- S1 ---

class PaperListScreen extends StatefulWidget {
  const PaperListScreen({super.key});

  @override
  State<PaperListScreen> createState() => _PaperListScreenState();
}

class _PaperListScreenState extends State<PaperListScreen> {
  List<Paper> _papers = const <Paper>[];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final papers = await PaperStore.instance.listPapers();
    if (!mounted) return;
    setState(() {
      _papers = papers;
      _loading = false;
    });
  }

  List<Paper> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _papers;
    return _papers
        .where(
          (p) =>
              p.title.toLowerCase().contains(q) ||
              p.subject.toLowerCase().contains(q) ||
              p.className.toLowerCase().contains(q),
        )
        .toList();
  }

  Future<void> _openSetup({Paper? paper, String? templateId}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PaperSetupScreen(
          paper: paper,
          templateId: templateId,
        ),
      ),
    );
    await _reload();
  }

  Future<void> _openBuilder(Paper paper) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PaperBuilderScreen(paperId: paper.id),
      ),
    );
    await _reload();
  }

  Future<void> _sharePaper(Paper paper) async {
    final full = await PaperStore.instance.getPaper(paper.id);
    if (full == null || !mounted) return;
    final bytes = await buildPaperPdfBytes(full);
    await sharePaperPdf(bytes, paperPdfFileName(full), text: full.title);
  }

  Future<void> _duplicatePaper(Paper paper) async {
    await PaperStore.instance.duplicatePaper(paper.id);
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Duplicated: ${paper.title} (Copy)')),
    );
  }

  Future<void> _renamePaper(Paper paper) async {
    final controller = TextEditingController(text: paper.title);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename paper'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Paper title'),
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
    if (newTitle == null || newTitle.isEmpty || newTitle == paper.title) {
      return;
    }
    await PaperStore.instance.updatePaper(paper.copyWith(title: newTitle));
    await _reload();
  }

  Future<void> _deletePaper(Paper paper) async {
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
              backgroundColor: Colors.red.shade600,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await PaperStore.instance.deletePaper(paper.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Papers'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () async {
              final q = await showSearch<String>(
                context: context,
                delegate: _PaperSearchDelegate(_papers),
              );
              if (q != null) setState(() => _query = q);
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : filtered.isEmpty && _query.isNotEmpty
              ? _NoSearchResults(
                  query: _query,
                  onClear: () => setState(() => _query = ''),
                )
              : filtered.isEmpty && _query.isEmpty
              ? _EmptyPapers(
                  onNew: () => _openSetup(),
                  onTemplate: (id) => _openSetup(templateId: id),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: filtered.length,
                  itemBuilder: (context, i) {
                    final paper = filtered[i];
                    return _PaperRow(
                      paper: paper,
                      onTap: () => _openBuilder(paper),
                      onEdit: () => _openSetup(paper: paper),
                      onDuplicate: () => _duplicatePaper(paper),
                      onRename: () => _renamePaper(paper),
                      onDelete: () => _deletePaper(paper),
                      onShare: () => _sharePaper(paper),
                    );
                  },
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openSetup(),
        backgroundColor: QalamDesign.accent,
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        icon: const Icon(Icons.add),
        label: const Text('New Paper'),
      ),
    );
  }
}

class _PaperSearchDelegate extends SearchDelegate<String> {
  _PaperSearchDelegate(this.papers);

  final List<Paper> papers;

  @override
  List<Widget> buildActions(BuildContext context) => [
        IconButton(
          icon: const Icon(Icons.clear),
          onPressed: () => query = '',
        ),
      ];

  @override
  Widget buildLeading(BuildContext context) => IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => close(context, query),
      );

  @override
  Widget buildResults(BuildContext context) => _results();

  @override
  Widget buildSuggestions(BuildContext context) => _results();

  Widget _results() {
    final q = query.trim().toLowerCase();
    final hits = q.isEmpty
        ? papers
        : papers
            .where(
              (p) =>
                  p.title.toLowerCase().contains(q) ||
                  p.subject.toLowerCase().contains(q) ||
                  p.className.toLowerCase().contains(q),
            )
            .toList();
    return ListView.builder(
      itemCount: hits.length,
      itemBuilder: (context, i) {
        final paper = hits[i];
        return ListTile(
          title: Text(paper.title),
          subtitle: Text('Class ${paper.className} · ${paper.subject}'),
          onTap: () => close(context, paper.title),
        );
      },
    );
  }
}

class _EmptyPapers extends StatelessWidget {
  const _EmptyPapers({required this.onNew, required this.onTemplate});

  final VoidCallback onNew;

  /// Opens setup with the tapped template preselected.
  final ValueChanged<String> onTemplate;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 48),
        Icon(Icons.description_outlined,
            size: 64, color: QalamDesign.accentText(context)),
        const SizedBox(height: 16),
        const Text(
          'No papers yet — make your first paper',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          'BISE-style papers in under 10 minutes: MCQs, short and '
          'long questions, auto-numbered with marks added up.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            color: QalamDesign.muted(context),
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: PaperTemplate.all
              .map(
                (t) => ActionChip(
                  label: Text(t.name),
                  onPressed: () => onTemplate(t.id),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: onNew,
          style: FilledButton.styleFrom(
            backgroundColor: QalamDesign.accent,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
          ),
          icon: const Icon(Icons.add),
          label: const Text('New Paper'),
        ),
      ],
    );
  }
}

class _NoSearchResults extends StatelessWidget {
  const _NoSearchResults({required this.query, required this.onClear});

  final String query;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 48),
        Icon(Icons.search_off_outlined,
            size: 64, color: QalamDesign.accentText(context)),
        const SizedBox(height: 16),
        const Text(
          'No papers match your search',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          'Nothing found for "$query". Try a different title, '
          'subject or class.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            color: QalamDesign.muted(context),
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: FilledButton(
            onPressed: onClear,
            style: FilledButton.styleFrom(
              backgroundColor: QalamDesign.accent,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
            ),
            child: const Text('Clear search'),
          ),
        ),
      ],
    );
  }
}

class _PaperRow extends StatelessWidget {
  const _PaperRow({
    required this.paper,
    required this.onTap,
    required this.onEdit,
    required this.onDuplicate,
    required this.onRename,
    required this.onDelete,
    required this.onShare,
  });

  final Paper paper;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: const CircleAvatar(
          backgroundColor: QalamDesign.accent,
          foregroundColor: Colors.white,
          child: Icon(Icons.description_outlined),
        ),
        title: Text(
          paper.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          'Class ${paper.className} · ${paper.subject}\n'
          '${paper.totalMarks} marks · ${paper.questionCount} questions · '
          '${_dateShort(paper.dateMs)}',
        ),
        isThreeLine: true,
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            switch (value) {
              case 'edit':
                onEdit();
              case 'duplicate':
                onDuplicate();
              case 'rename':
                onRename();
              case 'share':
                onShare();
              case 'delete':
                onDelete();
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
            PopupMenuItem(value: 'rename', child: Text('Rename')),
            PopupMenuItem(value: 'share', child: Text('Share PDF')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- S2 ---

class PaperSetupScreen extends StatefulWidget {
  const PaperSetupScreen({super.key, this.paper, this.templateId});

  /// Edit mode: existing paper. New paper: null.
  final Paper? paper;

  /// Preselected template for a new paper (empty-state shortcuts).
  final String? templateId;

  @override
  State<PaperSetupScreen> createState() => _PaperSetupScreenState();
}

class _PaperSetupScreenState extends State<PaperSetupScreen> {
  final _scrollController = ScrollController();
  final _schoolKey = GlobalKey();
  final _titleKey = GlobalKey();
  final _classKey = GlobalKey();
  final _subjectKey = GlobalKey();
  final _schoolController = TextEditingController();
  final _titleController = TextEditingController();
  final _classCustomController = TextEditingController();
  final _subjectCustomController = TextEditingController();
  final _targetController = TextEditingController();
  final _customTimeController = TextEditingController();
  final _instructionsController =
      TextEditingController(text: 'Attempt all questions.');

  String? _classValue;
  String? _subjectValue;
  DateTime _date = DateTime.now();
  int _timeAllowedMin = 60;
  String _templateId = PaperTemplate.biseId;
  bool _showMarks = true;
  bool _showRollNo = true;
  bool _includeAnswerKey = false;
  bool _saving = false;

  String? _schoolError;
  String? _titleError;
  String? _classError;
  String? _subjectError;

  bool get _isEdit => widget.paper != null;

  @override
  void initState() {
    super.initState();
    _templateId = widget.templateId ?? PaperTemplate.biseId;
    final paper = widget.paper;
    if (paper != null) {
      _schoolController.text = paper.schoolName;
      _titleController.text = paper.title;
      _classValue =
          _classOptions.contains(paper.className) ? paper.className : 'Custom';
      if (_classValue == 'Custom') {
        _classCustomController.text = paper.className;
      }
      _subjectValue =
          _subjectOptions.contains(paper.subject) ? paper.subject : 'Custom';
      if (_subjectValue == 'Custom') {
        _subjectCustomController.text = paper.subject;
      }
      _date = DateTime.fromMillisecondsSinceEpoch(paper.dateMs);
      _timeAllowedMin = paper.timeAllowedMin;
      if (![30, 60, 90, 120, 180].contains(_timeAllowedMin)) {
        _customTimeController.text = '$_timeAllowedMin';
      }
      _targetController.text =
          paper.targetMarks == null ? '' : '${paper.targetMarks}';
      _instructionsController.text = paper.instructions;
      _templateId = paper.templateId;
      _showMarks = paper.showMarksOnPaper;
      _showRollNo = paper.showRollNoNameLines;
      _includeAnswerKey = paper.includeAnswerKey;
    } else {
      PaperStore.instance.lastSchoolName().then((name) {
        if (name != null && mounted && _schoolController.text.isEmpty) {
          setState(() => _schoolController.text = name);
        }
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _schoolController.dispose();
    _titleController.dispose();
    _classCustomController.dispose();
    _subjectCustomController.dispose();
    _targetController.dispose();
    _customTimeController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  String get _resolvedClass => _classValue == 'Custom'
      ? _classCustomController.text.trim()
      : (_classValue ?? '');

  String get _resolvedSubject => _subjectValue == 'Custom'
      ? _subjectCustomController.text.trim()
      : (_subjectValue ?? '');

  bool _validate() {
    setState(() {
      _schoolError = _schoolController.text.trim().isEmpty
          ? 'School name is required'
          : null;
      _titleError = _titleController.text.trim().isEmpty
          ? 'Exam title is required'
          : null;
      _classError = _resolvedClass.isEmpty ? 'Class is required' : null;
      _subjectError = _resolvedSubject.isEmpty ? 'Subject is required' : null;
    });
    return _schoolError == null &&
        _titleError == null &&
        _classError == null &&
        _subjectError == null;
  }

  void _scrollToFirstError() {
    final key = _schoolError != null
        ? _schoolKey
        : _titleError != null
            ? _titleKey
            : _classError != null
                ? _classKey
                : _subjectError != null
                    ? _subjectKey
                    : null;
    final fieldContext = key?.currentContext;
    if (fieldContext == null) return;
    Scrollable.ensureVisible(
      fieldContext,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
      alignment: 0.1,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_validate()) {
      // Invalid input used to fail silently: the error sat on a field
      // scrolled off the top while Continue sits at the bottom. Scroll
      // to the first invalid field and say so, so Continue always
      // gives visible feedback.
      _scrollToFirstError();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please fill in the required fields'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final rawTarget = int.tryParse(_targetController.text.trim());
    final target = rawTarget?.clamp(1, 1000);
    final targetCleared = _targetController.text.trim().isEmpty;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_isEdit) {
      final paper = widget.paper!;
      await PaperStore.instance.updatePaper(
        paper.copyWith(
          title: _titleController.text.trim(),
          schoolName: _schoolController.text.trim(),
          className: _resolvedClass,
          subject: _resolvedSubject,
          dateMs: DateTime(_date.year, _date.month, _date.day)
              .millisecondsSinceEpoch,
          timeAllowedMin: _timeAllowedMin,
          targetMarks: target,
          clearTargetMarks: targetCleared,
          instructions: _instructionsController.text.trim(),
          showMarksOnPaper: _showMarks,
          showRollNoNameLines: _showRollNo,
          includeAnswerKey: _includeAnswerKey,
          templateId: _templateId,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    } else {
      final paper = Paper(
        id: newPaperId(),
        title: _titleController.text.trim(),
        schoolName: _schoolController.text.trim(),
        className: _resolvedClass,
        subject: _resolvedSubject,
        dateMs:
            DateTime(_date.year, _date.month, _date.day).millisecondsSinceEpoch,
        timeAllowedMin: _timeAllowedMin,
        targetMarks: target,
        instructions: _instructionsController.text.trim(),
        showMarksOnPaper: _showMarks,
        showRollNoNameLines: _showRollNo,
        includeAnswerKey: _includeAnswerKey,
        templateId: _templateId,
        createdAt: now,
        updatedAt: now,
      );
      final created = await PaperStore.instance.createPaper(paper);
      if (!mounted) return;
      // Straight into the Builder — the default sections are already
      // created, so the teacher starts adding questions at once.
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => PaperBuilderScreen(paperId: created.id),
        ),
      );
    }
  }

  Future<void> _pickDate() async {
    // A paper saved before 2000 would crash the picker (initialDate
    // before firstDate), so clamp into the picker's range.
    final initial = _date.isBefore(DateTime(2000))
        ? DateTime(2000)
        : (_date.isAfter(DateTime(2035)) ? DateTime(2035) : _date);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
    );
    if (picked != null) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Paper Settings' : 'New Paper'),
      ),
      body: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          TextField(
            key: _schoolKey,
            controller: _schoolController,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) {
              if (_schoolError != null) {
                setState(() => _schoolError = null);
              }
            },
            decoration: InputDecoration(
              labelText: 'School Name *',
              hintText: 'e.g. Government High School, Lahore',
              errorText: _schoolError,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: _titleKey,
            controller: _titleController,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) {
              if (_titleError != null) {
                setState(() => _titleError = null);
              }
            },
            decoration: InputDecoration(
              labelText: 'Exam Title *',
              hintText: 'e.g. Monthly Test — Physics',
              errorText: _titleError,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: _classKey,
            value: _classValue,
            decoration: InputDecoration(
              labelText: 'Class *',
              errorText: _classError,
              border: const OutlineInputBorder(),
            ),
            items: _classOptions
                .map(
                  (c) => DropdownMenuItem(
                        value: c,
                        child: Text(c == 'Custom' ? 'Custom' : 'Class $c'),
                      ),
                )
                .toList(),
            onChanged: (v) => setState(() {
              _classValue = v;
              _classError = null;
            }),
          ),
          if (_classValue == 'Custom') ...[
            const SizedBox(height: 12),
            TextField(
              controller: _classCustomController,
              onChanged: (_) {
                if (_classError != null) {
                  setState(() => _classError = null);
                }
              },
              decoration: const InputDecoration(
                labelText: 'Custom class',
                hintText: 'e.g. 10th A',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: _subjectKey,
            value: _subjectValue,
            decoration: InputDecoration(
              labelText: 'Subject *',
              errorText: _subjectError,
              border: const OutlineInputBorder(),
            ),
            items: _subjectOptions
                .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                .toList(),
            onChanged: (v) => setState(() {
              _subjectValue = v;
              _subjectError = null;
            }),
          ),
          if (_subjectValue == 'Custom') ...[
            const SizedBox(height: 12),
            TextField(
              controller: _subjectCustomController,
              onChanged: (_) {
                if (_subjectError != null) {
                  setState(() => _subjectError = null);
                }
              },
              decoration: const InputDecoration(
                labelText: 'Custom subject',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _pickDate,
                  borderRadius: BorderRadius.circular(4),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Date',
                      border: OutlineInputBorder(),
                    ),
                    child: Text(_dateShort(_date.millisecondsSinceEpoch)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _targetController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Total Marks (target)',
                    hintText: 'e.g. 50',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Time Allowed',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final minutes in [30, 60, 90, 120, 180])
                ChoiceChip(
                  label: Text(
                    minutes == 30
                        ? '30 min'
                        : minutes == 60
                            ? '1 hr'
                            : minutes == 90
                                ? '1.5 hr'
                                : minutes == 120
                                    ? '2 hr'
                                    : '3 hr',
                  ),
                  selected: _timeAllowedMin == minutes,
                  onSelected: (_) => setState(() => _timeAllowedMin = minutes),
                ),
              ChoiceChip(
                label: const Text('Custom'),
                selected:
                    ![30, 60, 90, 120, 180].contains(_timeAllowedMin),
                onSelected: (_) {
                  _customTimeController.text = '$_timeAllowedMin';
                  setState(() {});
                },
              ),
            ],
          ),
          if (![30, 60, 90, 120, 180].contains(_timeAllowedMin)) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _customTimeController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Custom time (minutes)',
                hintText: 'e.g. 45',
                border: OutlineInputBorder(),
              ),
              onChanged: (v) {
                final parsed = int.tryParse(v.trim());
                if (parsed != null) {
                  setState(
                    () => _timeAllowedMin = parsed.clamp(5, 600),
                  );
                }
              },
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _instructionsController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Instructions',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            title: const Text('Show marks beside questions'),
            value: _showMarks,
            onChanged: (v) => setState(() => _showMarks = v),
          ),
          SwitchListTile(
            title: const Text('Name / Roll No. lines'),
            value: _showRollNo,
            onChanged: (v) => setState(() => _showRollNo = v),
          ),
          SwitchListTile(
            title: const Text('Include answer key as last page'),
            subtitle:
                const Text('Teacher\u2019s copy — remove before printing'),
            value: _includeAnswerKey,
            onChanged: (v) => setState(() => _includeAnswerKey = v),
          ),
          const SizedBox(height: 12),
          const Text(
            'Template',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          ...PaperTemplate.all.map(
            (t) => RadioListTile<String>(
              title: Text(t.name),
              subtitle: Text(t.description),
              value: t.id,
              groupValue: _templateId,
              onChanged: _isEdit
                  ? null // Template is fixed once a paper exists.
                  : (v) => setState(() => _templateId = v!),
            ),
          ),
          if (_isEdit)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Template cannot be changed after a paper is created.',
                style: TextStyle(
                  fontSize: 12,
                  color: QalamDesign.muted(context),
                ),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(
              backgroundColor: QalamDesign.accent,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: Text(
              _saving
                  ? 'Saving…'
                  : _isEdit
                      ? 'Save Changes'
                      : 'Continue →',
              style: const TextStyle(fontSize: 16),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              'Saved only on this phone.',
              style: TextStyle(
                fontSize: 12,
                color: QalamDesign.muted(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
