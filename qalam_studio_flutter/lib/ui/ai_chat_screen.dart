/// AI Chat screen — chat with the app's AI assistant, which can also
/// operate the open Studio project through tools (see
/// `lib/engine/ai_tools.dart`).
///
/// Neutral name on purpose: the user never sees the provider name
/// anywhere in the app — the title is "AI Chat", and no user-visible
/// string here mentions it.
///
/// How it works:
/// * The user types a message; the screen POSTs it to
///   POST /api/qalamix/ai/chat (`QalamixApi.chat`) with the
///   conversation history. The key lives server-side only.
/// * When the reply carries `functionCalls`, each tool runs against
///   the open Studio project (via the [AiToolRegistry] the Studio
///   passes in), its result goes back as a `function` history entry,
///   and the screen asks for the final reply (max 3 tool rounds).
///   While a tool runs, the chat shows which tool it is
///   ("Removing background…"); dangerous tools (delete) ask the user
///   first with a confirmation dialog.
/// * Daily AI use is limited server-side (free 10/day, premium 50/day,
///   chat + background-remove + enhance combined): a 429 shows the
///   backend's message. The app never counts uses itself.
/// * Chat history is saved on the phone with the same flag-file store
///   the rest of the app uses (`QalamixFlagStore`), so it survives
///   restarts and works offline; the clear button wipes it.
/// * FAQs are pulled from GET /api/qalamix/ai/faqs (never hardcoded),
///   cached on disk for offline use, and refreshed whenever the screen
///   opens. Tapping a question shows its answer from the pulled list.
///   Chat answers are matched FAQ-first server-side; when the backend
///   flags a reply as from the FAQ, the bubble carries an "FAQ" label.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../engine/ai_tools.dart';
import '../online/qalamix_api.dart';
import '../online/qalamix_session.dart';
import 'flag_store.dart';

/// Local chat-history file (flag store) + FAQ cache file.
const String _kChatHistoryFile = 'qalamix_ai_chat.json';
const String _kFaqCacheFile = 'qalamix_ai_faqs.json';

/// Max messages kept in local history.
const int _kMaxHistoryMessages = 50;

/// Max tool rounds per user message (stops runaway tool loops).
const int _kMaxToolRounds = 3;

/// AI Chat lock (Dec 2026): the feature is locked until the next Play
/// Store update. While true, the Home tile shows as locked and tapping
/// it (or any other entry) shows [kAiChatLockedMessage] instead of
/// opening the chat — see the Home tile in `home_screen.dart` and the
/// guard in `StudioScreen._openAiChat`. No chat code is deleted: flip
/// this to `false` in the next release to unlock.
const bool kAiChatLocked = true;

/// Message shown when the user taps the locked AI Chat entry.
const String kAiChatLockedMessage =
    'AI Chat will unlock in the next Play Store update.';

/// Follow-up sent after tool results so the model gives its final
/// reply (the results themselves travel in `history`).
const String _kToolFollowUp =
    'The tool results are in the conversation history. '
    'Please continue with your reply.';

enum AiChatRole { user, model, tool }

/// One chat row: a user message, a model reply, or a tool run.
class AiChatMessage {
  AiChatMessage({
    required this.role,
    required this.text,
    this.toolName,
    this.toolResult,
    this.fromFaq = false,
    this.isError = false,
  });

  factory AiChatMessage.user(String text) =>
      AiChatMessage(role: AiChatRole.user, text: text);

  factory AiChatMessage.model(String text, {bool fromFaq = false}) =>
      AiChatMessage(role: AiChatRole.model, text: text, fromFaq: fromFaq);

  factory AiChatMessage.tool(String toolName, String status) =>
      AiChatMessage(role: AiChatRole.tool, text: status, toolName: toolName);

  factory AiChatMessage.error(String text) =>
      AiChatMessage(role: AiChatRole.model, text: text, isError: true);

  factory AiChatMessage.fromJson(Map<String, dynamic> json) {
    final roleRaw = json['role']?.toString() ?? 'model';
    final role = roleRaw == 'user'
        ? AiChatRole.user
        : roleRaw == 'tool'
            ? AiChatRole.tool
            : AiChatRole.model;
    return AiChatMessage(
      role: role,
      text: json['text']?.toString() ?? '',
      toolName: json['toolName']?.toString(),
      toolResult: json['toolResult']?.toString(),
      fromFaq: json['fromFaq'] == true,
    );
  }

  final AiChatRole role;

  /// Display text: the message, the reply, or the tool status
  /// ("Removing background…" → "Removing background — done").
  /// Mutable so a running tool row can be updated in place.
  String text;

  /// Tool name for [AiChatRole.tool] rows.
  final String? toolName;

  /// The result string sent back to the model (not shown in full).
  /// Mutable: set when the tool finishes.
  String? toolResult;

  /// True when this model reply came from the FAQ list.
  final bool fromFaq;

  /// True for inline error rows (never persisted, never sent).
  final bool isError;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role.name,
        'text': text,
        if (toolName != null) 'toolName': toolName,
        if (toolResult != null) 'toolResult': toolResult,
        if (fromFaq) 'fromFaq': true,
      };

  /// Backend history entry for this row, or null when the row is not
  /// part of the conversation (errors).
  Map<String, dynamic>? toHistoryJson() {
    switch (role) {
      case AiChatRole.user:
        return <String, dynamic>{'role': 'user', 'content': text};
      case AiChatRole.model:
        if (isError) return null;
        return <String, dynamic>{'role': 'model', 'content': text};
      case AiChatRole.tool:
        return <String, dynamic>{
          'role': 'function',
          'name': toolName ?? '',
          'content': toolResult ?? text,
        };
    }
  }
}

/// Loads / saves the local chat history (flag-file store).
class AiChatHistoryStore {
  const AiChatHistoryStore._();

  static Future<List<AiChatMessage>> load() async {
    try {
      final raw = await QalamixFlagStore.read(_kChatHistoryFile);
      if (raw == null || raw.isEmpty) return <AiChatMessage>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <AiChatMessage>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(AiChatMessage.fromJson)
          .where((m) => m.text.isNotEmpty)
          .toList();
    } catch (_) {
      return <AiChatMessage>[];
    }
  }

  static Future<void> save(List<AiChatMessage> messages) async {
    try {
      final kept = messages
          .where((m) => !m.isError)
          .toList(growable: false);
      final tail = kept.length > _kMaxHistoryMessages
          ? kept.sublist(kept.length - _kMaxHistoryMessages)
          : kept;
      await QalamixFlagStore.write(
        _kChatHistoryFile,
        jsonEncode(tail.map((m) => m.toJson()).toList()),
      );
    } catch (_) {}
  }

  static Future<void> clear() async {
    await QalamixFlagStore.write(_kChatHistoryFile, '');
  }
}

/// Loads / saves the cached FAQ list (flag-file store).
class AiFaqCache {
  const AiFaqCache._();

  static Future<List<AiFaq>> load() async {
    try {
      final raw = await QalamixFlagStore.read(_kFaqCacheFile);
      if (raw == null || raw.isEmpty) return <AiFaq>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <AiFaq>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(AiFaq.fromJson)
          .where((f) => f.question.isNotEmpty && f.answer.isNotEmpty)
          .toList();
    } catch (_) {
      return <AiFaq>[];
    }
  }

  static Future<void> save(List<AiFaq> faqs) async {
    try {
      await QalamixFlagStore.write(
        _kFaqCacheFile,
        jsonEncode(faqs.map((f) => f.toJson()).toList()),
      );
    } catch (_) {}
  }
}

/// Short user-facing label for a tool while it runs.
String aiToolDisplayName(String toolName) {
  return switch (toolName) {
    'removeBackground' => 'Removing background',
    'enhanceImage' => 'Enhancing photo',
    'addText' => 'Adding text',
    'editText' => 'Editing text',
    'openTemplate' => 'Opening template',
    'createTemplate' => 'Creating design',
    'addSticker' => 'Adding sticker',
    'changeBackground' => 'Changing background',
    'moveLayer' => 'Moving layer',
    'deleteLayer' => 'Deleting layer',
    _ => toolName,
  };
}

/// AI Chat screen: messages list + input box + send button.
class AiChatScreen extends StatefulWidget {
  AiChatScreen({
    super.key,
    QalamixApi? api,
    AiToolRegistry? tools,
    String? token,
  })  : _api = api ?? QalamixApi(),
        _tools = tools ?? AiToolRegistry.empty(),
        _token = token ?? QalamixSession.instance.token;

  final QalamixApi _api;
  final AiToolRegistry _tools;
  final String? _token;

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final List<AiChatMessage> _messages = <AiChatMessage>[];
  List<AiFaq> _faqs = <AiFaq>[];
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _sending = false;
  bool _loadingHistory = true;

  bool get _loggedIn => widget._token != null && widget._token!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_loadInitial());
  }

  Future<void> _loadInitial() async {
    final history = await AiChatHistoryStore.load();
    final cachedFaqs = await AiFaqCache.load();
    if (!mounted) return;
    setState(() {
      _messages.addAll(history);
      _faqs = cachedFaqs;
      _loadingHistory = false;
    });
    _scrollToBottom();
    // Refresh the FAQ list every time the screen opens; the cached
    // copy stays visible (offline) when the refresh fails.
    try {
      final fresh = await widget._api.faqs(token: widget._token);
      if (!mounted) return;
      setState(() => _faqs = fresh);
      await AiFaqCache.save(fresh);
    } catch (_) {}
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _backendHistory() {
    return _messages
        .map((m) => m.toHistoryJson())
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  Future<void> _persistHistory() async {
    await AiChatHistoryStore.save(_messages);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendMessage() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending || !_loggedIn) return;
    _inputController.clear();
    setState(() {
      _messages.add(AiChatMessage.user(text));
      _sending = true;
    });
    // Fire-and-forget: history is a best-effort cache, and awaiting a
    // real async file write here would stall the send flow.
    unawaited(_persistHistory());
    _scrollToBottom();
    try {
      await _runChat(text);
    } on QalamixApiException catch (e) {
      if (mounted) {
        setState(() => _messages.add(AiChatMessage.error(e.message)));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _messages.add(AiChatMessage.error(
              'Something went wrong. Check your connection and retry.',
            )));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    unawaited(_persistHistory());
    _scrollToBottom();
  }

  /// One user message → model reply, running any requested tools.
  Future<void> _runChat(String text) async {
    var reply = await widget._api.chat(
      text,
      history: _backendHistory(),
      token: widget._token,
    );
    var rounds = 0;
    while (reply.functionCalls.isNotEmpty && rounds < _kMaxToolRounds) {
      rounds++;
      for (final call in reply.functionCalls) {
        if (!mounted) return;
        final spec = widget._tools.lookup(call.name);
        final display = aiToolDisplayName(call.name);
        final toolMessage = AiChatMessage.tool(call.name, '$display…');
        setState(() => _messages.add(toolMessage));
        _scrollToBottom();
        String result;
        if (spec == null) {
          result = 'Unknown tool: ${call.name}.';
        } else if (spec.requiresConfirmation) {
          final confirmed = await _confirmToolRun(spec, call.args);
          if (!mounted) return;
          if (!confirmed) {
            result = 'The user declined to run ${call.name}.';
          } else {
            result = await widget._tools.execute(call.name, call.args);
          }
        } else {
          result = await widget._tools.execute(call.name, call.args);
        }
        if (!mounted) return;
        setState(() {
          toolMessage.text = '$display — done';
          toolMessage.toolResult = result;
        });
        unawaited(_persistHistory());
      }
      if (!mounted) return;
      reply = await widget._api.chat(
        _kToolFollowUp,
        history: _backendHistory(),
        token: widget._token,
      );
    }
    if (!mounted) return;
    if (reply.reply.isNotEmpty) {
      setState(() => _messages.add(
            AiChatMessage.model(reply.reply, fromFaq: reply.fromFaq),
          ));
    }
  }

  /// Dangerous tools never run unasked: the user confirms (or
  /// declines) before anything is deleted or overwritten.
  Future<bool> _confirmToolRun(
    AiToolSpec spec,
    Map<String, dynamic> args,
  ) async {
    final argsText = args.isEmpty
        ? ''
        : jsonEncode(args).replaceAll(RegExp(r'\s+'), ' ');
    final shownArgs = argsText.length > 200
        ? '${argsText.substring(0, 200)}…'
        : argsText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: Text(
          '${aiToolDisplayName(spec.name)}?',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'AI Chat wants to run "${spec.name}" on your design.'
          '${shownArgs.isEmpty ? '' : '\n\n$shownArgs'}\n\n'
          'This cannot be undone from chat (use Undo in the Studio).',
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              // Ink on amber (not white): the app theme's onPrimary is
              // ink, and white-on-amber is only ~2:1.
              foregroundColor: const Color(0xFF1C1917),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              // Same trap as the composer send button (see
              // _buildInputRow): the app theme's filledButtonTheme
              // minimumSize is Size.fromHeight(48) = infinite width.
              // Dialog actions lay out in a row, so this button must
              // declare its own finite size or it gets an invalid
              // infinite-width constraint.
              minimumSize: const Size(64, 48),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Run',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: const Text(
          'Clear chat history?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'This deletes the saved AI Chat history on this phone.',
          style: TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              // Finite size: see the 'Run' button above — the theme's
              // filledButtonTheme minimumSize is an infinite width.
              minimumSize: const Size(64, 48),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await AiChatHistoryStore.clear();
    setState(() => _messages.clear());
  }

  /// FAQ list (already pulled + cached): tapping a question shows its
  /// answer from the list — no extra server call.
  Future<void> _openFaqs() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  'Common questions',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  'Tap a question to see its answer.',
                  style: TextStyle(
                      fontSize: 13,
                      color:
                          Theme.of(ctx).colorScheme.onSurfaceVariant),
                ),
              ),
              Expanded(
                child: _faqs.isEmpty
                    ? Center(
                        child: Text(
                          'No FAQs yet. Check your connection and reopen.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: Theme.of(ctx)
                                  .colorScheme
                                  .onSurfaceVariant),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _faqs.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (c, i) {
                          final faq = _faqs[i];
                          return ListTile(
                            title: Text(
                              faq.question,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: Theme.of(c)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _showFaqAnswer(faq);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showFaqAnswer(AiFaq faq) {
    setState(() {
      _messages.add(AiChatMessage.user(faq.question));
      _messages.add(AiChatMessage.model(faq.answer, fromFaq: true));
    });
    unawaited(_persistHistory());
    _scrollToBottom();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'AI Chat',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline_rounded),
            tooltip: 'Common questions',
            onPressed: _openFaqs,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: 'Clear history',
            onPressed: _messages.isEmpty ? null : _clearHistory,
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_loggedIn)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: const Color(0xFFFEF3C7),
              child: const Text(
                'Log in to use AI Chat — open your account from Home.',
                style: TextStyle(fontSize: 13.5, color: Color(0xFF92400E)),
              ),
            ),
          Expanded(
            child: _loadingHistory
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? _buildEmptyState(colorScheme)
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        itemCount:
                            _messages.length + (_sending ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (_sending && index == _messages.length) {
                            return _buildThinkingRow(colorScheme);
                          }
                          return _buildMessageRow(
                            _messages[index],
                            colorScheme,
                          );
                        },
                      ),
          ),
          _buildInputRow(colorScheme),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ColorScheme colorScheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.auto_awesome_rounded,
                size: 32,
                color: Color(0xFFF59E0B),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Ask AI anything',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              'Ask about Qalamix, or tell AI to edit your design — '
              '"is text ko bada kar do", "background change kar do".',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: colorScheme.onSurface.withOpacity(0.65),
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThinkingRow(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text(
            'AI is thinking…',
            style: TextStyle(
              fontSize: 13.5,
              color: colorScheme.onSurface.withOpacity(0.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageRow(AiChatMessage message, ColorScheme colorScheme) {
    final isUser = message.role == AiChatRole.user;
    final isTool = message.role == AiChatRole.tool;
    final bubbleColor = message.isError
        ? const Color(0xFFFEE2E2)
        : isUser
            ? const Color(0xFFF59E0B)
            : isTool
                ? colorScheme.surfaceContainerHighest
                : colorScheme.surfaceContainerHighest;
    final textColor = message.isError
        ? const Color(0xFF991B1B)
        : isUser
            ? const Color(0xFF1C1917)
            : colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (message.fromFaq && !isUser)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 3),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFD97706).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'FAQ',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF92400E),
                  ),
                ),
              ),
            ),
          Row(
            mainAxisAlignment:
                isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              if (isTool)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    Icons.build_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: bubbleColor,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    message.text,
                    style: TextStyle(fontSize: 14.5, color: textColor, height: 1.45),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInputRow(ColorScheme colorScheme) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          border: Border(
            top: BorderSide(color: colorScheme.outline.withOpacity(0.2)),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _inputController,
                enabled: _loggedIn && !_sending,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendMessage(),
                decoration: InputDecoration(
                  hintText: _loggedIn
                      ? 'Type a message…'
                      : 'Log in to chat',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
                // Ink on amber (not white): matches the app theme's
                // onPrimary and reads far better at small sizes.
                foregroundColor: const Color(0xFF1C1917),
                shape: const CircleBorder(),
                padding: const EdgeInsets.all(12),
                // The app theme's filledButtonTheme sets
                // minimumSize: Size.fromHeight(48) — i.e. an INFINITE
                // minimum width (the standard "full-width button"
                // idiom). This circular send button lives in a Row, so
                // it must declare its own finite size: without this,
                // the button got BoxConstraints(w=Infinity, 48<=h) —
                // a debug assert, and in release a degenerate layout
                // (button paints nothing, the text field is squeezed
                // to zero width and balloons to maxLines tall).
                // See test/ai_chat_composer_test.dart.
                minimumSize: const Size(48, 48),
              ),
              onPressed:
                  (_loggedIn && !_sending) ? _sendMessage : null,
              child: const Icon(Icons.send_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
