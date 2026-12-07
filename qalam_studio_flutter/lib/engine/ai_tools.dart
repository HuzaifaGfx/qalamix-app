/// AI Chat function calling: the Studio tools the chat model can run.
///
/// The chat model does not edit anything itself — it asks the app to run
/// a tool by name (POST /api/qalamix/ai/chat returns
/// `functionCalls: [{name, args}]`), the app runs it against the OPEN
/// Studio project, sends the result back as a `function` history entry,
/// and shows the model's final reply.
///
/// The BACKEND owns the matching function declarations it sends to the
/// model; this file is the app-side mirror and MUST stay in sync with
/// them (same names, same parameters). There is deliberately NO poster
/// / image-generation tool here — the user asked for Studio tools only.
///
/// Safety: a tool marked [AiToolSpec.requiresConfirmation] is
/// destructive (delete / overwrite) and is NEVER run without asking
/// the user first — the chat screen shows a confirmation dialog and
/// sends "user declined" back when the user says no. Safe tools
/// (read / create / edit) run straight away.
///
/// Handlers return a short plain-language result string (the
/// `function` history entry the model reads). A handler never throws
/// for a bad situation (no photo, no text selected, unknown
/// template) — it returns a message saying so, so the model can tell
/// the user. [AiToolRegistry.execute] throws only for an unknown tool
/// name.
library;

/// One tool the chat model may call.
class AiToolSpec {
  const AiToolSpec({
    required this.name,
    required this.description,
    required this.parameters,
    this.requiresConfirmation = false,
  });

  /// Tool name, e.g. `removeBackground`. Must match the backend
  /// declaration exactly.
  final String name;

  /// What the tool does, in the model's words (mirrors the backend
  /// declaration).
  final String description;

  /// JSON-Schema-style parameter object (mirrors the backend
  /// declaration): `{type: 'object', properties: {...},
  /// required: [...]}`.
  final Map<String, dynamic> parameters;

  /// True for destructive actions (delete / overwrite): the chat
  /// screen must ask the user before running.
  final bool requiresConfirmation;
}

/// A tool handler: runs the tool against the open Studio project and
/// returns a short result string for the model.
typedef AiToolHandler = Future<String> Function(Map<String, dynamic> args);

/// The canonical Studio tool list (mirrors the backend declarations).
///
/// * removeBackground / enhanceImage act on the current photo layer
///   of the open project (the selected image, else the canvas photo).
/// * addText / editText / addSticker / changeBackground act on the
///   open project; editText targets a layer by id when given one.
/// * getProjectState / findText are read-only inspect tools: the
///   model calls them first so it can see the project before it
///   edits (autonomous editing, audit options A+D).
/// * openTemplate / createTemplate open or create a project.
/// * moveLayerTo moves a layer to an x,y position; reorderLayer
///   changes its place in the layer stack; duplicateLayer copies
///   the selected layer (or the one named by layerId).
/// * deleteLayer deletes the selected layer — dangerous, confirmed.
const List<AiToolSpec> kAiToolSpecs = <AiToolSpec>[
  AiToolSpec(
    name: 'removeBackground',
    description:
        'Remove the background of the current photo in the open design '
        '(the selected image layer, or the canvas photo). Returns a '
        'transparent cutout of any subject — people, products, logos. '
        'Use when the user asks to remove, cut out or erase a background.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{},
    },
  ),
  AiToolSpec(
    name: 'enhanceImage',
    description:
        'Enhance the current photo in the open design (sharper, brighter, '
        'more vivid) with AI. Use when the user asks to enhance, improve, '
        'sharpen or fix a photo.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{},
    },
  ),
  AiToolSpec(
    name: 'getProjectState',
    description:
        'Read the open design: canvas size, background, the selected '
        'layer, and every layer with its id, type, text, position, size '
        'and style. Read-only — it changes nothing. Call this first '
        'when the user asks about the open project, or before editing '
        'a layer you have not seen yet.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{},
    },
  ),
  AiToolSpec(
    name: 'findText',
    description:
        'Find the text layer that contains the given text in the open '
        'design. Returns each matching layer with its id, current text, '
        'style and position. Read-only — call it before editing text '
        'the user quoted, so you edit the right layer.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'text': <String, dynamic>{
          'type': 'string',
          'description': 'The text to search for (matched case-insensitively).',
        },
      },
      'required': <String>['text'],
    },
  ),
  AiToolSpec(
    name: 'addText',
    description:
        'Add a text layer with the given text to the open design, centred '
        'on the canvas. The text is auto-fitted to its box (the font '
        'shrinks if needed so it does not overflow). Use when the user '
        'asks to add or write text.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'text': <String, dynamic>{
          'type': 'string',
          'description': 'The text to add.',
        },
        'fontSize': <String, dynamic>{
          'type': 'number',
          'description': 'Font size in points (default 44).',
        },
        'color': <String, dynamic>{
          'type': 'string',
          'description': 'Text colour as a hex string, e.g. #F59E0B.',
        },
        'bold': <String, dynamic>{
          'type': 'boolean',
          'description': 'Whether the text is bold.',
        },
      },
      'required': <String>['text'],
    },
  ),
  AiToolSpec(
    name: 'editText',
    description:
        'Edit a text layer in the open design: change its text and/or '
        'its style (size, colour, bold). Pass layerId to edit a '
        'specific layer (use findText first to get it); without a '
        'layerId the selected text layer is edited. The text is '
        'auto-fitted after the edit so the design does not break.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'layerId': <String, dynamic>{
          'type': 'string',
          'description': 'Id of the text layer to edit.',
        },
        'text': <String, dynamic>{
          'type': 'string',
          'description': 'The new text for the layer.',
        },
        'fontSize': <String, dynamic>{
          'type': 'number',
          'description': 'The new font size in points.',
        },
        'color': <String, dynamic>{
          'type': 'string',
          'description': 'New text colour as a hex string, e.g. #F59E0B.',
        },
        'bold': <String, dynamic>{
          'type': 'boolean',
          'description': 'Whether the text is bold.',
        },
      },
    },
  ),
  AiToolSpec(
    name: 'openTemplate',
    description:
        'Open a template from the Qalamix catalog in the editor. Pass '
        'the template id (birthday-card, birthday-invite, eid-post, '
        'ramadan-kareem, shaadi-card, mehndi-night, sale-poster, '
        'business-card, urdu-quote, motivational-quote, cash-memo, '
        'letterhead, urdu-sanad, cv-modern, cv-simple), an occasion '
        'word (birthday, eid, ramadan, wedding, mehndi, sale, business, '
        'quote, cv), or the exact catalog name (e.g. "Simple Birthday '
        'Card"). Use for a ready-made design.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'templateId': <String, dynamic>{
          'type': 'string',
          'description': 'Template id or occasion word.',
        },
        'templateName': <String, dynamic>{
          'type': 'string',
          'description': 'Name of the template to open, e.g. '
              '"Simple Birthday Card".',
        },
      },
    },
  ),
  AiToolSpec(
    name: 'createTemplate',
    description:
        'Create a new blank design canvas in the Studio (a fresh poster / '
        'post / story the user can edit). Use for a fresh blank canvas; '
        'for a ready-made design use openTemplate instead.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'name': <String, dynamic>{
          'type': 'string',
          'description': 'Name for the new design.',
        },
        'category': <String, dynamic>{
          'type': 'string',
          'description':
              'Category for the new design, e.g. Birthday, Wedding, '
              'Business.',
        },
        'occasion': <String, dynamic>{
          'type': 'string',
          'description': 'Occasion or purpose, e.g. birthday, eid, sale.',
        },
        'size': <String, dynamic>{
          'type': 'string',
          'description': 'Canvas size: post (1080x1080), story '
              '(1080x1920) or poster (1080x1350, default).',
          'enum': <String>['post', 'story', 'poster'],
        },
      },
      'required': <String>['name'],
    },
  ),
  AiToolSpec(
    name: 'addSticker',
    description:
        'Add a sticker to the open design: a sticker from the Qalamix '
        'sticker packs (pass stickerId when known, otherwise '
        'stickerName, optionally with its category), or a shape '
        '(crescent, star, heart, flower) or a glyph character.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'stickerId': <String, dynamic>{
          'type': 'string',
          'description': 'Id of the sticker to add.',
        },
        'stickerName': <String, dynamic>{
          'type': 'string',
          'description': 'Name of the sticker to add.',
        },
        'category': <String, dynamic>{
          'type': 'string',
          'description': 'Sticker category, e.g. Islamic.',
        },
        'shape': <String, dynamic>{
          'type': 'string',
          'description': 'Sticker shape: crescent, star, heart, flower.',
          'enum': <String>['crescent', 'star', 'heart', 'flower'],
        },
        'glyph': <String, dynamic>{
          'type': 'string',
          'description': 'A single glyph / emoji character to use as the '
              'sticker.',
        },
      },
    },
  ),
  AiToolSpec(
    name: 'changeBackground',
    description:
        'Change the background of the open design page: a solid colour '
        '(pass color as a hex colour e.g. #F59E0B or a colour name) or '
        'a gradient (pass gradientColors with two or more hex colours).',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'color': <String, dynamic>{
          'type': 'string',
          'description': 'Hex colour (#RRGGBB) or colour name.',
        },
        'gradientColors': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string'},
          'description': 'Two or more hex colours for a gradient '
              'background, e.g. ["#F59E0B", "#B45309"]. Use instead of '
              'color for a gradient.',
        },
      },
    },
  ),
  AiToolSpec(
    name: 'moveLayerTo',
    description:
        'Move a layer in the open design to a new x,y position on the '
        'canvas. If no layerId is given, move the currently selected '
        'layer. Coordinates are canvas points (0,0 is the top-left '
        'corner).',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'layerId': <String, dynamic>{
          'type': 'string',
          'description': 'Id of the layer to move.',
        },
        'x': <String, dynamic>{
          'type': 'number',
          'description': 'New horizontal position of the layer.',
        },
        'y': <String, dynamic>{
          'type': 'number',
          'description': 'New vertical position of the layer.',
        },
      },
      'required': <String>['x', 'y'],
    },
  ),
  AiToolSpec(
    name: 'reorderLayer',
    description:
        'Change the stacking order (z-order) of a layer in the open '
        'design. If no layerId is given, reorder the currently selected '
        'layer. forward: one step up, backward: one step down, front: '
        'to the very top, back: to the very bottom.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'layerId': <String, dynamic>{
          'type': 'string',
          'description': 'Id of the layer to reorder.',
        },
        'direction': <String, dynamic>{
          'type': 'string',
          'description': 'forward: one step up, backward: one step down, '
              'front: to the very top, back: to the very bottom.',
          'enum': <String>['forward', 'backward', 'front', 'back'],
        },
      },
      'required': <String>['direction'],
    },
  ),
  AiToolSpec(
    name: 'duplicateLayer',
    description:
        'Duplicate a layer in the open design. If no layerId is given, '
        'duplicate the currently selected layer.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'layerId': <String, dynamic>{
          'type': 'string',
          'description': 'Id of the layer to duplicate.',
        },
      },
    },
  ),
  AiToolSpec(
    name: 'deleteLayer',
    description:
        'Delete the currently selected layer from the open design. The '
        'user is asked to confirm first.',
    parameters: <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'layerId': <String, dynamic>{
          'type': 'string',
          'description': 'Id of the layer to delete; without it the '
              'selected layer is deleted.',
        },
      },
    },
    requiresConfirmation: true,
  ),
];

/// Thrown by [AiToolRegistry.execute] for an unknown tool name.
class AiToolException implements Exception {
  const AiToolException(this.message);

  final String message;

  @override
  String toString() => 'AiToolException: $message';
}

/// Runs Studio tools for AI Chat: a spec (from [kAiToolSpecs]) plus a
/// handler wired to the open Studio project by the coordinator.
class AiToolRegistry {
  /// Builds a registry from handlers keyed by tool name. Every key
  /// must be a tool in [kAiToolSpecs] — anything else throws
  /// [ArgumentError], so a typo fails loudly in development instead
  /// of silently at chat time.
  AiToolRegistry(Map<String, AiToolHandler> handlers)
      : _tools = <String, _AiTool>{} {
    for (final entry in handlers.entries) {
      final spec = _specByName(entry.key);
      if (spec == null) {
        throw ArgumentError('Unknown AI tool: ${entry.key}');
      }
      _tools[entry.key] = _AiTool(spec: spec, handler: entry.value);
    }
  }

  /// A registry with no tools (chat still answers, it just cannot act).
  AiToolRegistry.empty() : _tools = <String, _AiTool>{};

  final Map<String, _AiTool> _tools;

  /// The chat turn id of the turn currently being served (set by
  /// [AiChatScreen] per user message). Image tools pass it to the
  /// backend with `fromChat: true` so the backend counts the whole
  /// turn once instead of charging the chat call AND the image call
  /// (F9). Null outside a chat turn.
  String? turnId;

  static AiToolSpec? _specByName(String name) {
    for (final spec in kAiToolSpecs) {
      if (spec.name == name) return spec;
    }
    return null;
  }

  /// All registered tools (specs only, for the UI / confirmation).
  List<AiToolSpec> get tools =>
      _tools.values.map((t) => t.spec).toList(growable: false);

  /// The spec for [name], or null when the tool is not registered.
  AiToolSpec? lookup(String name) => _tools[name]?.spec;

  /// Runs [name] with [args] and returns its result string.
  ///
  /// Throws [AiToolException] for an unknown tool. A handler that
  /// throws for any other reason is converted to a failure result
  /// string (never a crash) so the model can report it to the user.
  Future<String> execute(String name, Map<String, dynamic> args) async {
    final tool = _tools[name];
    if (tool == null) {
      throw AiToolException('Unknown tool: $name');
    }
    try {
      return await tool.handler(args);
    } catch (e) {
      return 'Tool $name failed: $e';
    }
  }
}

class _AiTool {
  const _AiTool({required this.spec, required this.handler});

  final AiToolSpec spec;
  final AiToolHandler handler;
}
