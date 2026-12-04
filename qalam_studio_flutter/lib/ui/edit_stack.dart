/// Edit stack / Versions (mockup fix #11, screen ㉗).
///
/// A compact list of edit steps — each row has reopen / delete / eye
/// on-off buttons. Tap a step to reopen it; the eye hides a step without
/// deleting it. The stack is capped at ~20 steps per project.
///
/// Persistence — read from the existing code before writing this: projects
/// save through `LocalProjectStore.saveProject` (sqflite, payload =
/// `DesignProject.encode()`), and the `.qalamix.json` schema
/// (`lib/models/design_project.dart`) has NO field for edit history. So
/// the stack CANNOT be persisted without a schema change, and this track
/// must not touch the schema. The coordinator therefore owns the
/// `List<EditStep>` in memory for the session (e.g. in the studio state,
/// next to the undo stack) and passes it in; [EditStackSheet.capped]
/// trims it to the latest 20. Persisting the stack is a 3 Dec decision
/// (new schema field + migration).
///
/// Wiring (coordinator):
/// ```dart
/// showEditStack(
///   context,
///   steps: _editSteps, // session-owned List<EditStep>
///   onReopen: (step) => reopenStep(step),
///   onDelete: (step) => setState(() => _editSteps.remove(step)),
///   onToggleVisibility: (step, enabled) => setState(() {
///     final i = _editSteps.indexOf(step);
///     _editSteps[i] = step.copyWith(enabled: enabled);
///   }),
/// )
/// ```
library;

import 'package:flutter/material.dart';

import 'design_system.dart';

const Color _amber = Color(0xFFF59E0B);

/// Cap from the mockup: ~20 steps per project.
const int kEditStackCap = 20;

/// One step in the edit stack.
class EditStep {
  const EditStep({
    required this.id,
    required this.name,
    required this.createdAt,
    this.enabled = true,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final bool enabled;

  EditStep copyWith(
      {String? id, String? name, DateTime? createdAt, bool? enabled}) {
    return EditStep(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
      enabled: enabled ?? this.enabled,
    );
  }

  @override
  bool operator ==(Object other) => other is EditStep && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Shows the edit stack as a modal bottom sheet.
Future<void> showEditStack(
  BuildContext context, {
  required List<EditStep> steps,
  required void Function(EditStep step) onReopen,
  required void Function(EditStep step) onDelete,
  required void Function(EditStep step, bool enabled) onToggleVisibility,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) {
      return EditStackSheet(
        steps: steps,
        onReopen: (step) {
          Navigator.of(context).pop();
          onReopen(step);
        },
        onDelete: onDelete,
        onToggleVisibility: onToggleVisibility,
      );
    },
  );
}

class EditStackSheet extends StatelessWidget {
  const EditStackSheet({
    super.key,
    required this.steps,
    required this.onReopen,
    required this.onDelete,
    required this.onToggleVisibility,
    this.maxSteps = kEditStackCap,
  });

  /// Session-owned steps, newest last. The coordinator trims with
  /// [capped] before passing them in.
  final List<EditStep> steps;

  /// Tap a step (or its reopen button) to reopen that step in the editor.
  final void Function(EditStep step) onReopen;

  final void Function(EditStep step) onDelete;

  /// Eye toggle: hides / shows the step without deleting it.
  final void Function(EditStep step, bool enabled) onToggleVisibility;

  final int maxSteps;

  /// Keeps the latest [max] steps (default [kEditStackCap]).
  static List<EditStep> capped(List<EditStep> steps,
      [int max = kEditStackCap]) {
    if (steps.length <= max) return List<EditStep>.from(steps);
    return steps.sublist(steps.length - max);
  }

  @override
  Widget build(BuildContext context) {
    final shown = steps.length > maxSteps
        ? steps.sublist(steps.length - maxSteps)
        : steps;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
            Row(
              children: [
                const Text(
                  'Edit stack',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Session only • ${shown.length} of $maxSteps steps',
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
            const SizedBox(height: 8),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No edits yet — your steps will appear here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 13,
                    color: QalamDesign.muted(context),
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: shown.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final step = shown[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      onTap: () => onReopen(step),
                      title: Text(
                        step.name,
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: step.enabled
                              ? null
                              : QalamDesign.muted(context),
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: () => onToggleVisibility(
                              step,
                              !step.enabled,
                            ),
                            tooltip: step.enabled ? 'Hide step' : 'Show step',
                            icon: Icon(
                              step.enabled
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                              size: 20,
                            ),
                            color: step.enabled
                                ? _amber
                                : QalamDesign.muted(context),
                          ),
                          IconButton(
                            onPressed: () => onReopen(step),
                            tooltip: 'Reopen step',
                            icon: const Icon(Icons.replay, size: 20),
                          ),
                          IconButton(
                            onPressed: () => onDelete(step),
                            tooltip: 'Delete step',
                            icon: const Icon(Icons.delete, size: 20),
                            color: Colors.red,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 8),
            Text(
              'Tap a step to reopen it • The eye hides a step without '
              'deleting • Stack capped at ~20 steps per project • '
              'Session-only until the 3 Dec schema change.',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                color: QalamDesign.muted(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
