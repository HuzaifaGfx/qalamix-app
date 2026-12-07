import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../engine/ai_tools.dart';
import '../engine/filter_matrix.dart';
import '../engine/layer_canvas.dart';
import '../engine/text_autofit.dart';
import '../main.dart';
import '../models/design_project.dart';
import '../online/qalamix_api.dart';
import '../online/qalamix_session.dart';
import '../storage/local_project_store.dart';
import 'announcements_sheet.dart';
import 'auth_screen.dart';
import 'image_crop_sheet.dart';
import 'add_panel.dart';
import 'adjust_panel.dart';
import 'ai_chat_screen.dart';
import 'batch_edit.dart';
import 'bg_finish.dart';
import 'bg_remover_flow.dart';
import 'collage_screen.dart';
import 'compare_overlay.dart';
import 'create_chooser.dart';
import 'design_system.dart';
import 'docs_tools_screen.dart';
import 'draw_panel.dart';
import 'draw_strokes.dart';
import 'edit_stack.dart';
import 'enhance_panel.dart';
import 'export_sheet.dart';
import 'flag_store.dart';
import 'font_picker.dart';
import 'home_polish.dart';
import 'home_screen.dart';
import 'looks_sheet.dart';
import 'selective_edits.dart';
import 'motion.dart';
import 'new_project_sheet.dart';
import 'onboarding_screen.dart';
import 'paper_screens.dart';
import 'paywall_screen.dart';
import 'pdf_import.dart';
import 'project_pdf_export.dart';
import 'quick_fill_sheet.dart';
import 'roman_urdu.dart';
import 'settings_screen.dart';
import 'share_card.dart';
import 'styles_panel.dart';
import 'template_data.dart';
import 'template_detail_screen.dart';
import 'templates_screen.dart';

class _JpgEncodeRequest {
  const _JpgEncodeRequest(this.pngBytes, this.quality);
  final Uint8List pngBytes;
  final int quality;
}

/// THE one canvas-size list (Phase 2, M9): the Tab 0 presets, the
/// Create chooser size row and the export presets all resolve here.
/// A4 is 992×1403 — the size the Pages view, business templates and PDF
/// export already use; the Create chooser's outlier (1654×2339) is gone.
/// (ExportSheet's presets are OUTPUT sizes — same aspects, different job
/// — and map onto this list by aspect.)
const List<(String, double, double)> kCanvasSizePresets =
    <(String, double, double)>[
  ('A4 Doc 992×1403', 992, 1403),
  ('A4 Landscape 1403×992', 1403, 992),
  ('Card 1050×600', 1050, 600),
  ('Poster 900×1200', 900, 1200),
  ('Square 1080×1080', 1080, 1080),
  ('Story 1080×1920', 1080, 1920),
  ('Post 1080×1350', 1080, 1350),
  ('Wide 1280×720', 1280, 720),
];

Uint8List? _encodeJpgFromPngIsolate(_JpgEncodeRequest request) {
  final decoded = img.decodePng(request.pngBytes);
  if (decoded == null) return null;
  return Uint8List.fromList(img.encodeJpg(decoded, quality: request.quality));
}

/// L3: image dimensions from the encoded header only — no full decode.
/// `ui.ImageDescriptor.encoded` parses the header (JPEG/PNG/WebP) and
/// exposes width/height without decoding pixels, so asking "how big is
/// this photo" no longer costs a ~48 MB full-res decode on the main
/// thread. Returns null when the bytes have no readable header.
Future<(double, double)?> _imageDimensionsFromBytes(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width <= 0 || descriptor.height <= 0) return null;
      return (descriptor.width.toDouble(), descriptor.height.toDouble());
    } finally {
      descriptor.dispose();
    }
  } catch (_) {
    return null;
  } finally {
    buffer?.dispose();
  }
}

/// L4: reframe request for [_reframePngToAspectIsolate]. Plain data
/// only, so compute() can
/// send it to the worker isolate.
class _ReframeRequest {
  const _ReframeRequest(this.pngBytes, this.targetAspect, this.maxLongestSide);
  final Uint8List pngBytes;
  final double targetAspect;

  /// Longest side of the result, or 0 for "keep the cropped size".
  final int maxLongestSide;
}

/// L4: centre-crops [request.pngBytes] to [request.targetAspect]
/// (width / height) for the preset export path. Runs in an
/// isolate via compute() — decode + crop + PNG encode no longer block
/// the UI. Returns null when no reframe is needed (aspect already
/// matches, or the bytes do not decode) — the caller then keeps the
/// original bytes.
Uint8List? _reframePngToAspectIsolate(_ReframeRequest request) {
  final pngBytes = request.pngBytes;
  final targetAspect = request.targetAspect;
  if (targetAspect <= 0) return null;
  final decoded = img.decodePng(pngBytes);
  if (decoded == null) return null;
  final currentAspect = decoded.width / decoded.height;
  if ((currentAspect - targetAspect).abs() < 0.01) return null;
  late final img.Image cropped;
  if (currentAspect > targetAspect) {
    // Too wide — crop the sides.
    final w = (decoded.height * targetAspect).round();
    final x = ((decoded.width - w) / 2).round();
    cropped =
        img.copyCrop(decoded, x: x, y: 0, width: w, height: decoded.height);
  } else {
    // Too tall — crop top and bottom.
    final h = (decoded.width / targetAspect).round();
    final y = ((decoded.height - h) / 2).round();
    cropped =
        img.copyCrop(decoded, x: 0, y: y, width: decoded.width, height: h);
  }
  return Uint8List.fromList(img.encodePng(cropped));
}

/// L1: a slider row that owns its own value notifier. A drag updates
/// the notifier, which rebuilds ONLY this row (thumb + value label)
/// through a ValueListenableBuilder with the static label passed as
/// `child:`. The parent's [onChanged] only mutates the layer and bumps
/// the canvas repaint tick (see [_StudioScreenState._liveLayerChange]) —
/// it never calls setState, so a slider tick no longer rebuilds all
/// five tabs. External value changes (layer switch, undo, preset,
/// +/- buttons) arrive as a new [value] and are synced in
/// didUpdateWidget; the row's own drags are tracked separately so they
/// are never clobbered by that sync.
class _SliderRow extends StatefulWidget {
  const _SliderRow(
    this.label,
    this.value,
    this.min,
    this.max,
    this.onChanged, {
    this.onChangeEnd,
    this.allowCustomInput = false,
    this.inputMin,
    this.inputMax,
    this.numberBoxKey,
    this.detents,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final bool allowCustomInput;
  final double? inputMin;
  final double? inputMax;

  /// Key for the exact-number box (only the Size row uses one): keeps
  /// the box's text in sync when the selected layer changes.
  final Key? numberBoxKey;

  /// Snap points for detent haptics (Phase E §7.3): a light click fires
  /// when the drag crosses one of these values, never on every tick.
  /// Null/empty means no haptics on this row.
  final List<double>? detents;

  @override
  State<_SliderRow> createState() => _SliderRowState();
}

class _SliderRowState extends State<_SliderRow> {
  late final ValueNotifier<double> _value;
  late double _lastExternalValue;

  @override
  void initState() {
    super.initState();
    _value = ValueNotifier<double>(widget.value);
    _lastExternalValue = widget.value;
  }

  @override
  void didUpdateWidget(covariant _SliderRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _lastExternalValue) {
      _lastExternalValue = widget.value;
      _value.value = widget.value;
    }
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  void _onChanged(double v) {
    QalamixDetentHaptics.maybeClick(
      previous: _value.value,
      next: v,
      detents: widget.detents ?? const <double>[],
    );
    _lastExternalValue = v;
    _value.value = v;
    widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? const Color(0xFFD6D3D1) : const Color(0xFF57534E);
    final textColor =
        isDark ? const Color(0xFFFAFAF9) : const Color(0xFF1C1917);
    final amber = isDark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B);
    final iMin = widget.inputMin ?? widget.min;
    final iMax = widget.inputMax ?? widget.max;
    final labelChild = SizedBox(
      width: 110,
      child: Text(
        widget.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: 12, fontWeight: FontWeight.w500, color: subColor),
      ),
    );
    return ValueListenableBuilder<double>(
      valueListenable: _value,
      builder: (context, val, child) {
        return Row(
          children: [
            child!,
            Expanded(
              child: Slider(
                value: val.clamp(widget.min, widget.max),
                min: widget.min,
                max: widget.max,
                activeColor: amber,
                onChanged: _onChanged,
                onChangeEnd: widget.onChangeEnd,
              ),
            ),
            if (widget.allowCustomInput)
              SizedBox(
                width: 58,
                child: _ExactNumberBox(
                  key: widget.numberBoxKey,
                  value: val,
                  min: iMin,
                  max: iMax,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                  onChanged: _onChanged,
                ),
              )
            else
              SizedBox(
                width: 42,
                child: Text(
                  val.toStringAsFixed(val > 5 ? 0 : 2),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: textColor),
                ),
              ),
          ],
        );
      },
      child: labelChild,
    );
  }
}

class StudioScreen extends StatefulWidget {
  const StudioScreen({super.key});

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

/// Phase 3: the bottom panel’s single-purpose content. The 4-tab
/// inspector is gone — the 5-item rail picks one of these at a time.
enum _StudioPanel { text, layers, advanced, size }

class _StudioScreenState extends State<StudioScreen>
    with WidgetsBindingObserver {
  static const Color _brandNib = Color(0xFFF59E0B);
  Color get _amber =>
      _isDark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B);
  Color get _inkPrimary => _amber;
  Color get _onInkPrimary => const Color(0xFF1C1917);
  Color get _brandNibInk =>
      _isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
  Color get _brandNibOnInk => const Color(0xFF1C1917);
  Color get _amberTintBg => _isDark
      ? const Color(0xFFF59E0B).withOpacity(0.18)
      : const Color(0xFFFFF6E0);
  Color get _amberTintBorder =>
      _isDark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B);
  Color get _scannerTeal =>
      _isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488);
  Color get _scannerTealBg => _isDark
      ? const Color(0xFF0D9488).withOpacity(0.18)
      : const Color(0xFFF0FDFA);
  Color get _scannerTealBorder => _isDark
      ? const Color(0xFF2DD4BF).withOpacity(0.36)
      : const Color(0xFF99F6E4);
  static const MethodChannel _mediaChannel =
      MethodChannel('com.qalam.studio/media');

  final ImagePicker _picker = ImagePicker();
  final GlobalKey _canvasExportKey = GlobalKey();
  final TextEditingController _textController = TextEditingController();
  final TextEditingController _sigTextController = TextEditingController();

  List<DesignProject> _projects = [];

  /// Phase E (§7.4 skeleton): true until [_loadSavedProjects] finishes
  /// its first async disk load. While true, Home shows skeleton cards
  /// in the Recent Projects grid instead of the empty state — on cold
  /// start the list used to flash "no projects" before the real list
  /// popped in.
  bool _projectsLoading = true;
  String _projectSearchQuery = '';
  final TextEditingController _projectSearchController =
      TextEditingController();
  String _projectSort = 'newest'; // 'newest' | 'oldest' | 'name'
  List<DesignProject> get _filteredProjects {
    final q = _projectSearchQuery.trim().toLowerCase();
    final list = q.isEmpty
        ? List<DesignProject>.from(_projects)
        : _projects.where((p) => p.name.toLowerCase().contains(q)).toList();
    // Display-only sort; the stored order of _projects is never changed.
    switch (_projectSort) {
      case 'oldest':
        list.sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
        break;
      case 'name':
        list.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
      case 'newest':
      default:
        list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        break;
    }
    return list;
  }

  late DesignProject _project;
  int _pageIndex = 0;
  String? _selectedLayerId;
  int _navIndex = 0; // Grade 1: 0=Home, 1=Projects, 2=Create (action),
  // 3=Templates, 4=More (Docs Tools hub). Create never becomes selected.
  // Nav index -> IndexedStack child (nav 2 is an action, never selected).
  static const _navToStack = <int>[1, 3, 1, 2, 4];
  // Docs Tools sub-view inside the More tab: null = hub grid,
  // 'sign' | 'docs' = the relocated Sign & Seal / Docs views
  // (features unchanged, only their entry point moved).
  String? _docsTool;
  bool _inStudio = false;
  (int, String)? _studioEntrySnapshot;
  // Phase 3: the 4-tab inspector is gone. The bottom panel shows ONE
  // single-purpose content at a time, picked by the 5-item rail
  // (Looks / Text / BG Remove / Layers / More). null = panel closed.
  _StudioPanel? _panelKind;
  // Option A (panel-size research): one sheet, three snap points.
  // _sheetExpanded=false -> peek (handle + rail only, ~100 dp, canvas
  // ~62%); expanded + not tall -> half (50% of screen, M3 cap);
  // expanded + tall -> full (85%, long lists only). Nothing
  // auto-opens the sheet: it stays at peek until the user drags it
  // up, taps a rail item, or taps Edit in the floating layer pill.
  bool _sheetExpanded = false;
  bool _sheetTall = false;
  // Option A: canvas zoom lives in the top bar now. Owned here so the
  // top bar and the canvas share one zoom value (see
  // CanvasZoomController in layer_canvas.dart).
  final CanvasZoomController _canvasZoomController = CanvasZoomController();
  // L1: slider ticks never call setState. A tick mutates the layer and
  // bumps this notifier; the artboard painter listens to it and
  // repaints, while the slider row rebuilds itself through its own
  // ValueListenableBuilder (see _SliderRow). Nothing else rebuilds.
  final ValueNotifier<int> _canvasRepaintTick = ValueNotifier<int>(0);
  // L2: true while a canvas-affecting slider is being dragged. The
  // painter renders effects at preview quality (blur stack skipped)
  // until the drag ends.
  final ValueNotifier<bool> _canvasPreviewQuality = ValueNotifier<bool>(false);
  // L1 lazy tabs: the IndexedStack builds a tab's subtree on first
  // visit only (Home is pre-added). Visited tabs stay mounted, so
  // scroll/slider state survives a tab switch.
  final Set<int> _visitedTabs = {1};
  // New Text panel (deep research §7): which of its 6 sections are open.
  // Text (0) is open by default; reset on every text-layer select so the
  // panel always starts from the same place.
  final Set<int> _openTextSections = {0};
  // New Text panel: "More colours" row open or not (Colour section).
  bool _textColorMoreOpen = false;
  // Selective Edits state: the control points and values the user set.
  // Values apply whole-photo (see _openSelectiveEditsSheet); points are
  // kept for the 3 Dec engine.
  List<SelectivePoint> _selectivePoints = const [];
  SelectiveValues _selectiveValues = const SelectiveValues();
  Timer? _autosaveTimer;
  Timer? _signSealAutosaveTimer;
  final Map<String, Uint8List> _projectThumbCache = {};
  final Map<String, int> _projectThumbStamp = {};

  /// L3: project thumbnails are an LRU of 20 (a Dart Map literal is a
  /// LinkedHashMap, so the first key is the oldest). The disk copy in
  /// `qalamix_thumbs/` is untouched — an evicted entry is re-generated
  /// on demand by [_ensureProjectThumbnails].
  void _cacheProjectThumb(String id, Uint8List bytes, int stamp) {
    _projectThumbCache.remove(id);
    _projectThumbCache[id] = bytes;
    _projectThumbStamp[id] = stamp;
    while (_projectThumbCache.length > 20) {
      final evicted = _projectThumbCache.keys.first;
      _projectThumbCache.remove(evicted);
      _projectThumbStamp.remove(evicted);
    }
  }

  final Set<String> _projectThumbGenerating = {};
  bool _exportTransparentCanvas = false;
  bool _showGuides = true;
  bool _hideOverlaysForExport = false;
  final List<_ScannedDocPage> _scannedPages = [];
  int _activeScanIdx = 0;
  int _whiteRemovalSeq = 0;
  int _guillocheSeq = 0;
  int _bgRemovalSeq = 0;
  int _enhanceSeq = 0;
  bool _showLaunchSplash = true;
  double _launchSplashOpacity = 1.0;
  final List<(int, String)> _undoStack = [];
  final List<(int, String)> _redoStack = [];

  // --- Mockup (v3/v4) integration state — session-only, nothing here is
  // persisted into the project file (`.qalamix.json` schema untouched). ---
  DateTime? _lastSavedAt;
  final Set<String> _selectedProjectIds = <String>{};
  bool _projectSelectMode = false;
  StylePreset? _pendingStylePreset;
  final List<EditStep> _editSteps = <EditStep>[];
  final List<EditStep> _redoSteps = <EditStep>[];
  String _exportFormat = 'png';
  int _exportJpgQuality = 85;

  // Looks sheet state (Phase 2, M1/M2): the one preset strip + the one
  // Enhance. `_currentLookName` / `_adjustValues` mirror the target
  // image layer's filters; `_enhanceChoice` is the last mode/amount the
  // user picked (the engine runs on Apply); `_compareHolding` drives
  // the canvas CompareOverlay while the Looks sheet's Hold button is
  // held, and `_looksSheetOpen` scopes that override to the sheet.
  String _currentLookName = 'Original';
  Map<String, double> _adjustValues = AdjustPanel.defaultValues;
  (EnhanceMode, double) _enhanceChoice = (EnhanceMode.auto, 60);
  bool _compareHolding = false;
  bool _looksSheetOpen = false;
  bool _isMeasuringCache = false;
  int _cacheSizeBytes = 0;
  // Online backend (3 Dec): the session singleton owns the login
  // state and the cached server lists. The coordinator only listens
  // and rebuilds — see _restoreOnlineSession / _onOnlineDataChanged.
  // `_dismissedAnnouncementId` hides the Home banner for this run
  // only (the full list stays behind the bell).
  String? _dismissedAnnouncementId;
  BackgroundFinish _bgFinish =
      const BackgroundFinish(background: BackgroundChoice.transparent);
  File? _compareOriginalFile;
  bool _compareActive = false;
  bool _isBatchRunning = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  final List<_CustomInstalledFont> _customFonts = [];
  List<_FontCatalogEntry> _googleDirectoryFonts = [];
  bool _loadingGoogleDirectory = false;
  final Set<String> _previewLoadingFamilies = {};
  final Set<String> _loadedFontFamilies = {
    'NotoNastaliqUrdu',
    'Gulzar',
    'NotoNaskhArabic',
    'IBMPlexSansArabicSemiBold',
    'PlusJakartaSans',
    'PlayfairDisplay',
  };

  // Global Saving HUD overlay state
  OverlayEntry? _saveHudEntry;
  Timer? _saveHudTimer;
  String _saveHudPhase = 'saving'; // 'saving' | 'saved' | 'error'
  String _saveHudTitle = 'Saving...';
  String _saveHudSubtitle = '';

  // Signature Studio state
  int _sigMode = 0;
  String _sigFontFamily = 'GreatVibes';
  Color _sigInkColor = const Color(0xFF0F172A);
  double _sigFontSize = 78;
  double _sigLetterSpacing = 0.0;
  bool _sigSlanted = true;
  bool _sigBold = false;
  bool _sigTransparentBg = true;
  double _sigPenWidth = 4.0;
  Size _sigCanvasSize = const Size(1100, 520);
  String _sigPenType = 'fountain';
  bool _sigAutoSmooth = true;
  final List<_SigStroke> _sigStrokes = [];
  final List<_SigStroke> _sigRedoStrokes = [];
  List<_SigPoint>? _sigCurrentStroke;
  String? _sigScanRawPath;
  Uint8List? _sigScanProcessedBytes;
  bool _sigScanProcessing = false;
  double _sigScanSensitivity = 56.0;
  Color? _sigScanRecolor;
  bool _sigScanAutoTrim = true;
  bool _sigScanShowOriginal = false;
  String? _customEffectPreviewPath;

  // Rubber Stamp / مہر Maker state
  String _stampShape = 'round'; // 'round', 'oval', 'box'
  final TextEditingController _stampOrgCtrl = TextEditingController();
  final TextEditingController _stampStatusCtrl = TextEditingController();
  final TextEditingController _stampSubCtrl = TextEditingController();
  Color _stampInkColor = const Color(0xFF1E3A8A);
  bool _stampShowDate = true;
  bool _stampTransparentBg = true;

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _cardBg => _isDark ? const Color(0xFF1C1917) : Colors.white;
  Color get _panelBg => _isDark ? const Color(0xFF1C1917) : Colors.white;
  Color get _inputBg =>
      _isDark ? const Color(0xFF0C0A09) : const Color(0xFFFAF8F4);
  Color get _chipBg =>
      _isDark ? const Color(0xFF292524) : const Color(0xFFF3F0E9);
  Color get _borderColor =>
      _isDark ? const Color(0xFF44403C) : const Color(0xFFE7E2D8);
  Color get _textColor =>
      _isDark ? const Color(0xFFFAFAF9) : const Color(0xFF1C1917);
  Color get _subColor =>
      _isDark ? const Color(0xFFD6D3D1) : const Color(0xFF57534E);
  Color get _mutedColor =>
      _isDark ? const Color(0xFFA8A29E) : const Color(0xFF78716C);
  Color get _accentText =>
      _isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _project = _buildDefaultProject();
    _loadSavedProjects();
    _loadSignSealDraft();
    _loadInstalledCustomFonts();
    _loadExportDefaults();
    // Online backend: restore the stored login (validates the token
    // with /me when online) and refresh the server lists in the
    // background. Best-effort — offline the app just keeps working.
    QalamixSession.instance.user.addListener(_onOnlineDataChanged);
    QalamixSession.instance.onlineDataVersion
        .addListener(_onOnlineDataChanged);
    unawaited(_restoreOnlineSession());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Template-first onboarding (mockup screen ㉔) is the first-launch
      // experience now. The Quick Guide auto-show stays killed — the
      // guide itself is still reachable from More > Help.
      if (!mounted) return;
      unawaited(OnboardingFlow.showIfNeeded(
        context,
        onPick: _handleOnboardingPick,
      ));
    });
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      setState(() => _launchSplashOpacity = 0.0);
      Future<void>.delayed(const Duration(milliseconds: 420), () {
        if (mounted) setState(() => _showLaunchSplash = false);
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_autosaveTimer?.isActive ?? false) {
        _autosaveTimer?.cancel();
        unawaited(_saveCurrentProject(showToast: false));
      }
      if (_signSealAutosaveTimer?.isActive ?? false) {
        _signSealAutosaveTimer?.cancel();
        unawaited(_saveSignSealDraft());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    QalamixSession.instance.user.removeListener(_onOnlineDataChanged);
    QalamixSession.instance.onlineDataVersion
        .removeListener(_onOnlineDataChanged);
    _autosaveTimer?.cancel();
    _signSealAutosaveTimer?.cancel();
    _saveHudTimer?.cancel();
    _saveHudEntry?.remove();
    _saveHudEntry = null;
    _textController.dispose();
    _canvasZoomController.dispose();
    _canvasRepaintTick.dispose();
    _canvasPreviewQuality.dispose();
    _sigTextController.dispose();
    _projectSearchController.dispose();
    _stampOrgCtrl.dispose();
    _stampStatusCtrl.dispose();
    _stampSubCtrl.dispose();
    super.dispose();
  }

  void _showSaveHud({
    required String phase,
    required String title,
    String subtitle = '',
  }) {
    if (!mounted) return;
    _saveHudPhase = phase;
    _saveHudTitle = title;
    _saveHudSubtitle = subtitle;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    if (_saveHudEntry == null) {
      _saveHudEntry = OverlayEntry(
        builder: (ctx) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final isSaving = _saveHudPhase == 'saving';
          final isError = _saveHudPhase == 'error';
          final borderCol = isError
              ? const Color(0xFFEF4444)
              : (isSaving ? _brandNib : const Color(0xFF10B981));
          return Positioned(
            top: MediaQuery.of(ctx).padding.top + 12,
            left: 16,
            right: 16,
            child: IgnorePointer(
              child: Center(
                child: Material(
                  color: Colors.transparent,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    constraints: const BoxConstraints(maxWidth: 340),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E222B) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: borderCol.withOpacity(0.75), width: 1.4),
                      boxShadow: [
                        BoxShadow(
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                          color: Colors.black.withOpacity(isDark ? 0.45 : 0.16),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 200),
                              child: isSaving
                                  ? SizedBox(
                                      key: const ValueKey('hud_spin'),
                                      width: 22,
                                      height: 22,
                                      child: const CircularProgressIndicator(
                                        strokeWidth: 2.6,
                                        color: _brandNib,
                                      ),
                                    )
                                  : isError
                                      ? Icon(
                                          Icons.error_outline_rounded,
                                          key: ValueKey(_saveHudPhase),
                                          color: const Color(0xFFEF4444),
                                          size: 24,
                                        )
                                      // Phase E (§7.3 export success): the
                                      // check pops 0.8→1.0 in 300 ms with
                                      // one overshoot (easeOutBack) as it
                                      // mounts — a fresh key per phase, so
                                      // the pop replays on every success.
                                      : TweenAnimationBuilder<double>(
                                          key: ValueKey(_saveHudPhase),
                                          tween: Tween<double>(
                                              begin: 0.8, end: 1.0),
                                          duration:
                                              const Duration(milliseconds: 300),
                                          curve: Curves.easeOutBack,
                                          builder: (context, scale, child) {
                                            return Transform.scale(
                                              scale: scale,
                                              child: child,
                                            );
                                          },
                                          child: const Icon(
                                            Icons.check_circle_rounded,
                                            color: Color(0xFF10B981),
                                            size: 24,
                                          ),
                                        ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _saveHudTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                    ),
                                  ),
                                  if (_saveHudSubtitle.isNotEmpty)
                                    Text(
                                      _saveHudSubtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isDark
                                            ? const Color(0xFF94A3B8)
                                            : const Color(0xFF475569),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (isSaving) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              minHeight: 3,
                              color: _brandNib,
                              backgroundColor: _brandNib.withOpacity(0.18),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
      overlay.insert(_saveHudEntry!);
    } else {
      _saveHudEntry!.markNeedsBuild();
    }
  }

  void _scheduleHideSaveHud([int ms = 1450]) {
    _saveHudTimer?.cancel();
    _saveHudTimer = Timer(Duration(milliseconds: ms), () {
      _saveHudEntry?.remove();
      _saveHudEntry = null;
    });
  }

  Future<T?> _runWithSavingHud<T>({
    required String savingTitle,
    String savingSubtitle = '',
    required String savedTitle,
    String savedSubtitle = '',
    required Future<T> Function() action,
  }) async {
    _saveHudTimer?.cancel();
    _showSaveHud(phase: 'saving', title: savingTitle, subtitle: savingSubtitle);
    try {
      final results = await Future.wait<dynamic>([
        action(),
        Future.delayed(const Duration(milliseconds: 380)),
      ]);
      final res = results[0] as T;
      if (mounted) {
        _showSaveHud(
            phase: 'saved', title: savedTitle, subtitle: savedSubtitle);
        _scheduleHideSaveHud(1450);
      }
      return res;
    } catch (e) {
      if (mounted) {
        // API errors carry a user-safe message — show that, not the
        // `QalamixApiException(401): ...` wrapper.
        final message = e is QalamixApiException ? e.message : e.toString();
        _showSaveHud(
          phase: 'error',
          title: 'Save Failed',
          subtitle: message,
        );
        _scheduleHideSaveHud(2200);
      }
      return null;
    }
  }

  /// Loads the saved export defaults (Settings screen) from the same
  /// flag-file mechanism as the theme flags. Defaults: PNG, quality 85.
  Future<void> _loadExportDefaults() async {
    final raw = await QalamixFlagStore.read('qalamix_export_defaults.txt');
    if (raw == null || raw.isEmpty) return;
    final parts = raw.split('|');
    if (parts.length != 2) return;
    final quality = int.tryParse(parts[1]);
    if (!mounted) return;
    setState(() {
      _exportFormat = parts[0] == 'jpg' ? 'jpg' : 'png';
      if (quality != null) _exportJpgQuality = quality.clamp(10, 100);
    });
  }

  /// First-launch onboarding pick (mockup screen ㉔): opens the matching
  /// flow. Skipped → nothing.
  void _handleOnboardingPick(OnboardingPick pick) {
    switch (pick) {
      case OnboardingPick.photoEdit:
        unawaited(_openPhotoWithAiTool(removeBackground: false));
        break;
      case OnboardingPick.eidPost:
        unawaited(_useTemplate('eid-post'));
        break;
      case OnboardingPick.whatsappStatus:
        unawaited(_createBlankProject(1080, 1920, 'WhatsApp Status'));
        break;
      case OnboardingPick.birthdayCard:
        unawaited(_useTemplate('birthday-card'));
        break;
      case OnboardingPick.blankCanvas:
        _createNewProject();
        break;
      case OnboardingPick.skipped:
        break;
    }
  }

  void _showQuickTourSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: _mutedColor.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: _isDark ? const Color(0xFF16191E) : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _borderColor),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.asset(
                        _isDark
                            ? 'assets/images/qalamix_logo_dark.png'
                            : 'assets/images/qalamix_logo.jpg',
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                        isAntiAlias: true,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Qalamix — Quick Guide',
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: _textColor)),
                          Text(
                              'Urdu Nastaliq & Business Design Suite (Offline)',
                              style:
                                  TextStyle(fontSize: 12, color: _subColor)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // Phase E (plan H4): the generic Docs Tools tour tile is
                // gone — Docs has one entry, More nav, only. Sign & Seal
                // and Quick Fill keep their own tiles below: they are
                // distinct tools, not the Docs hub.
                _tourTile(
                  Icons.verified_rounded,
                  'Official Stamps & Signatures',
                  'Create Round, Oval, or Box rubber stamps in Docs Tools › Sign & Seal and add them to the canvas in 1 tap.',
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _inStudio = false;
                      _navIndex = 4;
                      _docsTool = 'sign';
                      _sigMode = 3;
                    });
                  },
                ),
                _tourTile(
                  Icons.font_download_outlined,
                  'Fonts Library & Download (.TTF)',
                  'Browse, preview, install, or download Urdu, Arabic & English fonts or import local .TTF/.OTF files.',
                  onTap: () {
                    Navigator.pop(ctx);
                    _openFontsLibrarySheet();
                  },
                ),
                _tourTile(
                  Icons.touch_app_rounded,
                  'Canvas Handle Controls',
                  'Black Corners = Size Scale · Blue Top = Rotate · Green Corner = Text Box Wrap Width.',
                  onTap: () {
                    Navigator.pop(ctx);
                    _enterStudio();
                  },
                ),
                _tourTile(
                  Icons.edit_note_rounded,
                  'Quick Fill',
                  'Swap customer names or photos in seconds — tap Fill on a template or project. Layout and coordinates stay the same.',
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _inStudio = false;
                      _navIndex = 4;
                      _docsTool = 'fill';
                    });
                  },
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _inkPrimary,
                      foregroundColor: _onInkPrimary,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Start Designing',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tourTile(IconData icon, String title, String subtitle,
      {required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: _inputBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _borderColor),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: _brandNibInk, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _textColor)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(
                          fontSize: 12, color: _subColor, height: 1.35)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  DesignProject _buildDefaultProject() => DesignProject(
        id: 'proj_default_${DateTime.now().millisecondsSinceEpoch}',
        name: 'Qalamix Design Studio',
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        pages: [
          DocumentPage(
            id: 'page_1',
            title: 'Page 1',
            width: 900,
            height: 1200,
            backgroundColor: const Color(0xFFFAF9F6),
            layers: [
              DesignLayer(
                id: 't1',
                name: 'Urdu Headline',
                type: LayerType.text,
                x: 80,
                y: 180,
                width: 740,
                height: 220,
                text: 'ہر لفظ ایک تصویر ہے',
                isRtl: true,
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 48,
                lineHeight: 2.3,
                textColor: const Color(0xFF0F172A),
              ),
              DesignLayer(
                id: 't2',
                name: 'English Subtitle',
                type: LayerType.text,
                x: 80,
                y: 430,
                width: 740,
                height: 120,
                text: 'QALAMIX — OFFLINE DESIGN & DOCS',
                isRtl: false,
                fontFamily: 'PlusJakartaSans',
                fontSize: 24,
                lineHeight: 1.4,
                textColor: const Color(0xFFB45309),
              ),
            ],
          ),
        ],
      );

  Future<String> _persistPickedImageOffline(String sourcePath) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
      if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
      final ext =
          p.extension(sourcePath).isEmpty ? '.jpg' : p.extension(sourcePath);
      final destPath = p.join(
          imgDir.path, 'img_${DateTime.now().microsecondsSinceEpoch}$ext');
      await File(sourcePath).copy(destPath);
      return destPath;
    } catch (_) {
      return sourcePath;
    }
  }

  Future<void> _rehydrateProjectFilters(DesignProject proj) async {
    bool changed = false;
    for (final pg in proj.pages) {
      for (final l in pg.layers) {
        if (l.type == LayerType.image &&
            l.localImagePath != null &&
            File(l.localImagePath!).existsSync()) {
          if (l.filters.removeWhite > 0 &&
              l.processedWhiteRemovedBytes == null) {
            final bytes = await removeWhiteBackgroundOffline(
                l.localImagePath!, l.filters.removeWhite);
            if (bytes != null) {
              l.processedWhiteRemovedBytes = bytes;
              changed = true;
            }
          }
          if (l.filters.guilloche && l.processedGuillocheBytes == null) {
            final gBytes = await applyGuillocheBlendOffline(GuillocheRequest(
              filePath: l.localImagePath!,
              contrastPct: l.filters.guillocheContrast,
              bendPx: l.filters.guillocheBend,
              opacityPct: l.filters.guillocheOpacity,
              pattern: l.filters.guillochePattern,
              removeWhiteTolerance: l.filters.removeWhite,
            ));
            if (gBytes != null) {
              l.processedGuillocheBytes = gBytes;
              changed = true;
            }
          }
        }
      }
    }
    if (changed && mounted) setState(() {});
  }

  Future<void> _loadSavedProjects() async {
    try {
      var list = await LocalProjectStore.instance.loadAllProjects();
      if (!mounted) return;
      if (list.isEmpty) {
        final fallback = _buildDefaultProject();
        await LocalProjectStore.instance.saveProject(fallback);
        list = [fallback];
      }
      await _loadCachedThumbnailsFromDisk(list);
      if (!mounted) return;
      setState(() {
        _projects = list;
        // Phase E: the Home grid can render now — stop the skeleton.
        _projectsLoading = false;
        final curIdx = list.indexWhere((p) => p.id == _project.id);
        _project = curIdx >= 0 ? list[curIdx] : list.first;
        _pageIndex = 0;
      });
      await _rehydrateProjectFilters(_project);
      unawaited(_ensureProjectThumbnails(list));
    } catch (_) {
      // Phase E: even on failure the skeleton must not spin forever —
      // Home falls back to its empty state.
      if (mounted) setState(() => _projectsLoading = false);
    }
  }

  Future<void> _loadCachedThumbnailsFromDisk(List<DesignProject> list) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final thumbDir = Directory(p.join(docsDir.path, 'qalamix_thumbs'));
      if (!thumbDir.existsSync()) return;
      for (final proj in list) {
        final stampFile = File(p.join(thumbDir.path, '${proj.id}.stamp'));
        final imgFile = File(p.join(thumbDir.path, '${proj.id}.png'));
        if (imgFile.existsSync() && stampFile.existsSync()) {
          final stamp = int.tryParse(stampFile.readAsStringSync().trim()) ?? -1;
          if (stamp == proj.updatedAt) {
            final bytes = await imgFile.readAsBytes();
            if (bytes.isNotEmpty) {
              _cacheProjectThumb(proj.id, bytes, stamp);
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _ensureProjectThumbnails(List<DesignProject> list) async {
    for (final proj in list) {
      if (!mounted) return;
      final cachedStamp = _projectThumbStamp[proj.id];
      if (_projectThumbCache.containsKey(proj.id) &&
          cachedStamp == proj.updatedAt) {
        continue;
      }
      await _generateAndCacheProjectThumb(proj);
    }
  }

  Future<void> _generateAndCacheProjectThumb(DesignProject proj) async {
    if (proj.pages.isEmpty || _projectThumbGenerating.contains(proj.id)) return;
    _projectThumbGenerating.add(proj.id);
    try {
      final bytes =
          await renderPageThumbnailBytes(proj.pages.first, maxSide: 180);
      if (bytes == null || bytes.isEmpty) return;
      final docsDir = await getApplicationDocumentsDirectory();
      final thumbDir = Directory(p.join(docsDir.path, 'qalamix_thumbs'));
      if (!thumbDir.existsSync()) thumbDir.createSync(recursive: true);
      await File(p.join(thumbDir.path, '${proj.id}.png')).writeAsBytes(bytes);
      await File(p.join(thumbDir.path, '${proj.id}.stamp'))
          .writeAsString('${proj.updatedAt}');
      if (!mounted) return;
      setState(() {
        _cacheProjectThumb(proj.id, bytes, proj.updatedAt);
      });
    } catch (_) {
    } finally {
      _projectThumbGenerating.remove(proj.id);
    }
  }

  Future<void> _deleteCachedProjectThumb(String projId) async {
    _projectThumbCache.remove(projId);
    _projectThumbStamp.remove(projId);
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final thumbDir = Directory(p.join(docsDir.path, 'qalamix_thumbs'));
      final imgFile = File(p.join(thumbDir.path, '$projId.png'));
      final stampFile = File(p.join(thumbDir.path, '$projId.stamp'));
      if (imgFile.existsSync()) await imgFile.delete();
      if (stampFile.existsSync()) await stampFile.delete();
    } catch (_) {}
  }

  void _scheduleAutosave(
      {Duration delay = const Duration(milliseconds: 1200)}) {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(delay, () {
      if (!mounted) return;
      unawaited(_saveCurrentProject(showToast: false));
    });
  }

  /// L1: a slider tick on a canvas-affecting control. Mutates the layer
  /// (or filter) and repaints ONLY the canvas — via
  /// [_canvasRepaintTick], which the artboard painter listens to — with
  /// no setState, so none of the five tabs rebuilds. The slider row
  /// itself updates through its own notifier (see _SliderRow).
  /// [previewQuality] is set on the first tick of a drag and cleared by
  /// [_endLiveLayerChange] so the painter renders at preview quality
  /// while the slider moves.
  void _liveLayerChange(void Function() mutate) {
    _canvasPreviewQuality.value = true;
    mutate();
    _canvasRepaintTick.value++;
  }

  /// L1/L2: end of a slider drag. Full-quality paint comes back (the
  /// next canvas paint uses the pre-composed Picture), the panel
  /// refreshes once, and the autosave is scheduled.
  void _endLiveLayerChange() {
    _canvasPreviewQuality.value = false;
    setState(() {});
    _scheduleAutosave();
  }

  void _scheduleSignSealAutosave({
    Duration delay = const Duration(milliseconds: 1200),
  }) {
    _signSealAutosaveTimer?.cancel();
    _signSealAutosaveTimer = Timer(delay, () {
      if (!mounted) return;
      unawaited(_saveSignSealDraft());
    });
  }

  Future<void> _saveSignSealDraft() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, 'qalamix_sign_seal_draft.json'));
      final payload = jsonEncode({
        'sigText': _sigTextController.text,
        'sigMode': _sigMode,
        'sigFontFamily': _sigFontFamily,
        'sigInkColor': _sigInkColor.value,
        'sigFontSize': _sigFontSize,
        'sigLetterSpacing': _sigLetterSpacing,
        'sigSlanted': _sigSlanted,
        'sigBold': _sigBold,
        'sigTransparentBg': _sigTransparentBg,
        'sigPenWidth': _sigPenWidth,
        'sigPenType': _sigPenType,
        'sigAutoSmooth': _sigAutoSmooth,
        'stampShape': _stampShape,
        'stampOrg': _stampOrgCtrl.text,
        'stampStatus': _stampStatusCtrl.text,
        'stampSub': _stampSubCtrl.text,
        'stampInkColor': _stampInkColor.value,
        'stampShowDate': _stampShowDate,
        'stampTransparentBg': _stampTransparentBg,
      });
      await file.writeAsString(payload);
    } catch (_) {}
  }

  Future<void> _loadSignSealDraft() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final file = File(p.join(docsDir.path, 'qalamix_sign_seal_draft.json'));
      if (!file.existsSync()) return;
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _sigTextController.text = (map['sigText'] ?? '').toString();
        _sigMode = (map['sigMode'] ?? _sigMode) as int;
        _sigFontFamily = (map['sigFontFamily'] ?? _sigFontFamily).toString();
        if (map['sigInkColor'] != null) {
          _sigInkColor = Color((map['sigInkColor'] as num).toInt());
        }
        _sigFontSize = (map['sigFontSize'] ?? _sigFontSize).toDouble();
        _sigLetterSpacing =
            (map['sigLetterSpacing'] ?? _sigLetterSpacing).toDouble();
        _sigSlanted = (map['sigSlanted'] ?? _sigSlanted) as bool;
        _sigBold = (map['sigBold'] ?? _sigBold) as bool;
        _sigTransparentBg =
            (map['sigTransparentBg'] ?? _sigTransparentBg) as bool;
        _sigPenWidth = (map['sigPenWidth'] ?? _sigPenWidth).toDouble();
        _sigPenType = (map['sigPenType'] ?? _sigPenType).toString();
        _sigAutoSmooth = (map['sigAutoSmooth'] ?? _sigAutoSmooth) as bool;
        _stampShape = (map['stampShape'] ?? _stampShape).toString();
        _stampOrgCtrl.text = (map['stampOrg'] ?? '').toString();
        _stampStatusCtrl.text = (map['stampStatus'] ?? '').toString();
        _stampSubCtrl.text = (map['stampSub'] ?? '').toString();
        if (map['stampInkColor'] != null) {
          _stampInkColor = Color((map['stampInkColor'] as num).toInt());
        }
        _stampShowDate = (map['stampShowDate'] ?? _stampShowDate) as bool;
        _stampTransparentBg =
            (map['stampTransparentBg'] ?? _stampTransparentBg) as bool;
      });
    } catch (_) {}
  }

  /// Short relative day for project meta ("Today", "Yesterday",
  /// "25 Nov").
  String _relativeDay(int ms) {
    if (ms <= 0) return 'Recently';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  Future<void> _confirmDeleteProject(DesignProject proj) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Delete Project?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Delete "${proj.name}" permanently from this device? This cannot be undone.',
          style: TextStyle(fontSize: 13.5, color: _subColor, height: 1.4),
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
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final deletingCurrent = proj.id == _project.id;
    await LocalProjectStore.instance.deleteProject(proj.id);
    await _deleteCachedProjectThumb(proj.id);
    await _loadSavedProjects();
    if (deletingCurrent && mounted) {
      setState(() {
        _selectedLayerId = null;
        _clearUndoHistory();
      });
    }
  }

  Future<void> _rotateSelectedImage90(DesignLayer layer) async {
    final srcPath = layer.localImagePath;
    if (srcPath == null || !File(srcPath).existsSync()) return;
    await _runWithSavingHud(
      savingTitle: 'Rotating 90°...',
      savingSubtitle: layer.name,
      savedTitle: 'Image Rotated',
      savedSubtitle: layer.name,
      action: () async {
        final rawBytes = await File(srcPath).readAsBytes();
        final out = await compute(_rotateImage90Isolate, (
          rawBytes,
          p.extension(srcPath).toLowerCase(),
        ));
        if (out == null) return;
        final docsDir = await getApplicationDocumentsDirectory();
        final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
        if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
        final outPath = p.join(
          imgDir.path,
          'rot90_${DateTime.now().microsecondsSinceEpoch}${out.$2}',
        );
        await File(outPath).writeAsBytes(out.$1);
        if (!mounted) return;
        final hadEnhance = layer.enhancedPath != null;
        final hadBgRemoval = layer.backgroundRemovedPath != null;
        _pushUndoSnapshot();
        final cx = layer.x + layer.width / 2.0;
        final cy = layer.y + layer.height / 2.0;
        final nextW = layer.height;
        final nextH = layer.width;
        setState(() {
          layer.localImagePath = outPath;
          layer.processedWhiteRemovedBytes = null;
          layer.processedGuillocheBytes = null;
          layer.backgroundRemovedPath = null;
          layer.enhancedPath = null;
          if (layer.isCanvasBackground) {
            _page.width = nextW;
            _page.height = nextH;
            layer.x = 0;
            layer.y = 0;
            layer.width = nextW;
            layer.height = nextH;
          } else {
            layer.width = nextW;
            layer.height = nextH;
            layer.x = cx - nextW / 2.0;
            layer.y = cy - nextH / 2.0;
            _clampLayerInPage(layer);
          }
        });
        if (layer.filters.removeWhite > 0) {
          await _applyWhiteRemoval(layer, layer.filters.removeWhite);
        }
        if (layer.filters.guilloche) {
          await _applyGuillocheBlend(layer);
        }
        // Same image, new pixels: re-derive the AI outputs from the
        // rotated source (enhance first — background removal segments the
        // enhanced image when one exists).
        if (hadEnhance) {
          await _applyEnhance(layer, silent: true);
        }
        if (hadBgRemoval) {
          await _applyBackgroundRemoval(layer, silent: true);
        }
        await _saveCurrentProject(showToast: false);
      },
    );
  }

  Future<void> _cropSelectedImage(DesignLayer layer) async {
    final srcPath = layer.localImagePath;
    if (srcPath == null || !File(srcPath).existsSync()) return;
    final res = await showImageCropSheet(context, imagePath: srcPath);
    if (res == null || !mounted) return;
    final hadEnhance = layer.enhancedPath != null;
    final hadBgRemoval = layer.backgroundRemovedPath != null;
    _pushUndoSnapshot();
    final cx = layer.x + layer.width / 2.0;
    final cy = layer.y + layer.height / 2.0;
    final newRatio = res.width / math.max(1.0, res.height.toDouble());
    setState(() {
      layer.localImagePath = res.filePath;
      layer.processedWhiteRemovedBytes = null;
      layer.processedGuillocheBytes = null;
      layer.backgroundRemovedPath = null;
      layer.enhancedPath = null;
      if (layer.isCanvasBackground) {
        final nextW = res.width.toDouble();
        final nextH = res.height.toDouble();
        _page.width = nextW;
        _page.height = nextH;
        layer.x = 0;
        layer.y = 0;
        layer.width = nextW;
        layer.height = nextH;
      } else {
        final nextW = layer.width;
        final nextH =
            (nextW / math.max(0.05, newRatio)).clamp(20.0, _page.height * 2.5);
        layer.width = nextW;
        layer.height = nextH;
        layer.x = cx - nextW / 2.0;
        layer.y = cy - nextH / 2.0;
        _clampLayerInPage(layer);
      }
    });
    if (layer.filters.removeWhite > 0) {
      await _applyWhiteRemoval(layer, layer.filters.removeWhite);
    }
    if (layer.filters.guilloche) {
      await _applyGuillocheBlend(layer);
    }
    // Same image, new pixels: re-derive the AI outputs from the cropped
    // source (enhance first — background removal segments the enhanced
    // image when one exists).
    if (hadEnhance) {
      await _applyEnhance(layer, silent: true);
    }
    if (hadBgRemoval) {
      await _applyBackgroundRemoval(layer, silent: true);
    }
    await _saveCurrentProject(showToast: false);
  }

  /// The AI Chat tool registry for the open chat session (set in
  /// [_openAiChat]). The chat tools read the current turn id off it
  /// (F9) so chat-driven image calls ride on the chat turn.
  AiToolRegistry? _aiToolRegistry;

  DocumentPage get _page =>
      _project.pages[_pageIndex.clamp(0, _project.pages.length - 1)];

  DesignLayer? get _activeLayer {
    for (final l in _page.layers) {
      if (l.id == _selectedLayerId) return l;
    }
    return null;
  }

  void _selectLayer(String? id) {
    setState(() {
      _selectedLayerId = id;
      if (id != null) {
        // Option A: selecting a layer does NOT open the sheet — the
        // sheet stays at peek and a floating pill offers Edit /
        // Duplicate / Lock / Delete. Remember which panel fits the
        // layer so opening the sheet (rail tap / drag / pill Edit)
        // shows the right content.
        _panelKind = _panelKindForLayer(_activeLayer);
      } else {
        _sheetExpanded = false;
        _sheetTall = false;
        _panelKind = null;
      }
      final l = _activeLayer;
      if (l != null && l.type == LayerType.text) {
        _textController.text = l.text;
        // New Text panel: always start with only the Text section open.
        _openTextSections
          ..clear()
          ..add(0);
      }
    });
  }

  /// Pushes a canvas undo snapshot and records the matching edit-stack
  /// step (same order, same cap) so Versions can reopen any step.
  /// [label] is the human-readable step name; defaults to 'Edit'.
  void _pushUndoSnapshot({String? label}) {
    _undoStack.add((_pageIndex, _project.encode()));
    if (_undoStack.length > 25) _undoStack.removeAt(0);
    _redoStack.clear();
    _redoSteps.clear();
    _editSteps.add(EditStep(
      id: 'es_${DateTime.now().microsecondsSinceEpoch}',
      name: label ?? 'Edit',
      createdAt: DateTime.now(),
    ));
    if (_editSteps.length > 25) _editSteps.removeAt(0);
  }

  /// Clears undo/redo history AND the session edit stack together, so
  /// the two never drift apart. Use wherever a new project is loaded.
  void _clearUndoHistory() {
    _undoStack.clear();
    _redoStack.clear();
    _editSteps.clear();
    _redoSteps.clear();
  }

  void _restoreEncodedSnapshot((int, String) snap) {
    final cache = <String, Uint8List>{};
    final gCache = <String, Uint8List>{};
    for (final pg in _project.pages) {
      for (final l in pg.layers) {
        if (l.processedWhiteRemovedBytes != null) {
          cache['${l.id}_${l.filters.removeWhite.round()}'] =
              l.processedWhiteRemovedBytes!;
        }
        if (l.processedGuillocheBytes != null && l.filters.guilloche) {
          final gKey =
              '${l.id}_${l.filters.guillochePattern}_${l.filters.guillocheContrast.round()}_${l.filters.guillocheBend.toStringAsFixed(1)}_${l.filters.guillocheOpacity.round()}_${l.filters.removeWhite.round()}';
          gCache[gKey] = l.processedGuillocheBytes!;
        }
      }
    }
    final restored = DesignProject.decode(snap.$2);
    for (final pg in restored.pages) {
      for (final l in pg.layers) {
        final key = '${l.id}_${l.filters.removeWhite.round()}';
        if (cache.containsKey(key)) {
          l.processedWhiteRemovedBytes = cache[key];
        }
        if (l.filters.guilloche) {
          final gKey =
              '${l.id}_${l.filters.guillochePattern}_${l.filters.guillocheContrast.round()}_${l.filters.guillocheBend.toStringAsFixed(1)}_${l.filters.guillocheOpacity.round()}_${l.filters.removeWhite.round()}';
          if (gCache.containsKey(gKey)) {
            l.processedGuillocheBytes = gCache[gKey];
          }
        }
      }
    }
    setState(() {
      _project = restored;
      _pageIndex = restored.pages.isEmpty
          ? 0
          : snap.$1.clamp(0, restored.pages.length - 1);
      final stillExists = _page.layers.any((l) => l.id == _selectedLayerId);
      if (!stillExists) _selectedLayerId = null;
      final cur = _activeLayer;
      if (cur != null && cur.type == LayerType.text) {
        _textController.text = cur.text;
      }
    });
    _saveCurrentProject(showToast: false);
    _rehydrateProjectFilters(restored);
  }

  void _undoCanvas() {
    if (_undoStack.isEmpty) return;
    _redoStack.add((_pageIndex, _project.encode()));
    if (_editSteps.isNotEmpty) _redoSteps.add(_editSteps.removeLast());
    final prev = _undoStack.removeLast();
    _restoreEncodedSnapshot(prev);
  }

  void _redoCanvas() {
    if (_redoStack.isEmpty) return;
    _undoStack.add((_pageIndex, _project.encode()));
    if (_redoSteps.isNotEmpty) _editSteps.add(_redoSteps.removeLast());
    final next = _redoStack.removeLast();
    _restoreEncodedSnapshot(next);
  }

  void _enterStudio({bool snapshotCurrent = true}) {
    setState(() {
      if (snapshotCurrent) {
        _studioEntrySnapshot = (_pageIndex, _project.encode());
      }
      _inStudio = true;
      // Option A: entering the studio does NOT auto-open the sheet —
      // the sheet stays at peek (handle + rail) so the user sees the
      // canvas first. Remember which panel fits the selected layer.
      _panelKind ??= _panelKindForLayer(_activeLayer);
      _sheetTall = false;
      if (_activeLayer?.type == LayerType.text) {
        _textController.text = _activeLayer!.text;
      }
    });
  }

  Future<void> _confirmExitStudio() async {
    if (!_inStudio) return;
    final hasEntrySnap = _studioEntrySnapshot != null;
    final hasChanges =
        hasEntrySnap && _studioEntrySnapshot!.$2 != _project.encode();
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Exit Studio?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: Text(
          hasChanges
              ? 'Do you want to save your changes to "${_project.name}" before exiting Studio?'
              : 'Do you want to save "${_project.name}" before returning to Projects?',
          style: TextStyle(fontSize: 13.5, color: _subColor, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            style:
                TextButton.styleFrom(foregroundColor: const Color(0xFFEF4444)),
            child: const Text("Don't Save",
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _inkPrimary,
              foregroundColor: _onInkPrimary,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('Save & Exit',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'cancel') return;
    if (choice == 'discard') {
      _autosaveTimer?.cancel();
      final snap = _studioEntrySnapshot;
      if (snap != null) {
        _restoreEncodedSnapshot(snap);
      }
      if (mounted) {
        setState(() {
          _inStudio = false;
          _navIndex = 0;
          _studioEntrySnapshot = null;
          _sheetExpanded = false;
          _sheetTall = false;
          _panelKind = null;
        });
      }
      return;
    }
    if (choice == 'save') {
      _autosaveTimer?.cancel();
      await _saveCurrentProject(showToast: true);
      if (mounted) {
        setState(() {
          _inStudio = false;
          _navIndex = 0;
          _studioEntrySnapshot = null;
          _sheetExpanded = false;
          _sheetTall = false;
          _panelKind = null;
        });
      }
    }
  }

  // Grade 1: the theme pill used to live in the hub AppBar. It now
  // lives in More > App > Theme (see QalamixDocsToolsScreen); the
  // true-black switch moved there with it.

  Future<void> _renameProjectDialog(DesignProject proj) async {
    final ctrl = TextEditingController(text: proj.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Rename Project',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Project Title'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: _inkPrimary, foregroundColor: _onInkPrimary),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nextName != null && nextName.isNotEmpty) {
      setState(() => proj.name = nextName);
      await LocalProjectStore.instance.saveProject(proj);
      final list = await LocalProjectStore.instance.loadAllProjects();
      if (mounted) setState(() => _projects = list);
    }
  }

  Future<void> _saveCurrentProject({bool showToast = true}) async {
    _autosaveTimer?.cancel();
    Future<void> persist() async {
      _project.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await LocalProjectStore.instance.saveProject(_project);
      final list = await LocalProjectStore.instance.loadAllProjects();
      if (!mounted) return;
      setState(() {
        _projects = list;
        _lastSavedAt = DateTime.now();
      });
      unawaited(_generateAndCacheProjectThumb(_project));
    }

    if (showToast) {
      await _runWithSavingHud(
        savingTitle: 'Saving Project...',
        savingSubtitle: _project.name,
        savedTitle: 'Project Saved',
        savedSubtitle: 'Stored offline on device',
        action: persist,
      );
    } else {
      await persist();
    }
  }

  Future<void> _renameLayerDialog(DesignLayer layer) async {
    final ctrl = TextEditingController(text: layer.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Rename Layer',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Layer Name (e.g. Name, Photo, Signature)',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: _inkPrimary, foregroundColor: _onInkPrimary),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nextName != null && nextName.isNotEmpty) {
      setState(() => layer.name = nextName);
      await _runWithSavingHud(
        savingTitle: 'Saving Layer...',
        savedTitle: 'Layer Saved',
        savedSubtitle: nextName,
        action: () => _saveCurrentProject(showToast: false),
      );
    }
  }

  Future<void> _applyFontToAllTextLayers(
    String fontFamily,
    int fontWeight,
    double lineHeight,
  ) async {
    int count = 0;
    setState(() {
      for (final l in _page.layers) {
        if (l.type == LayerType.text) {
          l.fontFamily = fontFamily;
          l.fontWeight = fontWeight;
          l.lineHeight = lineHeight;
          count++;
        }
      }
    });
    await _runWithSavingHud(
      savingTitle: 'Applying Font...',
      savedTitle: 'Font Saved',
      savedSubtitle: 'Updated $count text layer(s)',
      action: () => _saveCurrentProject(showToast: false),
    );
  }

  Future<void> _replaceLayerImageKeepingConfig(DesignLayer layer) async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 85,
    );
    if (picked == null) return;
    await _runWithSavingHud(
      savingTitle: 'Updating Image...',
      savingSubtitle: layer.name,
      savedTitle: 'Layer Saved',
      savedSubtitle: 'Replaced "${layer.name}"',
      action: () async {
        final permanentPath = await _persistPickedImageOffline(picked.path);
        if (!mounted) return;
        setState(() {
          layer.localImagePath = permanentPath;
          layer.processedWhiteRemovedBytes = null;
          layer.processedGuillocheBytes = null;
          // New image, so the previous AI outputs do not apply to it and
          // are dropped (unlike rotate/crop, which keep the same image).
          layer.backgroundRemovedPath = null;
          layer.enhancedPath = null;
        });
        if (layer.filters.removeWhite > 0) {
          await _applyWhiteRemoval(layer, layer.filters.removeWhite);
        }
        if (layer.filters.guilloche) {
          await _applyGuillocheBlend(layer);
        }
        await _saveCurrentProject(showToast: false);
      },
    );
  }

  Future<String> _saveBytesToDeviceGallery(
      Uint8List bytes, String fileName) async {
    if (Platform.isAndroid) {
      try {
        final saved =
            await _mediaChannel.invokeMethod<String>('saveImageToGallery', {
          'bytes': bytes,
          'name': fileName,
        });
        if (saved != null && saved.isNotEmpty) return saved;
      } catch (_) {}
    }
    final extDir = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final outDir = Directory(p.join(extDir.path, 'Qalamix'));
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    final outPath = p.join(outDir.path, fileName);
    await File(outPath).writeAsBytes(bytes);
    return outPath;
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

  /// Project PDF (Save / Share / Print): delegates to
  /// [buildProjectPdfBytes] (see project_pdf_export.dart) — text layers
  /// are drawn as real selectable vector text on top of a raster of
  /// the rest of the page, and a text-only page is pure vector (no
  /// raster at all). The old body rasterized every page to PNG, so
  /// text could not be selected and every page paid a full render.
  Future<Uint8List> _buildProjectPdfBytes(double scale) async {
    return buildProjectPdfBytes(_project, scale);
  }

  Future<void> _executeExport({
    required String format,
    required double scale,
    required bool transparent,
    required bool shareOnly,
    required bool asPdf,
    bool printPdf = false,
    int jpgQuality = 85,
    // Output aspect (width / height) for preset / multi-size export.
    // Null = the canvas aspect, unchanged.
    double? targetAspect,
  }) async {
    if (asPdf) {
      final safeProj = _safeExportFilePart(_project.name);
      final fileName =
          'qalamix_${safeProj}_${DateTime.now().millisecondsSinceEpoch}.pdf';
      if (printPdf) {
        await _runWithSavingHud(
          savingTitle: 'Preparing Print...',
          savingSubtitle: '${_project.pages.length} page(s)',
          savedTitle: 'Print Ready',
          savedSubtitle: 'Opening print preview',
          action: () async {
            final pdfBytes = await _buildProjectPdfBytes(scale);
            await Printing.layoutPdf(onLayout: (_) async => pdfBytes);
          },
        );
        return;
      }

      if (shareOnly) {
        await _runWithSavingHud(
          savingTitle: 'Preparing PDF...',
          savingSubtitle: '${_project.pages.length} page(s)',
          savedTitle: 'PDF Ready',
          savedSubtitle: fileName,
          action: () async {
            final pdfBytes = await _buildProjectPdfBytes(scale);
            final tmpDir = await getTemporaryDirectory();
            final tmpPath = p.join(tmpDir.path, fileName);
            await File(tmpPath).writeAsBytes(pdfBytes);
            await Share.shareXFiles([XFile(tmpPath)], text: _project.name);
          },
        );
        return;
      }

      String savedLoc = '';
      String? shareTmpPath;
      await _runWithSavingHud(
        savingTitle: 'Saving PDF...',
        savingSubtitle: '${_project.pages.length} page(s)',
        savedTitle: 'PDF Saved',
        savedSubtitle: fileName,
        action: () async {
          final pdfBytes = await _buildProjectPdfBytes(scale);
          if (Platform.isAndroid) {
            savedLoc =
                await _mediaChannel.invokeMethod<String>('savePdfToDownloads', {
                      'bytes': pdfBytes,
                      'name': fileName,
                    }) ??
                    '';
          }
          final tmpDir = await getTemporaryDirectory();
          final tmpPath = p.join(tmpDir.path, fileName);
          await File(tmpPath).writeAsBytes(pdfBytes);
          shareTmpPath = tmpPath;
          if (savedLoc.isEmpty) {
            final extDir = await getExternalStorageDirectory() ??
                await getApplicationDocumentsDirectory();
            final outDir = Directory(p.join(extDir.path, 'Qalamix'));
            if (!outDir.existsSync()) outDir.createSync(recursive: true);
            final outPath = p.join(outDir.path, fileName);
            await File(outPath).writeAsBytes(pdfBytes);
            savedLoc = outPath;
          }
        },
      );
      if (savedLoc.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('PDF saved: $savedLoc'),
            duration: const Duration(seconds: 3),
            action: shareTmpPath == null
                ? null
                : SnackBarAction(
                    label: 'Share PDF',
                    textColor: _amber,
                    onPressed: () => Share.shareXFiles([XFile(shareTmpPath!)],
                        text: _project.name),
                  ),
          ),
        );
      }
      return;
    }

    String? tmpPathForShare;
    String? savedLocation;
    await _runWithSavingHud(
      savingTitle: shareOnly
          ? 'Preparing Share...'
          : 'Saving ${format.toUpperCase()}...',
      savingSubtitle: _project.name,
      savedTitle: shareOnly ? 'Ready to Share' : 'Saved to Gallery',
      savedSubtitle: '${format.toUpperCase()} · ${scale.toStringAsFixed(0)}x',
      action: () async {
        // L4: the render is capped at 4096 px longest side; the layer
        // images decode at their drawn size and the PNG encode runs in
        // an isolate (see renderPagePngBytes).
        final pngBytes = await renderPagePngBytes(
          _page,
          pixelRatio: scale,
          forceTransparentBackground: format == 'png' && transparent,
          maxLongestSide: 4096,
        );
        if (pngBytes == null || pngBytes.isEmpty) {
          throw Exception('Canvas render failed');
        }
        // Phase 2 integration: draw the project's stored freehand strokes
        // onto the raster before writing the file (the PNG image layer
        // stays as the fallback — see draw_strokes.dart). Then reframe to
        // the requested output aspect, if any.
        var rasterBytes = pngBytes;
        final storedStrokes = _project.drawStrokes;
        if (storedStrokes != null && !storedStrokes.isEmpty) {
          final composited = await renderStrokesOntoImage(
            imageBytes: rasterBytes,
            strokes: storedStrokes.strokes,
            canvasSize: Size(
              storedStrokes.canvasWidth,
              storedStrokes.canvasHeight,
            ),
          );
          if (composited != null) rasterBytes = composited;
        }
        if (targetAspect != null) {
          // L4: the crop/encode half of the reframe runs in an isolate.
          final reframed = await compute(
            _reframePngToAspectIsolate,
            _ReframeRequest(rasterBytes, targetAspect, 0),
          );
          if (reframed != null) rasterBytes = reframed;
        }
        final Uint8List outBytes;
        if (format == 'jpg') {
          final jpg = await compute(
            _encodeJpgFromPngIsolate,
            _JpgEncodeRequest(rasterBytes, jpgQuality),
          );
          if (jpg == null || jpg.isEmpty) {
            throw Exception('JPG encoding failed');
          }
          outBytes = jpg;
        } else {
          outBytes = rasterBytes;
        }
        final ext = format == 'jpg' ? 'jpg' : 'png';
        final fileName =
            'qalamix_export_${DateTime.now().millisecondsSinceEpoch}.$ext';
        final tmpDir = await getTemporaryDirectory();
        final tmpPath = p.join(tmpDir.path, fileName);
        await File(tmpPath).writeAsBytes(outBytes);
        tmpPathForShare = tmpPath;
        if (shareOnly) {
          await Share.shareXFiles([XFile(tmpPath)], text: _project.name);
        } else {
          savedLocation = await _saveBytesToDeviceGallery(outBytes, fileName);
        }
      },
    );
    if (!shareOnly &&
        savedLocation != null &&
        tmpPathForShare != null &&
        mounted) {
      // Soft paywall trigger: only fires after the 2nd export ever —
      // and never for a premium user (their Pro is already active).
      if (!QalamixSession.instance.isPremium) {
        unawaited(PaywallTriggers.showAfterExport(
          context,
          onChoosePlan: _onChoosePlan,
        ));
      }
      final hasPhoto = _page.layers.any((l) => l.type == LayerType.image);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved to Gallery: $savedLocation'),
          duration: const Duration(seconds: 3),
          action: SnackBarAction(
            label: hasPhoto ? 'Share card' : 'Share',
            textColor: _amber,
            onPressed: () {
              if (hasPhoto) {
                _showBeforeAfterShareCard(tmpPathForShare!);
              } else {
                Share.shareXFiles([XFile(tmpPathForShare!)],
                    text: _project.name);
              }
            },
          ),
        ),
      );
    }
    if (shareOnly && tmpPathForShare != null && mounted) {
      // Same premium skip as above: no paywall nag for Pro users.
      if (!QalamixSession.instance.isPremium) {
        unawaited(PaywallTriggers.showAfterExport(
          context,
          onChoosePlan: _onChoosePlan,
        ));
      }
    }
  }

  /// Output aspect (width / height) for an [ExportPreset], or null for
  /// 'original' (keep the canvas aspect). The other presets reframe the
  /// raster with a centre-crop (see [_reframePngToAspectIsolate]).
  double? _exportPresetAspect(ExportPreset preset) {
    if (preset.id == 'original') return null;
    return preset.width / preset.height;
  }

  /// Export entry point (Phase 2 integration, wiring #5): the merged
  /// [ExportSheet] (JPG/PNG quick path, size presets, live estimate).
  /// PDF and Print stay
  /// reachable from the same sheet (footer buttons) — the old inline
  /// sheet's only PDF/Print path — and the PNG transparent-background
  /// toggle lives in the footer too.
  Future<void> _showExportOptionsSheet() async {
    // Shared with the footer toggle: the old sheet's "Transparent
    // Background" switch (PNG only). The onExport closure reads the
    // value the footer last set.
    var transparent = false;
    // L4: the sheet's own default stays 2.0 (see export_sheet.dart),
    // but a canvas over 1080 px longest side starts at 1.0 — 2x on a
    // 1080 canvas is a 2160 px export nobody asked for.
    final sheetScale = math.max(_page.width, _page.height) > 1080 ? 1.0 : 2.0;
    await ExportSheet.show(
      context,
      canvasWidth: _page.width,
      canvasHeight: _page.height,
      initialScale: sheetScale,
      onExport: (request) {
        unawaited(_executeExport(
          format: request.format,
          scale: request.scale,
          transparent: transparent,
          shareOnly: false,
          asPdf: false,
          jpgQuality: request.jpgQuality,
          targetAspect: _exportPresetAspect(request.preset),
        ));
      },
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatefulBuilder(
            builder: (ctx, setFooterState) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Transparent Background',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              subtitle: const Text('Export overlays without canvas fill',
                  style: TextStyle(fontSize: 12)),
              value: transparent,
              activeColor: _amber,
              onChanged: (v) => setFooterState(() => transparent = v),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(_executeExport(
                format: 'png',
                scale: 2.0,
                transparent: false,
                shareOnly: false,
                asPdf: true,
                jpgQuality: 85,
              ));
            },
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
            label: const Text('Export as PDF'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(_executeExport(
                format: 'png',
                scale: 2.0,
                transparent: false,
                shareOnly: false,
                asPdf: true,
                printPdf: true,
                jpgQuality: 85,
              ));
            },
            icon: const Icon(Icons.print_outlined, size: 17),
            label: const Text('Print'),
          ),
        ],
      ),
    );
  }

  /// ONE photo picker (Phase 2, M5): pick once, ask canvas-vs-overlay
  /// once, then insert. Replaces the three separate pickers (rail Image,
  /// Tab 0 Import Canvas Image, More → Canvas Photo) — the photo is
  /// picked a single time and never re-picked for the second question.
  Future<void> _addPhoto() async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 85,
    );
    if (picked == null || !mounted) return;
    final asCanvas = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Add photo',
            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
        content: const Text(
          'Use the photo as the canvas itself, or as an overlay layer on top?',
          style: TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Overlay photo'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _inkPrimary,
              foregroundColor: _onInkPrimary,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Canvas photo',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (asCanvas == null || !mounted) return;
    if (asCanvas) {
      await _insertCanvasPhoto(picked);
    } else {
      await _insertOverlayPhoto(picked);
    }
  }

  /// Inserts [picked] as the canvas photo (matches the photo size).
  Future<void> _insertCanvasPhoto(XFile picked) async {
    final permanentPath = await _persistPickedImageOffline(picked.path);
    final bytes = await File(permanentPath).readAsBytes();
    // L3: dimensions come from the encoded header only (no full-res
    // decode), and the canvas is capped at 2048 px longest side.
    final dims = await _imageDimensionsFromBytes(bytes);
    var natW = dims?.$1 ?? 1080;
    var natH = dims?.$2 ?? 1080;
    final longestSide = math.max(natW, natH);
    if (longestSide > 2048) {
      final factor = 2048 / longestSide;
      natW *= factor;
      natH *= factor;
    }

    final canvasLayer = DesignLayer(
      id: 'canvas_${DateTime.now().microsecondsSinceEpoch}',
      name: p.basenameWithoutExtension(picked.path),
      type: LayerType.image,
      x: 0,
      y: 0,
      width: natW,
      height: natH,
      locked: true,
      isCanvasBackground: true,
      localImagePath: permanentPath,
      aspectLocked: true,
      objectFit: BoxFit.cover,
    );

    _pushUndoSnapshot();
    setState(() {
      _page.width = natW;
      _page.height = natH;
      if (_page.layers.isNotEmpty &&
          _page.layers.first.type == LayerType.image &&
          (_page.layers.first.isCanvasBackground ||
              (_page.layers.first.x == 0 && _page.layers.first.y == 0))) {
        _page.layers[0] = canvasLayer;
      } else {
        _page.layers.insert(0, canvasLayer);
      }
      _selectedLayerId = null;
      _panelKind = _StudioPanel.advanced;
      _sheetExpanded = false;
      _sheetTall = false;
    });
    await _saveCurrentProject(showToast: false);
  }

  /// Inserts [picked] as an overlay photo layer (60% of page width).
  Future<void> _insertOverlayPhoto(XFile picked) async {
    final permanentPath = await _persistPickedImageOffline(picked.path);
    final bytes = await File(permanentPath).readAsBytes();
    // L3: dimensions come from the encoded header only (no full-res
    // decode); only the aspect ratio is needed here.
    final dims = await _imageDimensionsFromBytes(bytes);
    final natW = dims?.$1 ?? 600;
    final natH = dims?.$2 ?? 600;
    final ratio = natW / (natH <= 0 ? 1 : natH);
    final targetW = _page.width * 0.6;
    final targetH = targetW / ratio;

    final layer = DesignLayer(
      id: 'img_${DateTime.now().microsecondsSinceEpoch}',
      name: p.basenameWithoutExtension(picked.path),
      type: LayerType.image,
      x: (_page.width - targetW) / 2,
      y: (_page.height - targetH) / 2,
      width: targetW,
      height: targetH,
      localImagePath: permanentPath,
      aspectLocked: true,
      objectFit: BoxFit.cover,
    );

    _pushUndoSnapshot();
    setState(() {
      _page.layers.add(layer);
      _selectedLayerId = layer.id;
      _panelKind = _StudioPanel.advanced;
      _sheetExpanded = true;
      _sheetTall = false;
    });
    _scheduleAutosave();
  }

  void _addTextLayer() {
    final lightBg = _page.backgroundColor.alpha == 0 ||
        _page.backgroundColor.computeLuminance() > 0.45;
    // A style picked on a template detail screen applies to the first
    // text added afterwards: its accent colour. The heading font is
    // only applied when the layer text has no Urdu script, because
    // Latin display fonts cannot render Nastaliq text.
    final pendingStyle = _pendingStylePreset;
    _pendingStylePreset = null;
    final layer = DesignLayer(
      id: 'txt_${DateTime.now().microsecondsSinceEpoch}',
      name: 'Urdu / English Text',
      type: LayerType.text,
      x: _page.width * 0.1,
      y: _page.height * 0.25,
      width: _page.width * 0.8,
      height: 180,
      text: 'نیا متن لکھیں',
      isRtl: true,
      fontFamily: 'NotoNastaliqUrdu',
      fontSize: 44,
      lineHeight: 2.3,
      textColor: pendingStyle?.accent ??
          (lightBg ? const Color(0xFF0F172A) : const Color(0xFFFFFFFF)),
    );
    _clampLayerInPage(layer);
    _pushUndoSnapshot(label: 'Add text');
    setState(() {
      _page.layers.add(layer);
      _selectedLayerId = layer.id;
      _textController.text = layer.text;
      _panelKind = _StudioPanel.text;
      _sheetExpanded = true;
      _sheetTall = false;
    });
    _scheduleAutosave();
  }

  void _openShapePickerSheet() {
    const items = <(String, String, IconData)>[
      ('rect', 'Rectangle', Icons.crop_square_rounded),
      ('rounded', 'Rounded', Icons.rounded_corner_rounded),
      ('circle', 'Circle', Icons.circle_outlined),
      ('arrow', 'Arrow', Icons.arrow_forward_rounded),
      ('double_arrow', '2-Way Arrow', Icons.compare_arrows_rounded),
      ('line', 'Line', Icons.horizontal_rule_rounded),
      ('triangle', 'Triangle', Icons.change_history_rounded),
      ('star', 'Star', Icons.star_rounded),
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Choose a Shape',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              Text(
                'Full opacity vector shapes — customize colors & borders in Style.',
                style: TextStyle(fontSize: 12, color: _subColor),
              ),
              const SizedBox(height: 14),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 4,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.95,
                children: items.map((item) {
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      Navigator.pop(ctx);
                      _addShapeKind(item.$1);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: _chipBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _borderColor),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(item.$3,
                              size: 26,
                              color: QalamDesign.accentText(context)),
                          const SizedBox(height: 6),
                          Text(
                            item.$2,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _textColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _addShapeKind(String kind) {
    final minSide = math.min(_page.width, _page.height);
    final sq = math.max(120.0, minSide * 0.34);
    String name = 'Rectangle';
    double w = _page.width * 0.56;
    double h = 200;
    Color fill = const Color(0xFF111317);
    Color strokeCol = _amber;
    double strokeW = 2.0;
    double radius = 8.0;

    if (kind == 'rounded') {
      name = 'Rounded Box';
      radius = 32.0;
    } else if (kind == 'circle') {
      name = 'Circle';
      w = sq;
      h = sq;
      radius = 999.0;
    } else if (kind == 'arrow') {
      name = 'Arrow';
      w = _page.width * 0.45;
      h = 110.0;
      fill = _amber;
      strokeCol = const Color(0xFF111317);
      strokeW = 0.0;
      radius = 0.0;
    } else if (kind == 'double_arrow') {
      name = 'Double Arrow';
      w = _page.width * 0.52;
      h = 110.0;
      fill = _amber;
      strokeCol = const Color(0xFF111317);
      strokeW = 0.0;
      radius = 0.0;
    } else if (kind == 'line') {
      name = 'Line';
      w = _page.width * 0.65;
      h = 14.0;
      fill = _amber;
      strokeCol = Colors.transparent;
      strokeW = 0.0;
      radius = 999.0;
    } else if (kind == 'triangle') {
      name = 'Triangle';
      w = sq;
      h = sq;
      fill = _amber;
      strokeCol = const Color(0xFF111317);
      strokeW = 0.0;
      radius = 0.0;
    } else if (kind == 'star') {
      name = 'Star';
      w = sq;
      h = sq;
      fill = _amber;
      strokeCol = const Color(0xFF111317);
      strokeW = 0.0;
      radius = 0.0;
    }

    final layer = DesignLayer(
      id: 'shp_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      type: LayerType.shape,
      x: (_page.width - w) / 2,
      y: (_page.height - h) / 2,
      width: w,
      height: h,
      opacity: 1.0,
      borderRadius: radius,
      shapeKind: kind,
      textColor: fill,
      shapeStrokeColor: strokeCol,
      shapeStrokeWidth: strokeW,
    );
    _clampLayerInPage(layer);
    _pushUndoSnapshot();
    setState(() {
      _page.layers.add(layer);
      _selectedLayerId = layer.id;
      _panelKind = _panelKindForLayer(layer);
      _sheetExpanded = true;
      _sheetTall = false;
    });
    _scheduleAutosave();
  }

  void _clampLayerInPage(DesignLayer layer) {
    if (layer.isCanvasBackground) return;
    layer.width =
        layer.width.clamp(16.0, math.max(16.0, _page.width * 3.0)).toDouble();
    layer.height =
        layer.height.clamp(16.0, math.max(16.0, _page.height * 3.0)).toDouble();
    const minOverlap = 24.0;
    final minX = -(layer.width - minOverlap);
    final maxX = _page.width - minOverlap;
    final minY = -(layer.height - minOverlap);
    final maxY = _page.height - minOverlap;
    layer.x = layer.x.clamp(minX, maxX).toDouble();
    layer.y = layer.y.clamp(minY, maxY).toDouble();
  }

  void _duplicateSelectedLayer() {
    final l = _activeLayer;
    if (l == null) return;
    _pushUndoSnapshot(label: 'Duplicate layer');
    final copy =
        l.cloneWithNewId('dup_${DateTime.now().microsecondsSinceEpoch}');
    _clampLayerInPage(copy);
    setState(() {
      _page.layers.add(copy);
      _selectedLayerId = copy.id;
      _sheetExpanded = true;
      _sheetTall = false;
      if (copy.type == LayerType.text) _textController.text = copy.text;
    });
    _scheduleAutosave();
  }

  /// Round-3: explicit bring-forward / send-backward (research
  /// §8 #9 — overlapping z-order is what makes a poster look
  /// designed: florals and balloons breaking the frame edge).
  /// Drag-reorder in the Layers panel already exists; these are the
  /// one-tap equivalent for the same list. [delta] +1 moves toward
  /// the front (later in [_page.layers] = painted later = on top),
  /// −1 toward the back. The canvas background, if any, is pinned
  /// at index 0 and can never be crossed.
  void _moveLayer(DesignLayer layer, int delta) {
    if (delta == 0 || layer.isCanvasBackground) return;
    final idx = _page.layers.indexWhere((l) => l.id == layer.id);
    if (idx < 0) return;
    final minIdx =
        _page.layers.isNotEmpty && _page.layers.first.isCanvasBackground
            ? 1
            : 0;
    final target = (idx + delta).clamp(minIdx, _page.layers.length - 1);
    if (target == idx) return;
    _pushUndoSnapshot(label: delta > 0 ? 'Bring forward' : 'Send backward');
    setState(() {
      final item = _page.layers.removeAt(idx);
      _page.layers.insert(target, item);
    });
    _scheduleAutosave();
  }

  /// Confirm before deleting a layer, mirroring _confirmDeleteProject.
  Future<bool> _confirmDeleteLayer(DesignLayer l) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Delete layer?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Delete "${l.name}" permanently? This cannot be undone.',
          style: TextStyle(fontSize: 13.5, color: _subColor, height: 1.4),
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
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _deleteSelectedLayer({bool confirm = true}) async {
    final l = _activeLayer;
    if (l == null || l.isCanvasBackground) return;
    if (confirm && !await _confirmDeleteLayer(l)) return;
    _pushUndoSnapshot(label: 'Delete layer');
    setState(() {
      _page.layers.removeWhere((x) => x.id == l.id);
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
    });
    _scheduleAutosave();
  }

  Future<void> _applyWhiteRemoval(DesignLayer layer, double tolerance) async {
    if (layer.localImagePath == null) return;
    final seq = ++_whiteRemovalSeq;
    if (tolerance <= 0) {
      setState(() {
        layer.filters.removeWhite = 0;
        layer.processedWhiteRemovedBytes = null;
      });
      if (layer.filters.guilloche) {
        await _applyGuillocheBlend(layer);
      }
      return;
    }
    setState(() => layer.filters.removeWhite = tolerance);
    final pngBytes =
        await removeWhiteBackgroundOffline(layer.localImagePath!, tolerance);
    if (!mounted || seq != _whiteRemovalSeq) return;
    setState(() => layer.processedWhiteRemovedBytes = pngBytes);
    if (layer.filters.guilloche) {
      await _applyGuillocheBlend(layer);
    } else {
      await _saveCurrentProject(showToast: false);
    }
  }

  Future<void> _applyGuillocheBlend(DesignLayer layer) async {
    if (layer.localImagePath == null) return;
    final seq = ++_guillocheSeq;
    if (!layer.filters.guilloche) {
      setState(() => layer.processedGuillocheBytes = null);
      await _saveCurrentProject(showToast: false);
      return;
    }
    final pngBytes = await applyGuillocheBlendOffline(GuillocheRequest(
      filePath: layer.localImagePath!,
      contrastPct: layer.filters.guillocheContrast,
      bendPx: layer.filters.guillocheBend,
      opacityPct: layer.filters.guillocheOpacity,
      pattern: layer.filters.guillochePattern,
      removeWhiteTolerance: layer.filters.removeWhite,
    ));
    if (!mounted || seq != _guillocheSeq) return;
    setState(() => layer.processedGuillocheBytes = pngBytes);
    await _saveCurrentProject(showToast: false);
  }

  /// AI background removal (server-side AI, Dec 2026 — replaces
  /// the old on-device ML Kit selfie segmentation).
  ///
  /// Uploads the layer's current source (the enhanced image when one
  /// exists, otherwise the original) to POST
  /// /api/qalamix/ai/remove-background and persists the transparent
  /// PNG as `layer.backgroundRemovedPath`. The AI cuts out ANY
  /// subject — people, products, logos — not just people. Needs a
  /// login + network: without either the API throws
  /// [QalamixApiException] and the HUD shows its message. The undo
  /// snapshot is taken after the call succeeds but BEFORE the
  /// mutation, so Undo restores the previous path (or lack of one).
  /// When [silent] is true no HUD/SnackBar is shown: used by the
  /// rotate/crop/enhance re-apply chain, where the caller already
  /// shows a HUD. Set [takeUndoSnapshot] false when the caller
  /// already pushed a snapshot covering this mutation.
  Future<void> _applyBackgroundRemoval(
    DesignLayer layer, {
    bool silent = false,
    bool takeUndoSnapshot = true,
    String? turnId,
    bool fromChat = false,
  }) async {
    final srcPath = layer.enhancedPath ?? layer.localImagePath;
    if (srcPath == null || !File(srcPath).existsSync()) return;
    final seq = ++_bgRemovalSeq;
    if (!silent) {
      _showSaveHud(
        phase: 'saving',
        title: 'Removing Background...',
        subtitle: layer.name,
      );
    }
    Uint8List pngBytes;
    try {
      final srcBytes = await File(srcPath).readAsBytes();
      pngBytes = await QalamixApi().removeBackground(
        srcBytes,
        token: QalamixSession.instance.token,
        turnId: turnId,
        fromChat: fromChat,
      );
    } on QalamixApiException catch (e) {
      if (!silent && mounted) {
        _showSaveHud(
          phase: 'error',
          title: 'Background Removal Failed',
          subtitle: e.message,
        );
        _scheduleHideSaveHud(2200);
      }
      return;
    }
    if (!mounted || seq != _bgRemovalSeq) return;
    final docsDir = await getApplicationDocumentsDirectory();
    final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
    if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
    final outPath = p.join(
      imgDir.path,
      'bgrem_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    await File(outPath).writeAsBytes(pngBytes);
    if (!mounted || seq != _bgRemovalSeq) return;
    if (takeUndoSnapshot) _pushUndoSnapshot(label: 'Remove background');
    setState(() {
      layer.backgroundRemovedPath = outPath;
      // Hold-to-compare: the pre-removal photo is the "original".
      _compareOriginalFile = File(srcPath);
      _compareActive = true;
    });
    await _saveCurrentProject(showToast: false);
    if (!silent && mounted) {
      _showSaveHud(
        phase: 'saved',
        title: 'Background Removed',
        subtitle: layer.name,
      );
      _scheduleHideSaveHud(1450);
    }
  }

  /// One-tap Enhance (server-side AI, Dec 2026 — replaces the
  /// old local `image`-package pipeline).
  ///
  /// Uploads the layer's original to POST /api/qalamix/ai/enhance
  /// and persists the enhanced PNG as `layer.enhancedPath`. Needs a
  /// login + network: without either the API throws
  /// [QalamixApiException] (shown by the saving HUD in the loud path,
  /// swallowed in the silent path). If background removal was already
  /// applied, it is re-run on the enhanced image so the two compose
  /// (enhanced -> background-removed). When [silent] is true no HUD
  /// is shown: used by the rotate/crop re-apply chain, where the
  /// caller already shows a HUD.
  Future<void> _applyEnhance(
    DesignLayer layer, {
    bool silent = false,
    String? turnId,
    bool fromChat = false,
  }) async {
    final srcPath = layer.localImagePath;
    if (srcPath == null || !File(srcPath).existsSync()) return;
    final seq = ++_enhanceSeq;
    Future<void> doEnhance() async {
      final srcBytes = await File(srcPath).readAsBytes();
      final pngBytes = await QalamixApi().enhanceImage(
        srcBytes,
        token: QalamixSession.instance.token,
        turnId: turnId,
        fromChat: fromChat,
      );
      if (!mounted || seq != _enhanceSeq) return;
      final docsDir = await getApplicationDocumentsDirectory();
      final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
      if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
      final outPath = p.join(
        imgDir.path,
        'enh_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await File(outPath).writeAsBytes(pngBytes);
      if (!mounted || seq != _enhanceSeq) return;
      final hadBgRemoval = layer.backgroundRemovedPath != null;
      _pushUndoSnapshot(label: 'Enhance');
      setState(() {
        layer.enhancedPath = outPath;
        // Hold-to-compare: the un-enhanced photo is the "original".
        _compareOriginalFile = File(srcPath);
        _compareActive = true;
      });
      await _saveCurrentProject(showToast: false);
      if (hadBgRemoval) {
        await _applyBackgroundRemoval(
          layer,
          silent: true,
          takeUndoSnapshot: false,
          turnId: turnId,
          fromChat: fromChat,
        );
      }
    }

    if (silent) {
      try {
        await doEnhance();
      } on QalamixApiException {
        // Silent re-apply chain: the caller owns the HUD; a failed
        // Enhance just leaves the previous image in place.
      }
      return;
    }
    await _runWithSavingHud(
      savingTitle: 'Enhancing...',
      savingSubtitle: layer.name,
      savedTitle: 'Enhanced',
      savedSubtitle: layer.name,
      action: doEnhance,
    );
  }

  Future<void> _openPdfForEditing() async {
    final imported = await importPdfAsProject(context, _mediaChannel);
    if (imported == null || !mounted) return;
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = imported;
      _pageIndex = 0;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _studioEntrySnapshot = (0, imported.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(imported));
  }

  @override
  Widget build(BuildContext context) {
    final stageBg = _isDark ? const Color(0xFF12141A) : const Color(0xFFE6E1D6);

    const hubTitles = ['Home', 'Projects', 'Create', 'Templates', 'Docs Tools'];
    // Subtitle for the More tab: the open Docs Tool, or the hub name.
    final hubSubtitle = _docsTool == 'sign'
        ? 'Sign & Seal'
        : _docsTool == 'docs'
            ? 'Docs & Scanner'
            : hubTitles[_navIndex.clamp(0, hubTitles.length - 1)];
    // L1 lazy tabs: a tab's subtree is built on first visit only and
    // stays mounted afterwards, so scroll/slider state survives a tab
    // switch and the first build only pays for the visible tab. The
    // current tab is always marked visited here (this covers every
    // studio entry point — there are many — with no per-site edits);
    // the set only grows and never triggers a rebuild by itself.
    if (_inStudio) _visitedTabs.add(0);
    _visitedTabs.add(_navToStack[_navIndex.clamp(0, 4)]);
    return PopScope(
      canPop: !_inStudio && _docsTool == null,
      onPopInvoked: (didPop) {
        if (!didPop && _inStudio) {
          _confirmExitStudio();
        } else if (!didPop && _docsTool != null) {
          // Back from a Docs Tool returns to the Docs Tools hub.
          setState(() => _docsTool = null);
        }
      },
      child: Stack(
        children: [
          Scaffold(
            // Grade 1: hub tabs have no global AppBar — each screen
            // renders its own mockup top bar (Home: logo + bell +
            // avatar, Projects: "My Projects" + ＋, Templates:
            // "Templates", More: "More" + avatar). The AppBar stays
            // for the Studio (mockup editor top bar) and for open Docs
            // Tool sub-views (back button only — those views have no
            // header of their own).
            appBar: _inStudio
                ? _buildStudioAppBar()
                : _docsTool != null
                    ? AppBar(
                        toolbarHeight: 56,
                        automaticallyImplyLeading: false,
                        leading: IconButton(
                          tooltip: 'Back to Docs Tools',
                          icon: const Icon(Icons.arrow_back_rounded, size: 22),
                          onPressed: () => setState(() => _docsTool = null),
                        ),
                        title: Text(
                          hubSubtitle,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                        bottom: PreferredSize(
                          preferredSize: const Size.fromHeight(1),
                          child: Container(height: 1, color: _borderColor),
                        ),
                      )
                    : null,
            body: SafeArea(
              top: !_inStudio && _docsTool == null,
              bottom: false,
              child: IndexedStack(
                // 0 = Studio, 1 = Home, 2 = Templates, 3 = Projects,
                // 4 = More (Docs Tools hub or the open Docs Tool view).
                // Nav order is Home / Projects / Create (action) /
                // Templates / More, so nav 0→1, 1→3, 3→2, 4→4.
                // Create (nav 2) is an action, not a tab, so it has no
                // stack child and never becomes selected.
                index: _inStudio ? 0 : _navToStack[_navIndex.clamp(0, 4)],
                children: [
                  _visitedTabs.contains(0)
                      ? _buildStudioView(stageBg)
                      : const SizedBox.shrink(),
                  _visitedTabs.contains(1)
                      ? _buildHomeView()
                      : const SizedBox.shrink(),
                  _visitedTabs.contains(2)
                      ? _buildTemplatesView()
                      : const SizedBox.shrink(),
                  _visitedTabs.contains(3)
                      ? _buildProjectsView()
                      : const SizedBox.shrink(),
                  _visitedTabs.contains(4)
                      ? _buildDocsToolsView()
                      : const SizedBox.shrink(),
                ],
              ),
            ),
            bottomNavigationBar: _inStudio
                ? null
                : Container(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: _borderColor)),
                    ),
                    child: NavigationBar(
                      selectedIndex: _navIndex.clamp(0, 4),
                      onDestinationSelected: (i) {
                        if (i == 2) {
                          // Centre "+" is an action, not a tab: open the
                          // Create chooser (Photo / Template / Collage /
                          // Blank / Scan) and stay on the current tab.
                          unawaited(_openCreateChooser());
                          return;
                        }
                        setState(() {
                          _navIndex = i.clamp(0, 4);
                          if (i != 4) _docsTool = null;
                        });
                      },
                      destinations: [
                        const NavigationDestination(
                            icon: Icon(Icons.home_outlined),
                            selectedIcon: Icon(Icons.home_rounded),
                            label: 'Home'),
                        const NavigationDestination(
                            icon: Icon(Icons.folder_outlined),
                            selectedIcon: Icon(Icons.folder_rounded),
                            label: 'Projects'),
                        NavigationDestination(
                            icon: _buildCreateNavButton(),
                            selectedIcon: _buildCreateNavButton(),
                            label: ''),
                        const NavigationDestination(
                            icon: Icon(Icons.dashboard_outlined),
                            selectedIcon: Icon(Icons.dashboard_rounded),
                            label: 'Templates'),
                        const NavigationDestination(
                            icon: Icon(Icons.more_horiz_rounded),
                            selectedIcon: Icon(Icons.more_horiz_rounded),
                            label: 'More'),
                      ],
                    ),
                  ),
          ),
          if (_showLaunchSplash)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: _launchSplashOpacity == 0.0,
                child: GestureDetector(
                  onTap: () => setState(() {
                    _launchSplashOpacity = 0.0;
                    _showLaunchSplash = false;
                  }),
                  child: AnimatedOpacity(
                    opacity: _launchSplashOpacity,
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    child: Material(
                      color: _isDark ? const Color(0xFF0D0F12) : Colors.white,
                      child: SafeArea(
                        child: Stack(
                          children: [
                            Center(
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(begin: 0.92, end: 1.0),
                                duration: const Duration(milliseconds: 480),
                                curve: Curves.easeOutCubic,
                                builder: (context, scale, child) =>
                                    Transform.scale(
                                  scale: scale,
                                  child: child,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Image.asset(
                                      _isDark
                                          ? 'assets/images/qalamix_logo_dark.png'
                                          : 'assets/images/qalamix_logo.jpg',
                                      width: 112,
                                      height: 112,
                                      fit: BoxFit.contain,
                                      filterQuality: FilterQuality.high,
                                      isAntiAlias: true,
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      'Qalamix',
                                      style: TextStyle(
                                        fontFamily: 'PlusJakartaSans',
                                        fontSize: 24,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                        color: _isDark
                                            ? const Color(0xFFF8FAFC)
                                            : const Color(0xFF1C1917),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Design · Docs · Scan',
                                      style: TextStyle(
                                        fontFamily: 'PlusJakartaSans',
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 0.2,
                                        color: _isDark
                                            ? const Color(0xFF94A3B8)
                                            : const Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 36,
                              child: Center(
                                child: SizedBox(
                                  width: 42,
                                  height: 3,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      backgroundColor: _isDark
                                          ? const Color(0xFF2C313C)
                                          : const Color(0xFFE7E2D8),
                                      color: const Color(0xFFF59E0B),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Mockup editor top bar: left group [back, Undo, Redo], project name
  /// in the middle (tap to rename), right group [Layers, amber Export].
  /// Save Offline moved to the More sheet (rail → More).
  /// "✓ Saved • just now" / "✓ Saved • 3 min ago" under the project name
  /// in the editor top bar. Refreshes on the next rebuild (after a save
  /// or any edit that rebuilds the studio).
  String _autosaveText() {
    final saved = _lastSavedAt;
    if (saved == null) return '✓ Autosave on';
    final mins = DateTime.now().difference(saved).inMinutes;
    if (mins < 1) return '✓ Saved • just now';
    if (mins == 1) return '✓ Saved • 1 min ago';
    return '✓ Saved • $mins min ago';
  }

  PreferredSizeWidget _buildStudioAppBar() {
    return AppBar(
      toolbarHeight: 56,
      automaticallyImplyLeading: false,
      titleSpacing: 4,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: _borderColor),
      ),
      title: Row(
        children: [
          _topBarIconButton(
            Icons.arrow_back_rounded,
            'Back to Home',
            _confirmExitStudio,
          ),
          const SizedBox(width: 4),
          _topBarIconButton(
            Icons.undo_rounded,
            'Undo',
            _undoCanvas,
            enabled: _undoStack.isNotEmpty,
          ),
          const SizedBox(width: 4),
          _topBarIconButton(
            Icons.redo_rounded,
            'Redo',
            _redoCanvas,
            enabled: _redoStack.isNotEmpty,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: InkWell(
              onTap: () => _renameProjectDialog(_project),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            _project.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(Icons.edit_outlined, size: 13, color: _mutedColor),
                      ],
                    ),
                    if (_lastSavedAt != null)
                      AutosaveLine(text: _autosaveText()),
                  ],
                ),
              ),
            ),
          ),
          // Option A: zoom lives in the top bar now (the floating
          // pill over the canvas is gone). The button shows the
          // current zoom; its menu offers zoom in / out / reset.
          // Pinch on the canvas is the primary zoom method.
          ValueListenableBuilder<double>(
            valueListenable: _canvasZoomController,
            builder: (context, zoom, _) {
              return PopupMenuButton<String>(
                tooltip: 'Zoom',
                padding: EdgeInsets.zero,
                offset: const Offset(0, 40),
                onSelected: (choice) {
                  switch (choice) {
                    case 'in':
                      _canvasZoomController.setZoom(zoom + 0.25);
                      break;
                    case 'out':
                      _canvasZoomController.setZoom(zoom - 0.25);
                      break;
                    case 'reset':
                      _canvasZoomController.reset();
                      break;
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'in', child: Text('Zoom in')),
                  PopupMenuItem(value: 'out', child: Text('Zoom out')),
                  PopupMenuItem(value: 'reset', child: Text('Reset to 100%')),
                ],
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _cardBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _isDark
                          ? const Color(0xFF292524)
                          : const Color(0xFFFDE68A),
                    ),
                  ),
                  child: Text(
                    '${(zoom * 100).round()}%',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _textColor),
                  ),
                ),
              );
            },
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 13),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: _showExportOptionsSheet,
            icon: const Icon(Icons.download_rounded, size: 17),
            label: const Text('Export',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// Mockup small button for the editor top bar: 34px visual, 48px hit
  /// area (Phase E 48px sweep — the InkWell wraps a 48px box with the
  /// visual centred inside).
  Widget _topBarIconButton(
    IconData icon,
    String tooltip,
    VoidCallback onTap, {
    bool enabled = true,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _isDark
                      ? const Color(0xFF292524)
                      : const Color(0xFFFDE68A),
                ),
              ),
              child: Icon(
                icon,
                size: 20,
                color: enabled ? _textColor : _mutedColor,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Mockup Create button: 52×52 filled amber rounded square (radius
  /// 19, white "+" icon 26px, amber shadow) with the "Create" label
  /// below in amber-dark 10px w700. The label is baked into the icon
  /// widget because NavigationBar styles all labels the same.
  Widget _buildCreateNavButton() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: const Color(0xFFF59E0B),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFF59E0B).withOpacity(0.4),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          alignment: Alignment.center,
          // An Icon is a tight box, so Alignment.center puts the plus
          // exactly in the middle. A Text('+') never is: the glyph sits
          // on the font baseline inside the line box, so it rendered
          // visibly off-centre in the square.
          child: const Icon(
            Icons.add_rounded,
            size: 26,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Create',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: _isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309),
          ),
        ),
      ],
    );
  }

  /// Phase 3 "More" sheet (rail → More), sectioned: Add · Advanced ·
  /// Manage. The old flat list’s rows all survive: Save Offline,
  /// Fonts Library, Docs, Canvas Photo (now Add Photo), Add Shape,
  /// Edit history, Settings, Quick Guide. Styles moved out — it
  /// lives one tap from the Text panel now (M10 rail-near surface).
  Future<void> _showMoreSheet() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _cardBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              Center(
                child: Container(
                  width: 48,
                  height: 5,
                  decoration: BoxDecoration(
                    color: _mutedColor.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Center(
                child: Text(
                  'More',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(height: 8),
              _moreSectionTitle('Add'),
              ListTile(
                leading: const Icon(Icons.emoji_emotions_outlined),
                title: const Text('Stickers'),
                subtitle: const Text('Stickers, calligraphy, quotes'),
                onTap: () => Navigator.pop(ctx, 'stickers'),
              ),
              ListTile(
                leading: const Icon(Icons.photo_size_select_large),
                title: const Text('Add Photo'),
                subtitle: const Text('Canvas photo or overlay photo'),
                onTap: () => Navigator.pop(ctx, 'photo'),
              ),
              ListTile(
                leading: const Icon(Icons.category_outlined),
                title: const Text('Shapes'),
                subtitle: const Text('Rectangle, circle, arrow and more'),
                onTap: () => Navigator.pop(ctx, 'shape'),
              ),
              ListTile(
                leading: const Icon(Icons.grid_view_rounded),
                title: const Text('Collage'),
                subtitle: const Text('Combine photos into one canvas'),
                onTap: () => Navigator.pop(ctx, 'collage'),
              ),
              ListTile(
                leading: const Icon(Icons.brush_outlined),
                title: const Text('Draw'),
                subtitle: const Text('Freehand strokes on the canvas'),
                onTap: () => Navigator.pop(ctx, 'draw'),
              ),
              ListTile(
                leading: const Icon(Icons.aspect_ratio_rounded),
                title: const Text('Size'),
                subtitle: const Text('Canvas size presets and background'),
                onTap: () => Navigator.pop(ctx, 'size'),
              ),
              ListTile(
                // Quick Fill (29 Nov 2026, Huzaifa): the in-Studio
                // Fill entry for when no layer is selected (the pill
                // is the other one). Opens the sheet for this page.
                leading: Icon(Icons.edit_note_rounded, color: _amber),
                title: const Text('Quick Fill'),
                subtitle: const Text('Fill names & photos on this page'),
                onTap: () => Navigator.pop(ctx, 'quickfill'),
              ),
              _moreSectionTitle('Advanced'),
              ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: const Text('Selective edits'),
                subtitle:
                    const Text('Masked edits arrive with the 3 Dec engine'),
                onTap: () => Navigator.pop(ctx, 'selective'),
              ),
              ListTile(
                leading: const Icon(Icons.settings_ethernet_rounded),
                title: const Text('Advanced tools'),
                subtitle: const Text('Exact size, blend modes, photo extras'),
                onTap: () => Navigator.pop(ctx, 'advanced'),
              ),
              _moreSectionTitle('Manage'),
              ListTile(
                leading: const Icon(Icons.save_outlined),
                title: const Text('Save Offline'),
                subtitle: const Text('Save this project on your phone'),
                onTap: () => Navigator.pop(ctx, 'save'),
              ),
              ListTile(
                leading: const Icon(Icons.font_download_outlined),
                title: const Text('Fonts Library'),
                subtitle: const Text('Browse and install fonts'),
                onTap: () => Navigator.pop(ctx, 'fonts'),
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('Docs'),
                subtitle: const Text('Sign & Seal, My Scans, Scanner'),
                onTap: () => Navigator.pop(ctx, 'docs'),
              ),
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: const Text('Edit history'),
                subtitle: const Text('Versions — reopen any step'),
                onTap: () => Navigator.pop(ctx, 'history'),
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('Settings'),
                subtitle: const Text('Theme, export defaults, margin guides'),
                onTap: () => Navigator.pop(ctx, 'settings'),
              ),
              ListTile(
                leading: const Icon(Icons.help_outline_rounded),
                title: const Text('Quick Guide & Help'),
                onTap: () => Navigator.pop(ctx, 'guide'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'save') {
      unawaited(_saveCurrentProject());
    } else if (choice == 'fonts') {
      _openFontsLibrarySheet();
    } else if (choice == 'docs') {
      // Phase 2 (H4): the ONE Docs entry — Sign & Seal / My Scans /
      // Scanner all live in the Docs hub. Save first, then leave the
      // studio for the hub.
      await _saveCurrentProject(showToast: false);
      if (!mounted) return;
      setState(() {
        _inStudio = false;
        _navIndex = 4;
        _docsTool = null;
      });
    } else if (choice == 'quickfill') {
      unawaited(_openQuickFillSheet());
    } else if (choice == 'photo') {
      await _addPhoto();
    } else if (choice == 'stickers') {
      _openAddPanelSheet();
    } else if (choice == 'shape') {
      _openShapePickerSheet();
    } else if (choice == 'collage') {
      _openCollageScreen();
    } else if (choice == 'draw') {
      _openDrawPanel();
    } else if (choice == 'size') {
      _openSizeTab();
    } else if (choice == 'selective') {
      _openSelectiveEditsSheet();
    } else if (choice == 'advanced') {
      _showPanel(_StudioPanel.advanced);
    } else if (choice == 'history') {
      _showEditStackSheet();
    } else if (choice == 'settings') {
      // Phase 2 (H7): Settings is one tap from the studio now.
      _openSettingsScreen();
    } else if (choice == 'guide') {
      _showQuickTourSheet();
    }
  }

  Widget _moreSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Text(title,
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: _subColor,
              letterSpacing: 0.6)),
    );
  }

  Widget _buildStudioView(Color stageBg) {
    final layer = _activeLayer;
    final screenH = MediaQuery.of(context).size.height;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    // Option A: three snap points. Peek (~100 dp) shows only the drag
    // handle + rail — canvas keeps ~62%. Half is 50% of the screen
    // (M3 modal cap). Full is 85% and only for long lists, reached by
    // dragging up from half. The old 52 dp "collapsed" height was a
    // bug (F0): the header it had to contain is ~138 dp, so the rail
    // painted over the canvas.
    final peekH = 100.0;
    final halfH = screenH * 0.5;
    final fullH = screenH * 0.85;
    // Full bottomInset (not half): SafeArea consumes the whole inset while
    // the height only added half of it, clipping ~17px of the header on
    // gesture-nav phones. (H1)
    final expandedH = (_sheetTall ? fullH : halfH) + bottomInset;
    // Option A typing mode: while the keyboard is open, cap the sheet
    // so the canvas keeps room and the editor (section 1, at the top
    // of the sheet content) stays visible above the keyboard. The
    // editor itself never unmounts, so focus — and the keyboard —
    // survive the resize. Styling sections wait until it closes.
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    final typingMode = keyboardOpen && _sheetExpanded;
    final sheetH = typingMode
        ? math.min(expandedH, 280.0 + bottomInset)
        : (_sheetExpanded ? expandedH : (peekH + bottomInset));

    final canvasWidget = LayerCanvas(
      page: _page,
      selectedLayerId: _selectedLayerId,
      exportBoundaryKey: _canvasExportKey,
      showSelectionHandles: !_hideOverlaysForExport,
      showGuides: _showGuides,
      hideOverlaysForExport: _hideOverlaysForExport,
      forceTransparentBackground: _exportTransparentCanvas,
      // L1/L2: slider ticks repaint the artboard through this notifier
      // (no widget rebuild); the preview notifier tells the painter a
      // slider drag is in progress (blur stack skipped).
      repaintListenable: _canvasRepaintTick,
      previewQuality: _canvasPreviewQuality,
      onSelectLayer: _selectLayer,
      onUpdateLayer: (_) {
        setState(() {});
        _scheduleAutosave();
      },
      onInteractionStart: _pushUndoSnapshot,
      zoomController: _canvasZoomController,
    );

    return Column(
      children: [
        // Pages strip (29 Nov 2026, Huzaifa): always visible — the
        // ONE place to see, switch, add and duplicate pages. The "+"
        // chip at the end adds a blank A4 page and switches to it;
        // long-press a page chip for Duplicate / Delete.
        Container(
          height: 44,
          width: double.infinity,
          decoration: BoxDecoration(
            color: _panelBg,
            border: Border(bottom: BorderSide(color: _borderColor)),
          ),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            itemCount: _project.pages.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (ctx, i) {
              if (i == _project.pages.length) {
                // "+" — add a blank A4 page.
                return InkWell(
                  onTap: _addStudioPage,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _amberTintBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _amberTintBorder),
                    ),
                    child: Icon(Icons.add, size: 16, color: _accentText),
                  ),
                );
              }
              final active = i == _pageIndex;
              return InkWell(
                onTap: () {
                  setState(() {
                    _pageIndex = i;
                    _selectedLayerId = null;
                    _panelKind = null;
                    _sheetExpanded = false;
                    _sheetTall = false;
                  });
                },
                onLongPress: () => unawaited(_showPageActionsSheet(i)),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active ? _amberTintBg : _chipBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: active ? _amberTintBorder : _borderColor,
                    ),
                  ),
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      color: active ? _accentText : _textColor,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: Container(
            color: stageBg,
            child: Stack(
              children: [
                Positioned.fill(
                  child: _compareActive && _compareOriginalFile != null
                      ? CompareOverlay(
                          edited: canvasWidget,
                          original: Image.file(
                            _compareOriginalFile!,
                            fit: BoxFit.contain,
                            cacheWidth: 1080,
                            cacheHeight: 1920,
                          ),
                          showHint: false,
                          // 29 Nov 2026 (Huzaifa): hold-to-compare lives
                          // ONLY in the Looks sheet's Hold button now —
                          // no canvas button, no canvas hint, no
                          // canvas long-press. All three disturbed the
                          // canvas while positioning layers.
                          showButton: false,
                          // Phase 2 (M2): while the Looks sheet is open,
                          // its Hold button drives the canvas compare.
                          holding: _looksSheetOpen ? _compareHolding : null,
                        )
                      : canvasWidget,
                ),
                // Option A: floating layer pill (Canva pattern) — the
                // only layer actions visible while the sheet is at
                // peek. Edit opens the sheet at half with the layer's
                // panel; the rest act directly. Hidden while the
                // sheet is open (the actions live in the sheet header
                // then) and while exporting.
                if (!_sheetExpanded &&
                    layer != null &&
                    !(layer.locked && layer.isCanvasBackground) &&
                    !_hideOverlaysForExport)
                  Positioned(
                    top: 8,
                    left: 0,
                    right: 0,
                    child: Center(child: _buildFloatingLayerPill(layer)),
                  ),
              ],
            ),
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          height: sheetH,
          decoration: BoxDecoration(
            color: _panelBg,
            border: Border(top: BorderSide(color: _borderColor)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragEnd: (details) {
                    final v = details.primaryVelocity ?? 0.0;
                    if (v < -180) {
                      setState(() {
                        if (!_sheetExpanded) {
                          _sheetExpanded = true;
                          _sheetTall = false;
                          _panelKind ??= _panelKindForLayer(_activeLayer) ??
                              _StudioPanel.size;
                        } else {
                          _sheetTall = true;
                        }
                      });
                    } else if (v > 180) {
                      setState(() {
                        if (_sheetTall) {
                          _sheetTall = false;
                        } else {
                          _sheetExpanded = false;
                        }
                      });
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
                    decoration: BoxDecoration(
                      border: _sheetExpanded
                          ? Border(bottom: BorderSide(color: _borderColor))
                          : null,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 5,
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: _mutedColor.withOpacity(0.35),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        // Phase 3: ONE row, EXACTLY 5 items — Looks /
                        // Text / BG Remove / Layers / More. Image,
                        // Sticker, Draw and Size moved into More → Add;
                        // Filter became Looks (the one preset strip +
                        // the one Enhance).
                        Row(
                          children: [
                            _railItem(
                              glyph: '\u25D0',
                              label: 'Photo Looks',
                              selected: false,
                              // Phase 2 (M1/M2): the one preset strip +
                              // the one Enhance live in the Looks sheet.
                              onTap: () => unawaited(_openLooksSheet()),
                            ),
                            _railItem(
                              glyph: '\uFF34',
                              label: 'Text',
                              selected: _panelKind == _StudioPanel.text &&
                                  _sheetExpanded,
                              onTap: _onRailText,
                            ),
                            _railItem(
                              glyph: '\u25A6',
                              label: 'BG Remove',
                              selected: false,
                              // Phase 2 (M3): the one BG entry — the
                              // remover flow + finish strip.
                              onTap: _onRailBg,
                            ),
                            _railItem(
                              glyph: '\u2B12',
                              label: 'Layers',
                              selected: _panelKind == _StudioPanel.layers &&
                                  _sheetExpanded,
                              badge: _page.layers.isEmpty
                                  ? null
                                  : '${_page.layers.length}',
                              onTap: () => _showPanel(_StudioPanel.layers),
                            ),
                            _railItem(
                              glyph: '\u2022\u2022\u2022',
                              label: 'More',
                              selected: false,
                              onTap: _showMoreSheet,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                // Option A: layer actions live in the sheet when it is
                // open (at half/full) — the fixed action bar below the
                // canvas is gone.
                if (_sheetExpanded &&
                    !typingMode &&
                    layer != null &&
                    !(layer.locked && layer.isCanvasBackground))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                    child: _buildSelectedLayerActionBar(layer),
                  ),
                if (_sheetExpanded)
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
                      // Phase E (§7.3): panel crossfade — switching
                      // Looks→Text→BG fades 200ms easeOutCubic. The
                      // KeyedSubtree per panel kind is what makes the
                      // switcher see a new child.
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeOut,
                        child: KeyedSubtree(
                          key: ValueKey(_panelKind),
                          child: _buildPanelContent(),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // Phase 3: the rail picks ONE panel content at a time (no tabs).
  // Tapping the active panel’s rail item collapses it again.
  void _showPanel(_StudioPanel kind) {
    setState(() {
      if (_panelKind == kind && _sheetExpanded) {
        // Tapping the active panel's rail item collapses to peek.
        _sheetExpanded = false;
        _sheetTall = false;
      } else {
        _panelKind = kind;
        _sheetExpanded = true;
        // Always open at half — full is only reached by dragging up.
        _sheetTall = false;
      }
    });
  }

  /// The panel content that fits a layer: Text for text layers,
  /// Advanced for anything else. A locked canvas background (a PDF
  /// page) gets no panel — it cannot be edited.
  _StudioPanel? _panelKindForLayer(DesignLayer? layer) {
    if (layer == null) return null;
    if (layer.locked && layer.isCanvasBackground) return null;
    return layer.type == LayerType.text
        ? _StudioPanel.text
        : _StudioPanel.advanced;
  }

  /// Rail "Text": edit the selected text layer, or add a new text layer
  /// when none is selected.
  void _onRailText() {
    final active = _activeLayer;
    if (active != null && active.type == LayerType.text) {
      _showPanel(_StudioPanel.text);
    } else {
      _addTextLayer();
    }
  }

  /// Rail "BG": the ONE background-removal entry (Phase 2, M3) — runs
  /// the remover + finish strip flow. With no photo on the canvas, pick
  /// one first (M5 one picker), then run the same flow on it.
  void _onRailBg() {
    final hasPhoto = _page.layers.any((layer) => layer.type == LayerType.image);
    if (hasPhoto) {
      unawaited(_openBgRemoverFlow());
    } else {
      unawaited(_addPhotoAndRemoveBg());
    }
  }

  Future<void> _addPhotoAndRemoveBg() async {
    await _addPhoto();
    if (!mounted) return;
    if (_targetImageLayer() != null) await _openBgRemoverFlow();
  }

  // ------------------------------------------------------------------
  // Mockup v3/v4 wiring helpers (coordinator-owned).
  // ------------------------------------------------------------------

  /// Paywall CTA (no real payments until the 3 Dec build): honest note.
  void _onChoosePlan(String planId) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          planId == 'yearly'
              ? 'Pro is coming on 3 Dec — the Yearly (Rs 1,999) plan will be available then.'
              : 'Pro is coming on 3 Dec — the Monthly (Rs 299) plan will be available then.',
        ),
      ),
    );
  }

  /// PRO crown button (Docs hub PRO pill): soft paywall trigger.
  /// A premium user never sees the paywall — their Pro is already
  /// active on the account, so they get a confirmation instead.
  void _showProPaywall() {
    if (QalamixSession.instance.isPremium) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Qalamix PRO is already active on your account.'),
        ),
      );
      return;
    }
    unawaited(PaywallTriggers.showFromCrown(
      context,
      onChoosePlan: _onChoosePlan,
    ));
  }

  // ------------------------------------------------------------------
  // Online backend wiring (3 Dec).
  // ------------------------------------------------------------------

  /// Restores the stored login and refreshes the server lists.
  /// Runs once at startup; the session listeners rebuild Home /
  /// Templates when the data lands.
  Future<void> _restoreOnlineSession() async {
    await QalamixSession.instance.restore();
    if (mounted) setState(() {});
  }

  /// Session changed (login / logout / lists refreshed) — rebuild.
  void _onOnlineDataChanged() {
    if (mounted) setState(() {});
  }

  /// Announcements the Home banner may show (the dismissed one is
  /// hidden for this run; the bell still lists everything).
  List<QalamixAnnouncement> get _visibleAnnouncements {
    final dismissed = _dismissedAnnouncementId;
    return QalamixSession.instance.announcements
        .where((a) => a.id != dismissed)
        .toList();
  }

  /// Avatar letter: the user's initial when logged in, 'H' otherwise.
  String get _accountInitial {
    final user = QalamixSession.instance.user.value;
    final name = user?.name.trim() ?? '';
    if (name.isNotEmpty) return name.characters.first.toUpperCase();
    final email = user?.email.trim() ?? '';
    if (email.isNotEmpty) return email[0].toUpperCase();
    return 'H';
  }

  /// Opens the account screen (login / register, or the logged-in
  /// account). Refreshes premium-gated UI when anything changed.
  Future<void> _openAccountScreen() async {
    final changed = await showAccountScreen(context);
    if (changed && mounted) setState(() {});
  }

  /// Opens the announcements sheet (Home bell / banner tap).
  void _showAnnouncements() {
    unawaited(showAnnouncementsSheet(
      context,
      QalamixSession.instance.announcements,
    ));
  }

  /// Uses a server template: premium templates are gated (free users
  /// get the paywall prompt — the lock is checked in the Templates
  /// screen too, this is the second check at the point of use, and
  /// the session enforces a third one in the download flow itself).
  /// Real layered templates first: the server design JSON (GET
  /// /api/qalamix/templates/:id/design) opens as an editable project
  /// — every layer selectable, text editable — exactly like the
  /// bundled business templates. When the design is missing,
  /// invalid or unparseable, the flow falls back to the flat raster
  /// open in [_openDownloadedTemplateFile]: never a crash, never a
  /// blank project.
  Future<void> _useRemoteTemplate(QalamixRemoteTemplate template) async {
    if (template.isPremium && !QalamixSession.instance.isPremium) {
      unawaited(PaywallTriggers.showIfLockedFeature(
        context,
        onChoosePlan: _onChoosePlan,
      ));
      return;
    }
    try {
      final design = await _fetchRemoteTemplateDesign(template);
      final layered = design == null
          ? null
          : DesignProject.fromTemplateDesign(
              design,
              templateName: template.name,
            );
      if (layered != null) {
        await _openLayeredTemplateProject(layered);
        return;
      }
      await QalamixSession.instance.downloadTemplateFile(template);
      if (!mounted) return;
      await _openDownloadedTemplateFile(template);
    } on QalamixApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not download this template. Try again.'),
        ),
      );
    }
  }

  /// Fetches a template's layered design JSON, or null when it is
  /// missing, invalid or unreachable. Any failure here is a
  /// fallback signal, not an error — the caller opens the flat
  /// raster instead. (The premium gate is the one exception that
  /// throws: it is enforced again by the download flow below, which
  /// surfaces the paywall message.)
  Future<Map<String, dynamic>?> _fetchRemoteTemplateDesign(
    QalamixRemoteTemplate template,
  ) async {
    try {
      return await QalamixSession.instance.fetchTemplateDesign(template);
    } on QalamixApiException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// Opens a layered server-template project in the Studio — the
  /// same open the flat raster path does (save, reload the list,
  /// reset the Studio state, thumbnail + coach marks), so the
  /// project behaves exactly like any other project from here on:
  /// its text layers edit in the Text panel and its page
  /// background answers to the Canvas Background tools.
  Future<void> _openLayeredTemplateProject(DesignProject fresh) async {
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    await _showCoachMarksIfNeeded();
  }

  /// Opens a downloaded template file as a new project when it is a
  /// raster image (PNG / JPG / GIF / WebP). This is the fallback for
  /// [_useRemoteTemplate]: the layered design is tried first, and
  /// only when it is missing / invalid does the flow reach here.
  /// Server templates are currently SVG artwork (3 Dec) — Flutter cannot decode SVG
  /// without a renderer, so those stay cached on the device and the
  /// user gets an honest note instead of a broken canvas.
  ///
  /// Protection note: the template file on disk is XOR-obfuscated —
  /// it is de-obfuscated only in memory here
  /// ([QalamixSession.readTemplateBytes]). A raster template opened
  /// as a project is persisted as the project's own photo asset in
  /// `qalamix_images/` (app-private storage, like any picked photo):
  /// the plain bytes pass through a throwaway temp file that is
  /// deleted right after. The template file itself is never shared,
  /// exported, or saved to the gallery as a template.
  Future<void> _openDownloadedTemplateFile(
    QalamixRemoteTemplate template,
  ) async {
    final bytes =
        await QalamixSession.instance.readTemplateBytes(template);
    final name = template.name;
    final isRaster = _isRasterImageBytes(bytes);
    if (!isRaster) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '"$name" downloaded and saved on this device.',
          ),
        ),
      );
      return;
    }
    final tmpDir = await getTemporaryDirectory();
    final tmpFile = File(p.join(
      tmpDir.path,
      'tpl_${DateTime.now().microsecondsSinceEpoch}${_rasterExtension(bytes)}',
    ));
    await tmpFile.writeAsBytes(bytes);
    final permanentPath = await _persistPickedImageOffline(tmpFile.path);
    try {
      await tmpFile.delete();
    } catch (_) {}
    final storedBytes = await File(permanentPath).readAsBytes();
    final dims = await _imageDimensionsFromBytes(storedBytes);
    var natW = dims?.$1 ?? 1080;
    var natH = dims?.$2 ?? 1080;
    final longestSide = math.max(natW, natH);
    if (longestSide > 2048) {
      final factor = 2048 / longestSide;
      natW *= factor;
      natH *= factor;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final layerId = 'img_${DateTime.now().microsecondsSinceEpoch}';
    final fresh = DesignProject(
      id: 'proj_tpl_online_$now',
      name: name,
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Design 1',
          width: natW,
          height: natH,
          backgroundColor: const Color(0xFFFAF9F6),
          layers: [
            DesignLayer(
              id: layerId,
              name: 'Template',
              type: LayerType.image,
              x: 0,
              y: 0,
              width: natW,
              height: natH,
              isCanvasBackground: true,
              aspectLocked: false,
              objectFit: BoxFit.cover,
              localImagePath: permanentPath,
            ),
          ],
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    await _showCoachMarksIfNeeded();
  }

  /// File extension matching the raster magic bytes ('.png' / '.jpg' /
  /// '.gif' / '.webp'). Used only for the throwaway temp file a
  /// raster template is persisted through — see
  /// [_openDownloadedTemplateFile].
  String _rasterExtension(List<int> bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return '.png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return '.jpg';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return '.gif';
    }
    return '.webp';
  }

  /// Magic-byte check for the raster formats Flutter can decode.
  /// SVG (and anything else) returns false — see
  /// [_openDownloadedTemplateFile].
  bool _isRasterImageBytes(List<int> bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true; // PNG
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return true; // JPEG
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return true; // GIF
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true; // WebP
    }
    return false;
  }

  /// Inserts a downloaded online sticker as an overlay image layer
  /// (60% of page width, centred — same as a picked overlay photo).
  /// Returns a short result string for the caller: the Add-panel flow
  /// shows snackbars for failures (unless [silent]), AI Chat uses
  /// the returned string as the tool result.
  Future<String> _addOnlineSticker(
    QalamixRemoteSticker sticker, {
    bool silent = false,
  }) async {
    try {
      final file =
          await QalamixSession.instance.downloadStickerFile(sticker);
      if (!mounted) return 'Adding the sticker was interrupted.';
      final bytes = await file.readAsBytes();
      if (!_isRasterImageBytes(bytes)) {
        final msg =
            '"${sticker.name}" downloaded — this file type cannot be placed on the canvas yet.';
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg)),
          );
        }
        return msg;
      }
      final permanentPath = await _persistPickedImageOffline(file.path);
      final storedBytes = await File(permanentPath).readAsBytes();
      final dims = await _imageDimensionsFromBytes(storedBytes);
      final natW = dims?.$1 ?? 600;
      final natH = dims?.$2 ?? 600;
      final ratio = natW / (natH <= 0 ? 1 : natH);
      final targetW = _page.width * 0.6;
      final targetH = targetW / ratio;
      final layer = DesignLayer(
        id: 'img_${DateTime.now().microsecondsSinceEpoch}',
        name: sticker.name,
        type: LayerType.image,
        x: (_page.width - targetW) / 2,
        y: (_page.height - targetH) / 2,
        width: targetW,
        height: targetH,
        localImagePath: permanentPath,
        aspectLocked: true,
        objectFit: BoxFit.cover,
      );
      _pushUndoSnapshot();
      setState(() {
        _page.layers.add(layer);
        _selectedLayerId = layer.id;
        _panelKind = _StudioPanel.advanced;
        _sheetExpanded = true;
        _sheetTall = false;
      });
      _scheduleAutosave();
      return "Added the '${sticker.name}' sticker.";
    } on QalamixApiException catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
      return 'Could not download this sticker: ${e.message}';
    } catch (_) {
      const msg = 'Could not download this sticker. Try again.';
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(msg)),
        );
      }
      return msg;
    }
  }

  /// Full Settings screen (mockup screen ㉔). Cache size is measured
  /// first; clearing only removes thumbnails + temp files — never
  /// `qalamix_images/` (project photos live there).
  Future<void> _openSettingsScreen() async {
    final cacheBytes = await _measureCacheSize();
    if (!mounted) return;
    setState(() => _cacheSizeBytes = cacheBytes);
    await Navigator.of(context).push(
      QalamixPageRoute(
        page: SettingsScreen(
          // Live listenables (2 Dec 2026): SettingsScreen rebuilds and
          // animates from these. Snapshot values (`.value` at push time)
          // left the toggles dead — a tap changed the setting globally
          // but the Switch thumb / segmented pill never moved.
          themeMode: appThemeMode,
          trueBlack: appTrueBlackMode,
          onThemeChanged: (mode) {
            appThemeMode.value = mode;
            unawaited(saveAppThemeMode(mode));
          },
          onTrueBlackChanged: (next) {
            appTrueBlackMode.value = next;
            unawaited(saveAppTrueBlackMode(next));
            if (next && appThemeMode.value == ThemeMode.light) {
              appThemeMode.value = ThemeMode.dark;
              unawaited(saveAppThemeMode(ThemeMode.dark));
            }
          },
          exportDefaults: ExportDefaults(
            format: _exportFormat == 'jpg'
                ? QalamixExportFormat.jpg
                : QalamixExportFormat.png,
            jpgQuality: _exportJpgQuality,
          ),
          onExportDefaultsChanged: (d) {
            setState(() {
              _exportFormat = d.format.name;
              _exportJpgQuality = d.jpgQuality;
            });
            unawaited(QalamixFlagStore.write(
              'qalamix_export_defaults.txt',
              '${d.format.name}|${d.jpgQuality}',
            ));
          },
          cacheSizeBytes: _cacheSizeBytes,
          onClearCache: () => unawaited(_clearCache()),
          isClearingCache: _isMeasuringCache,
          // Online backend: Pro reflects the server premium flag
          // from /me. Offline / logged out → false (current preview
          // behaviour, nothing is locked that was free before).
          isPro: QalamixSession.instance.isPremium,
          onProTap: _showProPaywall,
          onRateTap: () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Rate Qalamix on Google Play — the store listing goes live at launch',
                ),
              ),
            );
          },
          onShareTap: () {
            unawaited(Share.share(
              'Try Qalamix — design editor app. Create stunning designs in Urdu & English.',
            ));
          },
          onHelpTap: _showQuickTourSheet,
          // Phase 2 integration: Margin Guides moved here from the More
          // sheet (plan R11) — same `_showGuides` the canvas reads.
          marginGuides: _showGuides,
          onMarginGuidesChanged: (v) => setState(() => _showGuides = v),
        ),
      ),
    );
  }

  /// Sums `qalamix_thumbs/` + the temp directory (export scratch).
  Future<int> _measureCacheSize() async {
    var total = 0;
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final thumbs = Directory(p.join(docsDir.path, 'qalamix_thumbs'));
      if (thumbs.existsSync()) {
        for (final f in thumbs.listSync(recursive: true)) {
          if (f is File) total += f.lengthSync();
        }
      }
      final tmp = await getTemporaryDirectory();
      if (tmp.existsSync()) {
        for (final f in tmp.listSync()) {
          if (f is File) total += f.lengthSync();
        }
      }
    } catch (_) {}
    return total;
  }

  /// Clears thumbnails + temp files only. Project photos in
  /// `qalamix_images/` and installed fonts are never touched.
  Future<void> _clearCache() async {
    setState(() => _isMeasuringCache = true);
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final thumbs = Directory(p.join(docsDir.path, 'qalamix_thumbs'));
      if (thumbs.existsSync()) await thumbs.delete(recursive: true);
      final tmp = await getTemporaryDirectory();
      if (tmp.existsSync()) {
        for (final f in tmp.listSync()) {
          try {
            await f.delete(recursive: true);
          } catch (_) {}
        }
      }
      _projectThumbCache.clear();
      _projectThumbStamp.clear();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _isMeasuringCache = false;
      _cacheSizeBytes = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Cache cleared')),
    );
  }

  /// Create chooser (mockup screen ⑱): Photo / Template / Collage /
  /// Blank / Scan + size row + recents.
  Future<void> _openCreateChooser() async {
    await showCreateChooser(
      context,
      recents: _projects
          .take(5)
          .map((proj) => RecentProject(id: proj.id, name: proj.name))
          .toList(),
      onChoose: (choice, size) {
        final dims = _chooserSizeDims(size);
        switch (choice) {
          case CreateChoice.photo:
            unawaited(_openPhotoAsProject());
            break;
          case CreateChoice.template:
            setState(() => _navIndex = 3);
            break;
          case CreateChoice.collage:
            unawaited(_openCollageScreen());
            break;
          case CreateChoice.blankColour:
            unawaited(_createBlankProject(
              dims.$1,
              dims.$2,
              'Untitled Design',
            ));
            break;
          case CreateChoice.scan:
            _openDocumentScannerSheet();
            break;
          case CreateChoice.paper:
            _openPaperMaker();
            break;
        }
      },
      onOpenRecent: (recent) {
        final proj = _projectById(recent.id);
        if (proj != null) unawaited(_openExistingProject(proj));
      },
    );
  }

  /// Chooser size row → canvas dimensions (px).
  (double, double) _chooserSizeDims(String size) {
    // The chooser's aspect chips resolve onto the ONE size list (M9):
    // 9:16 → Story, 1:1 → Square, 4:5 → Post, A4 → A4 Doc (992×1403,
    // the app's standard A4 — the chooser's old 1654×2339 is gone).
    final double target;
    switch (size) {
      case '9:16':
        target = 9 / 16;
      case '1:1':
        target = 1.0;
      case '4:5':
        target = 4 / 5;
      case 'A4':
        target = 992 / 1403;
      default:
        target = 4 / 5;
    }
    for (final preset in kCanvasSizePresets) {
      if ((preset.$2 / preset.$3 - target).abs() < 0.01) {
        return (preset.$2, preset.$3);
      }
    }
    return (1080, 1350);
  }

  /// Creates a blank project of the given size and opens it in the
  /// Studio. Used by the Create chooser and onboarding.
  Future<void> _createBlankProject(double w, double h, String name) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = DesignProject(
      id: 'proj_blank_$now',
      name: name,
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Design 1',
          width: w,
          height: h,
          backgroundColor: const Color(0xFFFAF9F6),
          layers: const [],
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    // First project created from a blank canvas — show the 3 coach
    // marks (first run only).
    await _showCoachMarksIfNeeded();
  }

  /// Photo choice: pick a photo and open it as a new project (no AI
  /// tool run — unlike [_openPhotoWithAiTool]).
  Future<void> _openPhotoAsProject() async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 85,
    );
    if (picked == null) return;
    final permanentPath = await _persistPickedImageOffline(picked.path);
    final bytes = await File(permanentPath).readAsBytes();
    // L3: dimensions come from the encoded header only (no full-res
    // decode), and the canvas is capped at 2048 px longest side.
    final dims = await _imageDimensionsFromBytes(bytes);
    var natW = dims?.$1 ?? 1080;
    var natH = dims?.$2 ?? 1080;
    final longestSide = math.max(natW, natH);
    if (longestSide > 2048) {
      final factor = 2048 / longestSide;
      natW *= factor;
      natH *= factor;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final layerId = 'img_${DateTime.now().microsecondsSinceEpoch}';
    final fresh = DesignProject(
      id: 'proj_photo_$now',
      name: 'Photo Design',
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Photo 1',
          width: natW,
          height: natH,
          backgroundColor: const Color(0xFF111317),
          layers: [
            DesignLayer(
              id: layerId,
              name: 'Photo Layer',
              type: LayerType.image,
              x: 0,
              y: 0,
              width: natW,
              height: natH,
              isCanvasBackground: true,
              aspectLocked: false,
              objectFit: BoxFit.cover,
              localImagePath: permanentPath,
            ),
          ],
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = layerId;
      _panelKind = _StudioPanel.advanced;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    // First project created from a photo — show the 3 coach marks
    // (first run only).
    await _showCoachMarksIfNeeded();
  }

  /// Collage choice: pick cells, then build the project.
  Future<void> _openCollageScreen() async {
    await Navigator.of(context).push(
      QalamixPageRoute(
        page: CollageScreen(
          onDone: (cells) {
            Navigator.of(context).pop();
            unawaited(_createCollageProject(cells));
          },
        ),
      ),
    );
  }

  /// Builds a 1080×1080 collage project — one image layer per cell,
  /// positioned from the cell's fractional rect.
  Future<void> _createCollageProject(List<CollageCell> cells) async {
    const pageW = 1080.0;
    const pageH = 1080.0;
    final layers = <DesignLayer>[];
    var n = 0;
    for (final cell in cells) {
      final path = cell.imagePath;
      if (path == null) continue;
      n++;
      layers.add(DesignLayer(
        id: 'img_collage_${DateTime.now().microsecondsSinceEpoch}_$n',
        name: 'Collage Photo $n',
        type: LayerType.image,
        x: cell.rect.left * pageW,
        y: cell.rect.top * pageH,
        width: cell.rect.width * pageW,
        height: cell.rect.height * pageH,
        aspectLocked: false,
        objectFit: BoxFit.cover,
        localImagePath: path,
      ));
    }
    if (layers.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = DesignProject(
      id: 'proj_collage_$now',
      name: 'Collage',
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Collage 1',
          width: pageW,
          height: pageH,
          backgroundColor: const Color(0xFFFAF9F6),
          layers: layers,
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    // First project created from a collage — show the 3 coach marks
    // (first run only).
    await _showCoachMarksIfNeeded();
  }

  /// Home empty state ("See a sample design"): a small sample project
  /// — amber canvas, "Eid Mubarak" Nastaliq + English subtitle.
  Future<void> _openSampleDesign() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = DesignProject(
      id: 'proj_sample_$now',
      name: 'Sample Design',
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Design 1',
          width: 1080,
          height: 1350,
          backgroundColor: const Color(0xFFF59E0B),
          layers: [
            DesignLayer(
              id: 'txt_sample_1',
              name: 'Eid Mubarak',
              type: LayerType.text,
              x: 108,
              y: 420,
              width: 864,
              height: 260,
              text: 'عید مبارک',
              isRtl: true,
              fontFamily: 'NotoNastaliqUrdu',
              fontSize: 72,
              lineHeight: 2.3,
              textColor: const Color(0xFFFFFFFF),
              textAlign: TextAlign.center,
            ),
            DesignLayer(
              id: 'txt_sample_2',
              name: 'Subtitle',
              type: LayerType.text,
              x: 108,
              y: 700,
              width: 864,
              height: 80,
              text: 'Made with Qalamix',
              isRtl: false,
              fontFamily: 'PlusJakartaSans',
              fontSize: 30,
              lineHeight: 1.35,
              textColor: const Color(0xFFFFFFFF),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
  }

  /// Home "Object Eraser" tile: pick a photo, then paint the mask.
  /// The eraser model itself arrives on 3 Dec (MI-GAN, ~16 MB,
  /// downloads on first use) — the screen is honest about that.

  /// Home "Urdu Fonts" tile: pick a font, then open a new project
  /// with a sample text layer in that font.
  Future<void> _openFontPickerForHome() async {
    await FontPickerSheet.show(
      context,
      onFontSelected: (family) {
        unawaited(_createFontSampleProject(family));
      },
      // Phase 2 (M4): the one picker owns installing too.
      onInstallTap: () => unawaited(_openFontsLibrarySheet()),
    );
  }

  /// New project whose first text layer uses [family].
  Future<void> _createFontSampleProject(String family) async {
    final urdu = _isUrduFontFamily(family);
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = DesignProject(
      id: 'proj_font_$now',
      name: 'Font: $family',
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Design 1',
          width: 1080,
          height: 1350,
          backgroundColor: const Color(0xFFFAF9F6),
          layers: [
            DesignLayer(
              id: 'txt_font_1',
              name: 'Font Sample',
              type: LayerType.text,
              x: 108,
              y: 480,
              width: 864,
              height: 300,
              text: urdu ? 'قلمکس' : 'Qalamix',
              isRtl: urdu,
              fontFamily: family,
              fontSize: 72,
              lineHeight: urdu ? 2.3 : 1.35,
              textColor: const Color(0xFF1C1917),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = 'txt_font_1';
      _panelKind = _StudioPanel.text;
      _sheetExpanded = true;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    // First project created from a font sample — show the 3 coach
    // marks (first run only).
    await _showCoachMarksIfNeeded();
  }

  /// Font picker for the selected text layer (Design tab).
  Future<void> _openFontPickerForLayer(DesignLayer layer) async {
    await FontPickerSheet.show(
      context,
      initialFamily: layer.fontFamily,
      onFontSelected: (family) {
        _pushUndoSnapshot(label: 'Change font');
        setState(() {
          layer.fontFamily = family;
          final urdu = _isUrduFontFamily(family);
          layer.isRtl = urdu;
          // Line height comes from the one font table (§2.9).
          layer.lineHeight = _lineHeightForFont(family);
        });
        _scheduleAutosave();
      },
      // "Apply Same Font to All" (moved here from the deleted Quick
      // Fill full view, 29 Nov 2026): with onApplyToAll set, tapping
      // a font only selects it; the pinned amber button applies it
      // to every text layer on the page.
      applyToAllLabel: 'Apply to All Text',
      onApplyToAll: (family) async {
        await _applyFontToAllTextLayers(
          family,
          layer.fontWeight,
          _lineHeightForFont(family),
        );
      },
      // Phase 2 (M4): the one picker owns installing too.
      onInstallTap: () => unawaited(_openFontsLibrarySheet()),
    );
  }

  /// True when [family] renders Urdu/Arabic script (bundled Nastaliq /
  /// Naskh / Gulzar / Arabic families, or an installed custom font
  /// flagged RTL when it was imported).
  bool _isUrduFontFamily(String family) {
    for (final c in _customFonts) {
      if (c.family == family) return c.isRtl;
    }
    final lower = family.toLowerCase();
    return lower.contains('nastaliq') ||
        lower.contains('naskh') ||
        lower.contains('gulzar') ||
        lower.contains('arabic');
  }

  /// Rail "Sticker": Stickers / Calligraphy / Quotes panel (mockup
  /// screen ㉘) + the "Save to My stickers" cutout maker (reuses the
  /// AI BG remover).
  Future<void> _openAddPanelSheet() async {
    await _showAddPanel();
  }

  Future<void> _showAddPanel({Uint8List? cutoutBytes}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          // Option A: modals open at 50% (M3 cap) so the canvas keeps
          // ~35% of the screen instead of ~5%.
          height: MediaQuery.of(ctx).size.height * 0.50,
          child: AddPanel(
            cutoutBytes: cutoutBytes,
            // Online backend: server stickers (cached offline) appear
            // in their own section; tapping one downloads the file on
            // demand and inserts it as an image layer.
            onlineStickers: QalamixSession.instance.remoteStickers,
            onAddOnlineSticker: (sticker) {
              Navigator.of(context).pop();
              unawaited(_addOnlineSticker(sticker));
            },
            onAddSticker: (data) {
              Navigator.of(context).pop();
              _addStickerLayer(data);
            },
            onAddCalligraphy: (text, style) {
              Navigator.of(context).pop();
              _addCalligraphyLayer(text, style);
            },
            onAddQuote: (text) {
              Navigator.of(context).pop();
              _addQuoteLayer(text);
            },
            onMakeCutout: () async {
              Navigator.of(context).pop();
              await _makeCutoutForStickers();
            },
            onCutoutSaved: (bytes) {
              unawaited(_saveStickerCutout(bytes));
            },
          ),
        ),
      ),
    );
  }

  /// Adds a sticker glyph (or a shape fallback) as a text layer.
  void _addStickerLayer(StickerData data) {
    final glyph = data.glyph ??
        switch (data.shape) {
          StickerShape.star => '★',
          StickerShape.heart => '♥',
          StickerShape.crescent => '☾',
          StickerShape.flower => '✿',
          StickerShape.none => '✦',
        };
    _addTextLayerWith(
      text: glyph,
      fontFamily: 'PlusJakartaSans',
      fontSize: 96,
      isRtl: false,
      lineHeight: 1.2,
    );
  }

  /// Adds calligraphy text (Nastaliq; Gold colour or 3D shadow).
  void _addCalligraphyLayer(String text, CalligraphyStyle style) {
    _addTextLayerWith(
      text: text,
      fontFamily: 'NotoNastaliqUrdu',
      fontSize: 56,
      isRtl: true,
      lineHeight: 2.3,
      textColor: style.name == 'Gold' ? const Color(0xFFD4A017) : null,
      shadowColor: style.is3d ? const Color(0xFF92400E) : null,
      shadowBlur: 2,
      shadowOffsetX: style.is3d ? 3 : 0,
      shadowOffsetY: style.is3d ? 3 : 0,
    );
  }

  /// Adds a quote line as a Nastaliq text layer.
  void _addQuoteLayer(String text) {
    _addTextLayerWith(
      text: text,
      fontFamily: 'NotoNastaliqUrdu',
      fontSize: 36,
      isRtl: true,
      lineHeight: 2.3,
    );
  }

  /// Adds a text layer with the given styling, centred on the canvas.
  /// Returns the created layer (AI Chat uses it for auto-fit).
  DesignLayer _addTextLayerWith({
    required String text,
    String fontFamily = 'NotoNastaliqUrdu',
    double fontSize = 44,
    Color? textColor,
    int fontWeight = 400,
    bool isRtl = true,
    double lineHeight = 2.3,
    Color? shadowColor,
    double shadowBlur = 2,
    double shadowOffsetX = 0,
    double shadowOffsetY = 0,
  }) {
    final bgColor = _page.hasBackgroundGradient
        ? _page.backgroundGradientColors.first
        : _page.backgroundColor;
    final lightBg =
        bgColor.alpha == 0 || bgColor.computeLuminance() > 0.45;
    final layer = DesignLayer(
      id: 'txt_${DateTime.now().microsecondsSinceEpoch}',
      name: 'Text',
      type: LayerType.text,
      x: _page.width * 0.1,
      y: _page.height * 0.35,
      width: _page.width * 0.8,
      height: 200,
      text: text,
      isRtl: isRtl,
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
      lineHeight: lineHeight,
      textColor: textColor ??
          (lightBg ? const Color(0xFF0F172A) : const Color(0xFFFFFFFF)),
      textShadowColor: shadowColor ?? Colors.transparent,
      textShadowBlur: shadowColor == null ? 0 : shadowBlur,
      textShadowOffsetX: shadowOffsetX,
      textShadowOffsetY: shadowOffsetY,
    );
    _clampLayerInPage(layer);
    _pushUndoSnapshot(label: 'Add text');
    setState(() {
      _page.layers.add(layer);
      _selectedLayerId = layer.id;
      _textController.text = layer.text;
      _panelKind = _StudioPanel.text;
      _sheetExpanded = true;
      _sheetTall = false;
    });
    _scheduleAutosave();
    return layer;
  }

  /// "Make your own sticker": pick a photo, run the AI BG
  /// remover, then reopen the Add panel with the cutout under
  /// My stickers.
  Future<void> _makeCutoutForStickers() async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 85,
    );
    if (picked == null) return;
    Uint8List pngBytes;
    try {
      final srcBytes = await File(picked.path).readAsBytes();
      pngBytes = await QalamixApi().removeBackground(
        srcBytes,
        token: QalamixSession.instance.token,
      );
    } on QalamixApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
      return;
    }
    if (!mounted) return;
    await _showAddPanel(cutoutBytes: pngBytes);
  }

  /// Persists a cutout PNG to `qalamix_stickers/` (My stickers).
  Future<void> _saveStickerCutout(Uint8List bytes) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docsDir.path, 'qalamix_stickers'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final path = p.join(
        dir.path,
        'sticker_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await File(path).writeAsBytes(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved to My stickers')),
      );
    } catch (_) {}
  }

  /// Rail "Draw": freehand strokes on a blank canvas, rendered to a
  /// transparent PNG and added as an image layer (the `.qalamix`
  /// schema has no freehand/path layer kind, so no schema change).
  Future<void> _openDrawPanel() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          // Option A: modals open at 50% (M3 cap) so the canvas keeps
          // ~35% of the screen instead of ~5%.
          height: MediaQuery.of(ctx).size.height * 0.50,
          child: DrawPanel(
            // Phase 2 integration: the panel edits the project's stored
            // strokes (initialStrokes) and reports them back; the studio
            // stores them on the project (persisted via `.qalamix.json`
            // `paths`) and keeps the PNG image layer as the fallback.
            initialStrokes: _project.drawStrokes,
            onStrokesDone: (stored) async {
              Navigator.of(context).pop();
              _pushUndoSnapshot(label: 'Draw');
              setState(() {
                _project.drawStrokes = stored.isEmpty ? null : stored;
              });
              _scheduleAutosave();
              await _addStrokesAsImageLayer(stored.strokes);
            },
          ),
        ),
      ),
    );
  }

  /// Renders strokes to a transparent PNG file and adds it as an
  /// image layer (60% of the page width, centred).
  Future<void> _addStrokesAsImageLayer(List<Stroke> strokes) async {
    if (strokes.isEmpty) return;
    final pngBytes = await _renderStrokesToPng(strokes);
    if (pngBytes == null) return;
    final docsDir = await getApplicationDocumentsDirectory();
    final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
    if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
    final outPath = p.join(
      imgDir.path,
      'draw_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    await File(outPath).writeAsBytes(pngBytes);
    if (!mounted) return;
    final w = _page.width * 0.6;
    final layer = DesignLayer(
      id: 'img_draw_${DateTime.now().microsecondsSinceEpoch}',
      name: 'Drawing',
      type: LayerType.image,
      x: _page.width * 0.2,
      y: _page.height * 0.3,
      width: w,
      height: w,
      aspectLocked: false,
      objectFit: BoxFit.contain,
      localImagePath: outPath,
    );
    _clampLayerInPage(layer);
    _pushUndoSnapshot(label: 'Add drawing');
    setState(() {
      _page.layers.add(layer);
      _selectedLayerId = layer.id;
      _panelKind = _StudioPanel.advanced;
      _sheetExpanded = true;
      _sheetTall = false;
    });
    _scheduleAutosave();
  }

  /// Renders freehand strokes (fractional 0..1 points) to a transparent
  /// 1080×1080 PNG with dart:ui, mirroring the panel's own painter.
  /// Brush width is scaled ×2.5 so strokes keep the visual weight they
  /// had on the ~400px-wide drawing panel.
  Future<Uint8List?> _renderStrokesToPng(List<Stroke> strokes) async {
    const size = 1080.0;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final paint = ui.Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width * 2.5
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round;
      if (stroke.points.length == 1) {
        canvas.drawCircle(
          Offset(
            stroke.points.first.dx * size,
            stroke.points.first.dy * size,
          ),
          (stroke.width * 2.5) / 2,
          ui.Paint()..color = stroke.color,
        );
        continue;
      }
      final path = ui.Path()
        ..moveTo(
          stroke.points.first.dx * size,
          stroke.points.first.dy * size,
        );
      for (final pt in stroke.points.skip(1)) {
        path.lineTo(pt.dx * size, pt.dy * size);
      }
      canvas.drawPath(path, paint);
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(1080, 1080);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  /// "Size" (now in More → Add): the canvas-size presets live
  /// in the Size panel — Size opens it.
  void _openSizeTab() {
    _selectLayer(null);
    _showPanel(_StudioPanel.size);
  }

  /// Context toolbar actions (mockup screen ⑲).
  /// Plain strings: text 'font'/'size'/'colour'/'bold'; photo 'crop'/
  /// 'filter'/'bg_remove'; 'duplicate'/'lock'/'delete'.
  /// More sheet "Styles": one-tap Styles panel (mockup screen ㉒).
  Future<void> _openStylesPanel() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: StylesPanel(
            selectedName: _pendingStylePreset?.name,
            onStyleSelected: (name) {
              final preset = kStylePresets.firstWhere(
                (preset) => preset.name == name,
                orElse: () => kStylePresets.first,
              );
              Navigator.of(context).pop();
              _applyStyleToProject(preset);
            },
            onShuffle: () {
              final preset = (kStylePresets.toList()..shuffle()).first;
              Navigator.of(context).pop();
              _applyStyleToProject(preset);
            },
          ),
        ),
      ),
    );
  }

  /// Applies a style to the SELECTED text layer only (Huzaifa's
  /// decision, 29 Nov): accent colour + heading font (Latin display
  /// fonts only on layers whose text has no Urdu script). Also
  /// remembered as the pending style for the next text layer added.
  void _applyStyleToProject(StylePreset preset) {
    _pendingStylePreset = preset;
    final layer = _activeLayer;
    if (layer == null || layer.type != LayerType.text) return;
    _pushUndoSnapshot(label: 'Apply style ${preset.name}');
    setState(() {
      layer.textColor = preset.accent;
      if (!_containsUrdu(layer.text)) {
        layer.fontFamily = preset.headingFontFamily;
        layer.lineHeight = 1.35;
      }
    });
    _scheduleAutosave();
    // Phase E (§7.3 undo toast): applying a style is one tap with no
    // preview — offer Undo for 2.5 s so a wrong tap is one tap to fix.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Style applied: ${preset.name}'),
        duration: const Duration(milliseconds: 2500),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: _undoCanvas,
        ),
      ),
    );
  }

  /// True when [text] contains any Urdu / Arabic-script character
  /// (basic Arabic block, Arabic Supplement, presentation forms).
  /// One definition: auto direction and style presets both use it.
  bool _containsUrdu(String text) {
    return text.runes.any((r) =>
        (r >= 0x0600 && r <= 0x06FF) ||
        (r >= 0x0750 && r <= 0x077F) ||
        (r >= 0xFB50 && r <= 0xFDFF) ||
        (r >= 0xFE70 && r <= 0xFEFF));
  }

  /// More sheet "Edit history": Versions (mockup screen ㉗). The stack
  /// is session-only (the `.qalamix.json` schema has no history field).
  /// Reopen restores the project as of that step; delete removes the
  /// step and its snapshot; the eye toggle is display-only (a single
  /// edit cannot be un-applied without recompute).
  Future<void> _showEditStackSheet() async {
    await showEditStack(
      context,
      steps: EditStackSheet.capped(_editSteps),
      onReopen: (step) {
        final i = _editSteps.indexOf(step);
        if (i < 0) return;
        // _undoStack[i] is the state BEFORE edit i, so the state as of
        // edit i is the next snapshot (or the current project when this
        // is the latest edit).
        final target = (i + 1 < _undoStack.length)
            ? _undoStack[i + 1]
            : (_pageIndex, _project.encode());
        Navigator.of(context).pop();
        setState(() {
          _undoStack.removeRange(i + 1, _undoStack.length);
          _editSteps.removeRange(i + 1, _editSteps.length);
          _redoStack.clear();
          _redoSteps.clear();
        });
        _restoreEncodedSnapshot(target);
      },
      onDelete: (step) {
        final i = _editSteps.indexOf(step);
        if (i < 0) return;
        setState(() {
          _editSteps.removeAt(i);
          if (i < _undoStack.length) _undoStack.removeAt(i);
        });
      },
      onToggleVisibility: (step, enabled) {
        final i = _editSteps.indexOf(step);
        if (i < 0) return;
        setState(() {
          _editSteps[i] = step.copyWith(enabled: enabled);
        });
      },
    );
  }

  /// The photo layer the AI tools act on: the selected image layer,
  /// else the topmost image layer, else null.
  DesignLayer? _targetImageLayer() {
    final active = _activeLayer;
    if (active != null && active.type == LayerType.image) return active;
    for (final layer in _page.layers.reversed) {
      if (layer.type == LayerType.image) return layer;
    }
    return null;
  }

  /// Project from the in-memory list by id, or null.
  DesignProject? _projectById(String id) {
    for (final proj in _projects) {
      if (proj.id == id) return proj;
    }
    return null;
  }

  /// Matches the layer's current filters to one of the Looks sheet's 8
  /// preset names (look-defining fields only, small tolerance). Returns
  /// 'Original' when nothing matches — e.g. after a free Adjust.
  String _matchLookName(DesignLayer layer) {
    bool close(double a, double b) => (a - b).abs() < 0.02;
    for (final look in LookPreset.looks) {
      final s = look.settings;
      final f = layer.filters;
      if (close(f.brightness, s.brightness) &&
          close(f.contrast, s.contrast) &&
          close(f.saturate, s.saturate) &&
          close(f.sepia, s.sepia) &&
          close(f.grayscale, s.grayscale) &&
          f.blackAndWhite == s.blackAndWhite) {
        return look.name;
      }
    }
    return 'Original';
  }

  /// Looks sheet (Phase 2, M1/M2): THE one preset strip + the one
  /// Enhance + Adjust. Replaces the old EnhancePanel sheet (wiring #1's
  /// onApplyLook lived there) and every Tab 2 opener — Tab 2's inline
  /// presets, EffectsPanel, AdjustPanel and Enhance button all open
  /// this now. Saved Looks (W2's real loader) live in the sheet's
  /// "Saved" section instead of the deleted panel.
  Future<void> _openLooksSheet() async {
    final layer = _targetImageLayer();
    if (layer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a photo to the canvas first')),
      );
      return;
    }
    final path = _effectiveImagePath(layer);
    final bytes = path == null ? null : await File(path).readAsBytes();
    if (!mounted) return;
    _currentLookName = _matchLookName(layer);
    _adjustValues = AdjustPanel.fromFilterSettings(layer.filters);
    _looksSheetOpen = true;
    await showLooksSheet(
      context,
      photo: bytes == null ? null : MemoryImage(bytes),
      initialLookName: _currentLookName,
      initialEnhanceMode: _enhanceChoice.$1,
      initialEnhanceAmount: _enhanceChoice.$2,
      initialAdjustValues: _adjustValues,
      onLookSelected: (look) {
        _pushUndoSnapshot();
        setState(() {
          _currentLookName = look.name;
          // The Looks sheet does not own removeWhite (white-BG cleanup)
          // or the extra sliders — keep whatever the layer already has.
          final keepWhite = layer.filters.removeWhite;
          layer.filters = look.settings.copy()..removeWhite = keepWhite;
        });
        _scheduleAutosave();
      },
      onEnhanceChanged: (mode, amount) {
        // Live preview choice only — the engine runs on Apply. The
        // sheet owns its own preview state; the studio just remembers
        // the choice, so no setState (and no five-tab rebuild) per tick.
        _enhanceChoice = (mode, amount);
      },
      // Shows the Apply button; runs the real AI Enhance.
      onApplyEnhance: (mode, amount) async {
        await _applyEnhance(layer);
      },
      onAdjustChanged: (values) {
        // L1: brightness/contrast/saturate ticks used to setState the
        // whole studio (all five tabs) on every tick. Now the layer
        // mutates and only the canvas repaints, via the tick notifier;
        // the sheet updates its own badges through its local setState.
        _adjustValues = values;
        layer.filters = AdjustPanel.toFilterSettings(values);
        _canvasRepaintTick.value++;
        _scheduleAutosave();
      },
      onReset: () {
        _pushUndoSnapshot(label: 'Reset adjustments');
        setState(() {
          _currentLookName = 'Original';
          _adjustValues = AdjustPanel.defaultValues;
          final keepWhite = layer.filters.removeWhite;
          layer.filters = FilterSettings()..removeWhite = keepWhite;
        });
        _scheduleAutosave();
      },
      // The sheet's Hold button drives the canvas overlay (same flag
      // the canvas CompareOverlay reads via its `holding` override).
      onCompareHoldChanged: (holding) =>
          setState(() => _compareHolding = holding),
      // Save-as-Look (plan R5): writes the file; the sheet reloads its
      // Saved list afterwards.
      onSaveLook: (name) async {
        final safe = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
        if (safe.isEmpty) return;
        await QalamixFlagStore.write(
          'qalamix_look_$safe.json',
          jsonEncode(layer.filters.toJson()),
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Look saved: $name')),
        );
      },
    );
    if (mounted) {
      setState(() {
        _looksSheetOpen = false;
        _compareHolding = false;
      });
    }
  }

  /// "Remove Background": processing/result flow (mockup
  /// screen ㉕) with the background-finish strip. Runs the AI
  /// remover first (HUD), then pushes the flow in its Result/Error
  /// state — the flow itself never runs the removal.
  // Phase 2 (M3): THE one BG entry — rail BG, context toolbar and the
  // Home "Shop photo" job all run this flow.
  Future<void> _openBgRemoverFlow() async {
    final layer = _targetImageLayer();
    if (layer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a photo to the canvas first')),
      );
      return;
    }
    final srcPath = layer.enhancedPath ?? layer.localImagePath;
    if (srcPath == null || !File(srcPath).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a photo to the canvas first')),
      );
      return;
    }
    final srcBytes = await File(srcPath).readAsBytes();
    _showSaveHud(
      phase: 'saving',
      title: 'Removing Background...',
      subtitle: layer.name,
    );
    Uint8List? resultBytes;
    String? failureMessage;
    try {
      resultBytes = await QalamixApi().removeBackground(
        srcBytes,
        token: QalamixSession.instance.token,
      );
    } on QalamixApiException catch (e) {
      failureMessage = e.message;
    }
    _scheduleHideSaveHud(0);
    if (!mounted) return;
    final failed = resultBytes == null;
    await Navigator.of(context).push(
      QalamixPageRoute(
        page: BgRemoverFlow(
          sourceBytes: srcBytes,
          resultBytes: failed ? null : resultBytes,
          isProcessing: false,
          errorMessage: failed
              ? failureMessage ??
                  'Background removal failed. Check your connection and retry.'
              : null,
          onCancel: () => Navigator.of(context).pop(),
          onUse: (bytes) async {
            Navigator.of(context).pop();
            await _persistBgRemoval(layer, bytes, srcPath);
          },
          onSaveSticker: (bytes) async {
            await _saveStickerCutout(bytes);
          },
          onRetry: () {
            Navigator.of(context).pop();
            unawaited(_openBgRemoverFlow());
          },
          backgroundFinishBuilder: (ctx, cutoutBytes) => BackgroundFinishStrip(
            cutoutBytes: cutoutBytes,
            initialFinish: _bgFinish,
            onFinishChanged: (finish) {
              _bgFinish = finish;
            },
          ),
        ),
      ),
    );
  }

  /// Persists background-removal result bytes like
  /// [_applyBackgroundRemoval] does (bgrem_*.png in `qalamix_images/`,
  /// `backgroundRemovedPath`, save, hold-to-compare). Applies the chosen
  /// background finish: transparent / white / amber tint are composited
  /// with the `image` package; gradient / photo finishes and shadows
  /// arrive with the 3 Dec build.
  Future<void> _persistBgRemoval(
    DesignLayer layer,
    Uint8List pngBytes,
    String srcPath,
  ) async {
    var outBytes = pngBytes;
    final finish = _bgFinish.background;
    if (finish != BackgroundChoice.transparent) {
      if (finish == BackgroundChoice.gradient ||
          finish == BackgroundChoice.photo) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Gradient / photo backgrounds arrive with the 3 Dec build — keeping transparent for now',
              ),
            ),
          );
        }
      } else {
        final cutout = img.decodeImage(pngBytes);
        if (cutout != null) {
          final bg = img.Image(width: cutout.width, height: cutout.height);
          final fillColor = finish == BackgroundChoice.white
              ? img.ColorRgb8(255, 255, 255)
              : img.ColorRgb8(255, 246, 224);
          img.fill(bg, color: fillColor);
          img.compositeImage(bg, cutout);
          outBytes = img.encodePng(bg);
        }
      }
    }
    final docsDir = await getApplicationDocumentsDirectory();
    final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
    if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
    final outPath = p.join(
      imgDir.path,
      'bgrem_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    await File(outPath).writeAsBytes(outBytes);
    if (!mounted) return;
    _pushUndoSnapshot(label: 'Remove background');
    setState(() {
      layer.backgroundRemovedPath = outPath;
      _compareOriginalFile = File(srcPath);
      _compareActive = true;
    });
    await _saveCurrentProject(showToast: false);
    if (mounted) {
      _showSaveHud(
        phase: 'saved',
        title: 'Background Removed',
        subtitle: layer.name,
      );
      _scheduleHideSaveHud(1450);
    }
  }

  /// After-export before/after share card (mockup screen ⑭): before =
  /// the original photo, after = the exported file. Without a photo
  /// layer it just shares the file directly.
  Future<void> _showBeforeAfterShareCard(String exportedPath) async {
    final layer = _targetImageLayer();
    final beforePath = layer == null ? null : layer.localImagePath;
    if (beforePath == null || !File(beforePath).existsSync()) {
      await Share.shareXFiles([XFile(exportedPath)], text: _project.name);
      return;
    }
    final beforeBytes = await File(beforePath).readAsBytes();
    final afterBytes = await File(exportedPath).readAsBytes();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: BeforeAfterShareCard(
            before:
                Image.memory(beforeBytes, fit: BoxFit.cover, cacheWidth: 1080),
            after:
                Image.memory(afterBytes, fit: BoxFit.cover, cacheWidth: 1080),
            onShare: () {
              Navigator.of(context).pop();
              unawaited(Share.shareXFiles(
                [XFile(exportedPath)],
                text: 'Made with Qalamix',
              ));
            },
          ),
        ),
      ),
    );
  }

  /// Projects multi-select "Batch edit" (mockup screen ⑳): preset +
  /// resize + watermark choices collected by the sheet, then applied
  /// to each selected project (max 10).
  Future<void> _openBatchEdit() async {
    final selected = _projects
        .where((proj) => _selectedProjectIds.contains(proj.id))
        .take(10)
        .toList();
    if (selected.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: BatchEditSheet(
          photos: selected
              .map((proj) => BatchPhotoItem(
                    id: proj.id,
                    name: proj.name,
                    thumbnailBytes: _projectThumbCache[proj.id],
                  ))
              .toList(),
          onApply: (request) {
            Navigator.of(context).pop();
            unawaited(_applyBatchEdit(request));
          },
          onNeedsPro: () {
            Navigator.of(context).pop();
            _showProPaywall();
          },
        ),
      ),
    );
  }

  /// Applies a batch request to the chosen projects, showing the live
  /// export queue in the Projects tab. Watermark has no feature to
  /// apply to yet — it is reported as skipped, not faked.
  Future<void> _applyBatchEdit(BatchEditRequest request) async {
    final ids = request.photoIds.take(10).toList();
    setState(() {
      _navIndex = 1;
      _projectSelectMode = false;
      _isBatchRunning = true;
      _batchTotal = ids.length;
      _batchDone = 0;
    });
    for (final id in ids) {
      final proj = _projectById(id);
      if (proj != null) {
        await _applyBatchRequestToProject(proj, request);
      }
      if (!mounted) return;
      setState(() => _batchDone++);
    }
    if (!mounted) return;
    setState(() => _isBatchRunning = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          request.watermark
              ? 'Batch done: ${ids.length} projects (watermark is not available yet — skipped)'
              : 'Batch done: ${ids.length} projects',
        ),
      ),
    );
  }

  /// Applies one batch request to one project (preset filters + resize
  /// + optional real BG removal). Layers are clamped to the target
  /// page inline — [_clampLayerInPage] only knows the current page.
  Future<void> _applyBatchRequestToProject(
    DesignProject proj,
    BatchEditRequest request,
  ) async {
    final preset = _batchPresetFilters(request.preset);
    final dims = _batchResizeDims(request.resize);
    if (preset != null) {
      for (final page in proj.pages) {
        for (final layer in page.layers) {
          if (layer.type == LayerType.image) {
            layer.filters = preset.copy();
          }
        }
      }
    }
    if (dims != null) {
      for (final page in proj.pages) {
        page.width = dims.$1;
        page.height = dims.$2;
        for (final layer in page.layers) {
          if (layer.isCanvasBackground) continue;
          layer.width = layer.width.clamp(16.0, dims.$1 * 3).toDouble();
          layer.height = layer.height.clamp(16.0, dims.$2 * 3).toDouble();
          layer.x = layer.x.clamp(-(layer.width - 24), dims.$1 - 24).toDouble();
          layer.y =
              layer.y.clamp(-(layer.height - 24), dims.$2 - 24).toDouble();
        }
      }
    }
    if (request.preset == kBgRemoverPresetName) {
      for (final page in proj.pages) {
        for (final layer in page.layers) {
          if (layer.type != LayerType.image) continue;
          final src = layer.enhancedPath ?? layer.localImagePath;
          if (src == null || !File(src).existsSync()) continue;
          Uint8List? pngBytes;
          try {
            final srcBytes = await File(src).readAsBytes();
            pngBytes = await QalamixApi().removeBackground(
              srcBytes,
              token: QalamixSession.instance.token,
            );
          } on QalamixApiException {
            // Batch keeps going: a photo the AI could not cut out
            // (offline, logged out, server error) is skipped, not
            // fatal for the whole batch.
            continue;
          }
          final docsDir = await getApplicationDocumentsDirectory();
          final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
          if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
          final outPath = p.join(
            imgDir.path,
            'bgrem_${DateTime.now().microsecondsSinceEpoch}.png',
          );
          await File(outPath).writeAsBytes(pngBytes);
          layer.backgroundRemovedPath = outPath;
        }
      }
    }
    proj.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await LocalProjectStore.instance.saveProject(proj);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() => _projects = list);
    unawaited(_generateAndCacheProjectThumb(proj));
  }

  /// Batch preset name → filters. 'Remove BG' is handled separately
  /// (real AI run, see above); 'No preset' → null (no change).
  FilterSettings? _batchPresetFilters(String preset) {
    switch (preset) {
      case 'Warm Glow':
        return FilterSettings(
          brightness: 1.09,
          contrast: 1.11,
          saturate: 1.24,
          sepia: 0.06,
          softGlow: 68,
          rosyTint: 40,
          skinSmooth: 56,
        );
      case 'Vivid':
        return FilterSettings(
          brightness: 1.05,
          contrast: 1.18,
          saturate: 1.35,
        );
      case 'Soft Light':
        return FilterSettings(
          brightness: 1.08,
          contrast: 1.02,
          saturate: 1.1,
          softGlow: 42,
        );
      case kBgRemoverPresetName:
      case 'No preset':
        return null;
      default:
        return null;
    }
  }

  /// Batch resize label → dimensions, or null to keep the size.
  /// Resolves onto the ONE size list (M9) by aspect, so the batch
  /// resize can never drift from the canvas presets.
  (double, double)? _batchResizeDims(String resize) {
    final double target;
    switch (resize) {
      case '9:16 Story':
        target = 9 / 16;
      case '1:1 Post':
        target = 1.0;
      case '4:5':
        target = 4 / 5;
      default:
        return null;
    }
    for (final preset in kCanvasSizePresets) {
      if ((preset.$2 / preset.$3 - target).abs() < 0.01) {
        return (preset.$2, preset.$3);
      }
    }
    return null;
  }

  /// Templates tab: card tap opens the detail screen (mockup screen ⑦)
  /// with the sticky "Use this template" button. PRO templates show
  /// the paywall first — none of the 12 placeholders is PRO yet, so
  /// the gate is data-driven and currently never fires.
  Future<void> _openTemplateDetail(String templateId) async {
    final template = qalamixTemplateById(templateId);
    if (template == null) return;
    final data = TemplateDetailData(
      id: template.id,
      name: template.name,
      size: template.size,
      category: template.category,
      base: template.base,
      accent: template.accent,
      urduText: template.urduWord ?? 'قلمکس',
      related: qalamixTemplates
          .where((t) => t.id != template.id && t.category == template.category)
          .take(4)
          .map((t) => TemplateDetailData(
                id: t.id,
                name: t.name,
                size: t.size,
                category: t.category,
                base: t.base,
                accent: t.accent,
                urduText: t.urduWord ?? 'قلمکس',
              ))
          .toList(),
    );
    await Navigator.of(context).push(
      QalamixPageRoute(
        page: TemplateDetailScreen(
          data: data,
          onUseTemplate: (d) {
            Navigator.of(context).pop();
            unawaited(_useTemplate(d.id));
          },
          onStyleSelected: (styleName) {
            final preset = kStylePresets.firstWhere(
              (preset) => preset.name == styleName,
              orElse: () => kStylePresets.first,
            );
            _pendingStylePreset = preset;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Style "$styleName" will apply to the text you add',
                ),
              ),
            );
          },
          onRelatedTap: (related) {
            Navigator.of(context).pop();
            unawaited(_openTemplateDetail(related.id));
          },
        ),
      ),
    );
  }

  Widget _railItem({
    required String glyph,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    String? badge,
  }) {
    final color = selected ? _accentText : _subColor;
    return Expanded(
      // Phase E (§7.3 press scale): the rail item scales 1.0→0.95 on
      // press. SpringScale has no onTap here — the InkWell still owns
      // the tap; the scale is press feedback only.
      child: SpringScale(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: selected
                            ? _amber
                            : (_isDark
                                ? const Color(0xFF1C1917)
                                : const Color(0xFFFFF7ED)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        glyph,
                        style: TextStyle(
                          fontSize: 17,
                          color: selected ? Colors.white : _textColor,
                        ),
                      ),
                    ),
                    if (badge != null)
                      Positioned(
                        right: -8,
                        top: -6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: _amber,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1C1917),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "Add" sheet — Add Text / Add Photo / Add Shape, reusing the
  /// The image the canvas currently shows for a layer: background-removed
  /// wins over enhanced, which wins over the original file.
  String? _effectiveImagePath(DesignLayer layer) {
    return layer.backgroundRemovedPath ??
        layer.enhancedPath ??
        layer.localImagePath;
  }

  /// Phase 3: the single-purpose bottom panel. The rail picks the
  /// content; there are no tabs any more. null = panel closed.
  Widget _buildPanelContent() {
    final layer = _activeLayer;
    if (layer != null &&
        layer.locked &&
        layer.isCanvasBackground &&
        _panelKind != _StudioPanel.layers) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          'PDF page is locked. Add text, a shape, or a stamp on top.',
          style: TextStyle(color: _subColor, fontSize: 13),
        ),
      );
    }
    switch (_panelKind) {
      case _StudioPanel.text:
        if (layer == null || layer.type != LayerType.text) {
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              'Select a text layer to edit it, or add text from the rail.',
              style: TextStyle(color: _subColor, fontSize: 13),
            ),
          );
        }
        return _buildTextContent(layer);
      case _StudioPanel.layers:
        return _buildLayersContent();
      case _StudioPanel.advanced:
        return _buildAdvancedContent(layer);
      case _StudioPanel.size:
        return _buildSizeContent();
      case null:
        return const SizedBox.shrink();
    }
  }

  /// The photo Tab 2 used to target: the selected image layer, else
  /// the canvas-background photo. Used by the Advanced panel’s Photo
  /// extras and the Selective Edits sheet.
  DesignLayer? _resolvePhotoTarget(DesignLayer? layer) {
    if (layer != null && layer.type == LayerType.image) return layer;
    for (final l in _page.layers) {
      if (l.type == LayerType.image && l.isCanvasBackground) return l;
    }
    return null;
  }

  /// Phase 3: the Advanced panel — Photo extras (White BG + the four
  /// portrait sliders, the working parts of old Tab 2) + the overlay
  /// / transform controls (old Tab 1). Selective Edits is NOT here any
  /// more (Fix #4): it lives only behind More → Advanced.
  Widget _buildAdvancedContent(DesignLayer? layer) {
    final targetImg = _resolvePhotoTarget(layer);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (targetImg != null &&
            !(targetImg.locked && targetImg.isCanvasBackground)) ...[
          _buildPhotoExtrasContent(targetImg),
          const SizedBox(height: 14),
        ],
        _buildOverlayContent(layer),
      ],
    );
  }

  /// Selective edits — reachable ONLY from More → Advanced (Fix #4).
  /// The panel's sliders genuinely apply to the photo — whole-photo,
  /// the same grade its preview shows — via
  /// SelectiveValues.toFilterSettings(); the control points are stored
  /// for the 3 Dec masked engine. There is NO mask chip any more: no
  /// mask is ever computed, so nothing here may claim a masked edit
  /// applied (see selective_edits.dart).
  Future<void> _openSelectiveEditsSheet() async {
    final targetImg = _resolvePhotoTarget(_activeLayer);
    if (targetImg == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a photo to the canvas first')),
      );
      return;
    }
    final path = _effectiveImagePath(targetImg);
    if (path == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Photo file not found on this device')),
      );
      return;
    }
    final bytes = await File(path).readAsBytes();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: SelectiveEditsPanel(
            imageBytes: bytes,
            initialPoints: _selectivePoints,
            initialValues: _selectiveValues,
            onMaskChanged: (points) => _selectivePoints = points,
            onValuesChanged: (values) {
              _selectiveValues = values;
              // Whole-photo apply (matches the panel’s preview):
              // keep the layer’s other filter fields intact.
              final grade = values.toFilterSettings();
              setState(() {
                targetImg.filters = targetImg.filters.copy()
                  ..brightness = grade.brightness
                  ..contrast = grade.contrast
                  ..saturate = grade.saturate;
              });
              _scheduleAutosave();
            },
          ),
        ),
      ),
    );
  }

  /// Phase 3: the layers list (old Tab 3) — drag-reorder +
  /// hide/show. Duplicate / Lock / Delete live ONLY in the
  /// selected-layer action bar (M7).
  Widget _buildLayersContent() {
    if (_page.layers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
            'No layers yet. Add text, a photo, or a shape from the rail below.',
            style: TextStyle(color: _subColor)),
      );
    }
    final reversed = _page.layers.reversed.toList();
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: reversed.length,
      onReorder: (oldIndex, newIndex) {
        if (oldIndex < 0 || oldIndex >= reversed.length) return;
        final dragged = reversed[oldIndex];
        if (dragged.isCanvasBackground) return;
        if (newIndex > oldIndex) newIndex -= 1;
        final total = _page.layers.length;
        final fromArr = total - 1 - oldIndex;
        var toArr = total - 1 - newIndex;
        final minArr =
            _page.layers.isNotEmpty && _page.layers.first.isCanvasBackground
                ? 1
                : 0;
        toArr = toArr.clamp(minArr, total - 1);
        if (fromArr == toArr) return;
        _pushUndoSnapshot();
        setState(() {
          final item = _page.layers.removeAt(fromArr);
          _page.layers.insert(toArr, item);
        });
        _scheduleAutosave();
      },
      itemBuilder: (context, index) {
        final l = reversed[index];
        final isSel = l.id == _selectedLayerId;
        final typeIcon = l.isCanvasBackground
            ? Icons.wallpaper_rounded
            : (l.type == LayerType.text
                ? Icons.title_rounded
                : (l.type == LayerType.image
                    ? Icons.image_outlined
                    : Icons.crop_square_rounded));
        return Container(
          key: ValueKey('layer_row_${l.id}'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 6),
          decoration: BoxDecoration(
            color: isSel ? _amberTintBg : _cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: isSel ? _brandNib : _borderColor,
                width: isSel ? 1.5 : 1),
          ),
          child: Column(
            children: [
              InkWell(
                onTap: () => _selectLayer(l.id),
                child: Row(
                  children: [
                    if (!l.isCanvasBackground)
                      ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.only(
                              right: 6, top: 4, bottom: 4),
                          child: Icon(Icons.drag_indicator_rounded,
                              size: 20, color: _mutedColor),
                        ),
                      ),
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: isSel ? _amberTintBg : _chipBg,
                        borderRadius: BorderRadius.circular(8),
                        border:
                            isSel ? Border.all(color: _amberTintBorder) : null,
                      ),
                      child: Icon(typeIcon,
                          size: 16, color: isSel ? _accentText : _subColor),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.isCanvasBackground
                                ? '${l.name} (Fixed Canvas BG)'
                                : l.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${(l.opacity * 100).round()}% · ${l.blendMode.name} · ${l.width.round()}×${l.height.round()}${l.backgroundRemovedPath != null ? ' · BG Removed' : ''}${l.enhancedPath != null ? ' · Enhanced' : ''}',
                            style: TextStyle(fontSize: 12, color: _subColor),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              // Wrap (not Row): nine 40px targets no longer fit one line on
              // narrow phones, so extra icons flow to a second line instead
              // of overflowing. All actions stay visible; nothing is hidden
              // behind an overflow menu.
              Wrap(
                alignment: WrapAlignment.start,
                spacing: 2,
                children: [
                  if (!(l.locked && l.isCanvasBackground))
                    _compactLayerIcon(Icons.edit_outlined, 'Rename Layer',
                        () => _renameLayerDialog(l)),
                  if (l.type == LayerType.image &&
                      !(l.locked && l.isCanvasBackground))
                    _compactLayerIcon(
                      Icons.swap_horiz_rounded,
                      'Replace Image',
                      () => _replaceLayerImageKeepingConfig(l),
                      color: _accentText,
                    ),
                  _compactLayerIcon(
                    l.visible
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    l.visible ? 'Hide' : 'Show',
                    () {
                      setState(() => l.visible = !l.visible);
                      _scheduleAutosave();
                    },
                  ),
                  // Round-3: one-tap z-order (same list the drag
                  // handle reorders). Up in this list = toward the
                  // front of the canvas.
                  if (!l.isCanvasBackground) ...[
                    _compactLayerIcon(
                      Icons.arrow_upward_rounded,
                      'Bring forward',
                      () => _moveLayer(l, 1),
                    ),
                    _compactLayerIcon(
                      Icons.arrow_downward_rounded,
                      'Send backward',
                      () => _moveLayer(l, -1),
                    ),
                  ],
                  // Phase 2 (M7): Lock / Delete live ONLY in the
                  // selected-layer action bar — not in the rows.
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  /// Phase 3: the text home sheet (old Tab 0 text branch) — font
  /// picker (M4), size, colour, alignment, Roman→Urdu live
  /// conversion, highlight/stroke, plus the Styles row (M10).
  Widget _buildTextContent(DesignLayer layer) {
    final strokePalette = <Color>[
      const Color(0xFF000000),
      const Color(0xFFFFFFFF),
      _brandNib,
      const Color(0xFFE11D48),
      const Color(0xFF2563EB),
      const Color(0xFF047857),
    ];
    final shadowPalette = <Color>[
      const Color(0x80000000),
      const Color(0xCC000000),
      const Color(0x99FFFFFF),
      const Color(0x99F59E0B),
      const Color(0x991D4ED8),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // New Text panel (deep research §7): 6 sections, Text open by
        // default. The Roman→Urdu panel is the ONE editor — the old
        // second plain field is gone.
        _textSectionHeader(
          index: 0,
          title: 'Text',
          value: layer.text.isEmpty
              ? 'Empty'
              : (layer.text.length > 18
                  ? '${layer.text.substring(0, 18)}…'
                  : layer.text),
        ),
        if (_openTextSections.contains(0)) ...[
          // Roman→Urdu live conversion (3-way toggle: Roman / Urdu /
          // English). In Roman mode the panel reports converted Urdu
          // text; the layer switches to Nastaliq when Urdu is produced.
          // Direction is auto: Urdu written -> right/RTL, English ->
          // left/LTR (Huzaifa's decision, 29 Nov).
          RomanUrduTextPanel(
            key: ValueKey('ru_${layer.id}'),
            initialText: layer.text,
            initialScript:
                layer.isRtl ? RomanUrduScript.urdu : RomanUrduScript.english,
            onTextChanged: (text, script) {
              setState(() {
                layer.text = text;
                final urduWritten = _containsUrdu(text);
                layer.isRtl = script == 'urdu' || urduWritten;
                if (layer.isRtl && layer.fontFamily != 'NotoNastaliqUrdu') {
                  layer.fontFamily = 'NotoNastaliqUrdu';
                  layer.lineHeight = _lineHeightForFont('NotoNastaliqUrdu');
                }
                // Letter Space breaks Urdu joins: force 0 for RTL.
                if (layer.isRtl) layer.letterSpacing = 0;
                _textController.text = text;
              });
              _scheduleAutosave();
            },
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  side: BorderSide(color: _borderColor)),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: layer.text));
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Text copied',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    duration: Duration(seconds: 2),
                  ),
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 19),
              label: const Text('Copy text'),
            ),
          ),
        ],
        const SizedBox(height: 10),
        _textSectionHeader(
          index: 1,
          title: 'Font',
          value: _fontLabelFor(layer.fontFamily),
        ),
        if (_openTextSections.contains(1)) ...[
          SizedBox(
            height: 48,
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  side: BorderSide(color: _borderColor)),
              onPressed: () => _openFontPickerForLayer(layer),
              icon: Icon(Icons.font_download_outlined,
                  size: 19, color: _accentText),
              label: const Text('Change Font'),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _choicePill(
                  label: 'Regular',
                  selected: layer.fontWeight < 550,
                  onTap: () {
                    setState(() => layer.fontWeight = 400);
                    _scheduleAutosave();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choicePill(
                  label: 'SemiBold',
                  selected: layer.fontWeight >= 550 && layer.fontWeight < 680,
                  onTap: () {
                    setState(() => layer.fontWeight = 600);
                    _scheduleAutosave();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choicePill(
                  label: 'Bold',
                  selected: layer.fontWeight >= 680,
                  onTap: () {
                    setState(() => layer.fontWeight = 700);
                    _scheduleAutosave();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Phase 3 (M10): Styles live one tap from the text tools —
          // not buried in More. Applies to the SELECTED layer only.
          SizedBox(
            height: 48,
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  side: BorderSide(color: _borderColor)),
              onPressed: () => unawaited(_openStylesPanel()),
              icon: Icon(Icons.style_outlined, size: 19, color: _accentText),
              label: const Text('Text Styles'),
            ),
          ),
        ],
        _textSectionHeader(
          index: 2,
          title: 'Size',
          value: '${layer.fontSize.round()} pt',
        ),
        if (_openTextSections.contains(2)) ...[
          // Stepper: A− [ 56 ] A+ — step ±2 below 40pt, ±6 above.
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                        side: BorderSide(color: _borderColor)),
                    onPressed: () {
                      final step = layer.fontSize < 40 ? 2.0 : 6.0;
                      setState(() => layer.fontSize =
                          (layer.fontSize - step).clamp(12.0, 200.0));
                      _scheduleAutosave();
                    },
                    child: const Text('A−'),
                  ),
                ),
                SizedBox(
                  width: 64,
                  child: Text(
                    '${layer.fontSize.round()} pt',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: _textColor),
                  ),
                ),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                        side: BorderSide(color: _borderColor)),
                    onPressed: () {
                      final step = layer.fontSize < 40 ? 2.0 : 6.0;
                      setState(() => layer.fontSize =
                          (layer.fontSize + step).clamp(12.0, 200.0));
                      _scheduleAutosave();
                    },
                    child: const Text('A+'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Presets S/M/L/XL, scaled by canvas width / 1080.
          Row(
            children: [
              Expanded(
                child: _choicePill(
                  label: 'S',
                  selected:
                      (layer.fontSize / (_page.width / 1080)).round() == 36,
                  onTap: () {
                    setState(() => layer.fontSize =
                        (36 * (_page.width / 1080)).clamp(12.0, 200.0));
                    _scheduleAutosave();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choicePill(
                  label: 'M',
                  selected:
                      (layer.fontSize / (_page.width / 1080)).round() == 56,
                  onTap: () {
                    setState(() => layer.fontSize =
                        (56 * (_page.width / 1080)).clamp(12.0, 200.0));
                    _scheduleAutosave();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choicePill(
                  label: 'L',
                  selected:
                      (layer.fontSize / (_page.width / 1080)).round() == 80,
                  onTap: () {
                    setState(() => layer.fontSize =
                        (80 * (_page.width / 1080)).clamp(12.0, 200.0));
                    _scheduleAutosave();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choicePill(
                  label: 'XL',
                  selected:
                      (layer.fontSize / (_page.width / 1080)).round() == 120,
                  onTap: () {
                    setState(() => layer.fontSize =
                        (120 * (_page.width / 1080)).clamp(12.0, 200.0));
                    _scheduleAutosave();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _SliderRow(
            'Size',
            layer.fontSize,
            12,
            120,
            (v) => _liveLayerChange(() => layer.fontSize = v),
            onChangeEnd: (_) => _endLiveLayerChange(),
            allowCustomInput: true,
            inputMin: 12,
            inputMax: 200,
            numberBoxKey: ValueKey('num_Size_${_selectedLayerId ?? 'page'}'),
            detents: <double>[36, 56, 80, 120]
                .map((s) =>
                    (s * (_page.width / 1080)).clamp(12.0, 120.0).toDouble())
                .toList(),
          ),
          // Letter Space breaks Urdu joins: LTR layers only.
          if (!layer.isRtl)
            _SliderRow(
              'Letter Space',
              layer.letterSpacing,
              -2,
              24,
              (v) => _liveLayerChange(() => layer.letterSpacing = v),
              onChangeEnd: (_) => _endLiveLayerChange(),
              detents: const <double>[0],
            ),
          // Line Height (round-3 pro posters, research §3 + §8 #7):
          // Nastaliq is tall and needs ~2.3, tight display type wants
          // ~1.0 — templates rely on it, and the font picker only
          // sets a per-font default. Shown for RTL too: this is the
          // control that makes Arabic calligraphy readable.
          _SliderRow(
            'Line Height',
            layer.lineHeight,
            0.8,
            3.0,
            (v) => _liveLayerChange(() => layer.lineHeight = v),
            onChangeEnd: (_) => _endLiveLayerChange(),
            detents: <double>[_lineHeightForFont(layer.fontFamily)],
          ),
        ],
        _textSectionHeader(
          index: 3,
          title: 'Align & Direction',
          value: '${_alignLabel(layer)} · ${layer.isRtl ? 'RTL' : 'LTR'}',
        ),
        if (_openTextSections.contains(3)) ...[
          Row(
            children: [
              Expanded(
                child: _textAlignBtn(
                  Icons.format_align_left_rounded,
                  'Left',
                  (layer.textAlign ??
                          (layer.isRtl ? TextAlign.right : TextAlign.left)) ==
                      TextAlign.left,
                  () {
                    setState(() => layer.textAlign = TextAlign.left);
                    _scheduleAutosave();
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _textAlignBtn(
                  Icons.format_align_center_rounded,
                  'Centre',
                  layer.textAlign == TextAlign.center,
                  () {
                    setState(() => layer.textAlign = TextAlign.center);
                    _scheduleAutosave();
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _textAlignBtn(
                  Icons.format_align_right_rounded,
                  'Right',
                  (layer.textAlign ??
                          (layer.isRtl ? TextAlign.right : TextAlign.left)) ==
                      TextAlign.right,
                  () {
                    setState(() => layer.textAlign = TextAlign.right);
                    _scheduleAutosave();
                  },
                ),
              ),
              // Justify is hidden for RTL (it stretches Urdu joins).
              if (!layer.isRtl) ...[
                const SizedBox(width: 6),
                Expanded(
                  child: _textAlignBtn(
                    Icons.format_align_justify_rounded,
                    'Justify',
                    layer.textAlign == TextAlign.justify,
                    () {
                      setState(() => layer.textAlign = TextAlign.justify);
                      _scheduleAutosave();
                    },
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 16, color: _subColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  layer.isRtl
                      ? 'Direction: Right to left (auto — Urdu detected)'
                      : 'Direction: Left to right (auto)',
                  style: TextStyle(fontSize: 12.5, color: _subColor),
                ),
              ),
            ],
          ),
        ],
        _textSectionHeader(
          index: 4,
          title: 'Colour',
          value: _textColorName(layer.textColor),
        ),
        if (_openTextSections.contains(4)) ...[
          Text('Text',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 0,
            children: [
              const Color(0xFFFFFFFF),
              _amber,
              const Color(0xFF0F172A),
              const Color(0xFF10B981),
              const Color(0xFFE11D48),
              const Color(0xFF2563EB),
            ].map((c) {
              return _textSwatch(
                color: c,
                selected: layer.textColor.value == c.value,
                onTap: () {
                  setState(() => layer.textColor = c);
                  _scheduleAutosave();
                },
              );
            }).toList(),
          ),
          SizedBox(
            height: 48,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.centerLeft,
              ),
              onPressed: () =>
                  setState(() => _textColorMoreOpen = !_textColorMoreOpen),
              icon: Icon(
                _textColorMoreOpen
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 19,
                color: _accentText,
              ),
              label: Text(
                _textColorMoreOpen ? 'Fewer colours' : 'More colours',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _accentText),
              ),
            ),
          ),
          if (_textColorMoreOpen)
            Wrap(
              spacing: 0,
              children: [
                const Color(0xFFF472B6),
                const Color(0xFF8B5CF6),
                const Color(0xFFF97316),
                const Color(0xFF14B8A6),
                const Color(0xFF78350F),
                const Color(0xFF64748B),
              ].map((c) {
                return _textSwatch(
                  color: c,
                  selected: layer.textColor.value == c.value,
                  onTap: () {
                    setState(() => layer.textColor = c);
                    _scheduleAutosave();
                  },
                );
              }).toList(),
            ),
          const SizedBox(height: 6),
          Text('Highlight',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 0,
            children: [
              Colors.transparent,
              const Color(0xCC000000),
              const Color(0xE6FFFFFF),
              _amber,
              const Color(0xFF047857),
              const Color(0xFFB91C1C),
            ].map((c) {
              return _textSwatch(
                color: c == Colors.transparent ? _chipBg : c,
                selected: layer.textBgColor.value == c.value,
                onTap: () {
                  setState(() => layer.textBgColor = c);
                  _scheduleAutosave();
                },
                child: c == Colors.transparent
                    ? Icon(Icons.block_rounded, size: 15, color: _subColor)
                    : null,
              );
            }).toList(),
          ),
        ],
        _textSectionHeader(
          index: 5,
          title: 'Effects',
          value: _effectsSummary(layer),
        ),
        if (_openTextSections.contains(5)) ...[
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: Text('Stroke',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _textColor)),
                ),
                Switch(
                  value: layer.textStrokeWidth > 0.05,
                  activeColor: _amber,
                  onChanged: (on) {
                    setState(() {
                      layer.textStrokeWidth = on ? 3.0 : 0.0;
                    });
                    _scheduleAutosave();
                  },
                ),
              ],
            ),
          ),
          if (layer.textStrokeWidth > 0.05) ...[
            _SliderRow(
              'Stroke Width',
              layer.textStrokeWidth,
              0,
              16,
              (v) => _liveLayerChange(() => layer.textStrokeWidth = v),
              onChangeEnd: (_) => _endLiveLayerChange(),
              detents: const <double>[0],
            ),
            Wrap(
              spacing: 0,
              children: strokePalette.map((c) {
                return _textSwatch(
                  color: c,
                  selected: layer.textStrokeColor.value == c.value,
                  onTap: () {
                    setState(() {
                      layer.textStrokeColor = c;
                      if (layer.textStrokeWidth <= 0.05) {
                        layer.textStrokeWidth = 3.0;
                      }
                    });
                    _scheduleAutosave();
                  },
                );
              }).toList(),
            ),
          ],
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: Text('Shadow',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _textColor)),
                ),
                Switch(
                  value: layer.textShadowBlur > 0.05 ||
                      layer.textShadowOffsetX.abs() > 0.1 ||
                      layer.textShadowOffsetY.abs() > 0.1,
                  activeColor: _amber,
                  onChanged: (on) {
                    setState(() {
                      if (on) {
                        layer.textShadowBlur = 8.0;
                        layer.textShadowOffsetY = 3.0;
                      } else {
                        layer.textShadowBlur = 0.0;
                        layer.textShadowOffsetX = 0.0;
                        layer.textShadowOffsetY = 0.0;
                      }
                    });
                    _scheduleAutosave();
                  },
                ),
              ],
            ),
          ),
          if (layer.textShadowBlur > 0.05 ||
              layer.textShadowOffsetX.abs() > 0.1 ||
              layer.textShadowOffsetY.abs() > 0.1) ...[
            _SliderRow(
              'Shadow Blur',
              layer.textShadowBlur,
              0,
              24,
              (v) => _liveLayerChange(() => layer.textShadowBlur = v),
              onChangeEnd: (_) => _endLiveLayerChange(),
              detents: const <double>[0],
            ),
            _SliderRow(
              'Offset X',
              layer.textShadowOffsetX,
              -20,
              20,
              (v) => _liveLayerChange(() => layer.textShadowOffsetX = v),
              onChangeEnd: (_) => _endLiveLayerChange(),
              detents: const <double>[0],
            ),
            _SliderRow(
              'Offset Y',
              layer.textShadowOffsetY,
              -20,
              20,
              (v) => _liveLayerChange(() => layer.textShadowOffsetY = v),
              onChangeEnd: (_) => _endLiveLayerChange(),
              detents: const <double>[0],
            ),
            Wrap(
              spacing: 0,
              children: shadowPalette.map((c) {
                return _textSwatch(
                  color: c.withOpacity(1.0),
                  selected: layer.textShadowColor.value == c.value,
                  onTap: () {
                    setState(() {
                      layer.textShadowColor = c;
                      if (layer.textShadowBlur <= 0.05 &&
                          layer.textShadowOffsetX.abs() < 0.1 &&
                          layer.textShadowOffsetY.abs() < 0.1) {
                        layer.textShadowBlur = 8.0;
                        layer.textShadowOffsetY = 3.0;
                      }
                    });
                    _scheduleAutosave();
                  },
                );
              }).toList(),
            ),
          ],
        ],
      ],
    );
  }

  /// Phase 3: canvas size + background (the old Design tab’s
  /// no-layer branch). The Import button lives in More → Add Photo
  /// now; the size list is the ONE list (M9, kCanvasSizePresets).
  Widget _buildSizeContent() {
    final bgColors = [
      const Color(0xFF191C22),
      const Color(0xFF000000),
      const Color(0xFFFFFFFF),
      const Color(0xFFFAF9F6),
      Colors.transparent,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Canvas Size Presets',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            // Phase 2 (M9): the ONE size list — shared with the Create
            // chooser and the Size sheet.
            ...kCanvasSizePresets,
          ].map((pItem) {
            final sel = (_page.width - pItem.$2).abs() < 2 &&
                (_page.height - pItem.$3).abs() < 2;
            return _choicePill(
              label: pItem.$1,
              selected: sel,
              onTap: () {
                _pushUndoSnapshot();
                setState(() {
                  _page.width = pItem.$2;
                  _page.height = pItem.$3;
                  for (final l in _page.layers) {
                    _clampLayerInPage(l);
                  }
                });
                _scheduleAutosave();
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _ExactNumberBox(
                key: ValueKey('pgw_${_page.id}'),
                value: _page.width,
                min: 200,
                max: 4096,
                labelText: 'Canvas W',
                onChanged: (v) {
                  setState(() => _page.width = v);
                  _scheduleAutosave();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ExactNumberBox(
                key: ValueKey('pgh_${_page.id}'),
                value: _page.height,
                min: 200,
                max: 4096,
                labelText: 'Canvas H',
                onChanged: (v) {
                  setState(() => _page.height = v);
                  _scheduleAutosave();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Canvas Background',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: bgColors.map((c) {
            final sel = _page.backgroundColor.value == c.value;
            return GestureDetector(
              onTap: () {
                setState(() => _page.backgroundColor = c);
                _scheduleAutosave();
              },
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: c == Colors.transparent ? _chipBg : c,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: sel ? _amber : _borderColor,
                    width: sel ? 2.5 : 1.2,
                  ),
                ),
                child: c == Colors.transparent
                    ? Icon(Icons.grid_on_rounded, size: 17, color: _subColor)
                    : (sel
                        ? Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: c.computeLuminance() > 0.5
                                ? Colors.black
                                : Colors.white,
                          )
                        : null),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  /// Photo extras (old Tab 2, working parts only): Remove White BG
  /// + tolerance and the four portrait sliders. The inline presets,
  /// EffectsPanel, AdjustPanel and Enhance button are gone — the
  /// Looks sheet (M1/M2) is the one preset strip + the one Enhance.
  Widget _buildPhotoExtrasContent(DesignLayer targetImg) {
    final isWhiteRemoved = targetImg.filters.removeWhite > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.auto_fix_high_rounded, size: 15, color: _accentText),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                targetImg.isCanvasBackground
                    ? 'Canvas Photo: ${targetImg.name}'
                    : 'Image: ${targetImg.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    color: _accentText,
                    fontWeight: FontWeight.w700),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () async {
                await _runWithSavingHud(
                  savingTitle: 'Resetting Effects...',
                  savedTitle: 'Reset Saved',
                  action: () async {
                    setState(() {
                      targetImg.filters = FilterSettings();
                      targetImg.processedWhiteRemovedBytes = null;
                      targetImg.processedGuillocheBytes = null;
                      targetImg.backgroundRemovedPath = null;
                      targetImg.enhancedPath = null;
                    });
                    await _saveCurrentProject(showToast: false);
                  },
                );
              },
              child: const Text('Reset', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: isWhiteRemoved ? _inkPrimary : _chipBg,
                  foregroundColor: isWhiteRemoved ? _onInkPrimary : _textColor,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () =>
                    _applyWhiteRemoval(targetImg, isWhiteRemoved ? 0.0 : 35.0),
                icon: const Icon(Icons.cleaning_services_outlined, size: 15),
                label: Text(
                  isWhiteRemoved ? 'White BG Off ✓' : 'Remove White BG',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (isWhiteRemoved) ...[
          const SizedBox(height: 6),
          _SliderRow(
            'White Tol.',
            targetImg.filters.removeWhite,
            5,
            95,
            (v) => _liveLayerChange(() => targetImg.filters.removeWhite = v),
            // L1/L2: the drag ends here — preview quality off, then the
            // expensive white-removal runs (it setStates itself).
            onChangeEnd: (v) {
              _canvasPreviewQuality.value = false;
              _applyWhiteRemoval(targetImg, v);
            },
          ),
        ],
        const SizedBox(height: 10),
        _SliderRow(
          'Portrait Blur V3',
          targetImg.filters.portraitBlur,
          0,
          100,
          (v) => _liveLayerChange(() => targetImg.filters.portraitBlur = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0],
        ),
        _SliderRow(
          'Soft Glow',
          targetImg.filters.softGlow,
          0,
          100,
          (v) => _liveLayerChange(() => targetImg.filters.softGlow = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0],
        ),
        _SliderRow(
          'Pink Haze',
          targetImg.filters.rosyTint,
          0,
          100,
          (v) => _liveLayerChange(() => targetImg.filters.rosyTint = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0],
        ),
        _SliderRow(
          'Skin Smooth',
          targetImg.filters.skinSmooth,
          0,
          100,
          (v) => _liveLayerChange(() => targetImg.filters.skinSmooth = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0],
        ),
      ],
    );
  }

  /// Phase 3: the transform home (old Tab 1). Opacity, Rotation,
  /// Align and the image/shape controls stay visible; the advanced
  /// bits (H5: exact size, 12 blend modes, Nudge) sit behind an
  /// "Advanced" disclosure in the same panel.
  Widget _buildOverlayContent(DesignLayer? layer) {
    if (layer == null) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          'Tap any layer on the canvas to adjust exact Size, Opacity, Blend Mode, Rotation, or Nudge.',
          style: TextStyle(color: _subColor, fontSize: 13),
        ),
      );
    }
    final blends = [
      BlendMode.srcOver,
      BlendMode.multiply,
      BlendMode.screen,
      BlendMode.overlay,
      BlendMode.softLight,
      BlendMode.hardLight,
      BlendMode.darken,
      BlendMode.lighten,
      BlendMode.colorDodge,
      BlendMode.colorBurn,
      BlendMode.difference,
      BlendMode.exclusion,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (layer.type == LayerType.image && layer.localImagePath != null) ...[
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _borderColor),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => _rotateSelectedImage90(layer),
                  icon:
                      const Icon(Icons.rotate_90_degrees_cw_rounded, size: 17),
                  label: const Text('Rotate 90°',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _inkPrimary,
                    foregroundColor: _onInkPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => _cropSelectedImage(layer),
                  icon:
                      Icon(Icons.crop_rounded, size: 17, color: _brandNibOnInk),
                  label: const Text('Crop Image',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildFlipRow(layer),
          const SizedBox(height: 10),
        ],
        if (layer.type == LayerType.image) _buildImageControls(layer),
        if (layer.type == LayerType.shape) _buildShapeControls(layer),
        _SliderRow(
          'Opacity',
          layer.opacity,
          0.0,
          1.0,
          (v) => _liveLayerChange(() => layer.opacity = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[1.0],
        ),
        _SliderRow(
          'Rotation',
          layer.rotation,
          -180.0,
          180.0,
          (v) => _liveLayerChange(() => layer.rotation = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0.0],
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _inputBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Align Layer on Canvas',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _subColor)),
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        layer.x = (_page.width - layer.width) / 2;
                        layer.y = (_page.height - layer.height) / 2;
                        _clampLayerInPage(layer);
                      });
                      _scheduleAutosave();
                    },
                    child: Text('Center Both',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _accentText)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _canvasAlignBtn(
                        Icons.align_horizontal_left_rounded, 'Left', () {
                      setState(() {
                        layer.x = 0;
                        _clampLayerInPage(layer);
                      });
                      _scheduleAutosave();
                    }),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _canvasAlignBtn(
                        Icons.align_horizontal_center_rounded, 'Center', () {
                      setState(() {
                        layer.x = (_page.width - layer.width) / 2;
                        _clampLayerInPage(layer);
                      });
                      _scheduleAutosave();
                    }),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _canvasAlignBtn(
                        Icons.align_horizontal_right_rounded, 'Right', () {
                      setState(() {
                        layer.x = _page.width - layer.width;
                        _clampLayerInPage(layer);
                      });
                      _scheduleAutosave();
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: _canvasAlignBtn(
                        Icons.align_vertical_top_rounded, 'Top', () {
                      setState(() {
                        layer.y = 0;
                        _clampLayerInPage(layer);
                      });
                      _scheduleAutosave();
                    }),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _canvasAlignBtn(
                        Icons.align_vertical_center_rounded, 'Middle', () {
                      setState(() {
                        layer.y = (_page.height - layer.height) / 2;
                        _clampLayerInPage(layer);
                      });
                      _scheduleAutosave();
                    }),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _canvasAlignBtn(
                        Icons.align_vertical_bottom_rounded, 'Bottom', () {
                      setState(() {
                        layer.y = _page.height - layer.height;
                        _clampLayerInPage(layer);
                      });
                      _scheduleAutosave();
                    }),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ExpansionTile(
          title: Text('Advanced',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          children: [
            _buildExactSizeInputs(layer),
            const SizedBox(height: 6),
            Text('Blend Mode',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _subColor)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: blends.map((b) {
                final sel = layer.blendMode == b;
                return _choicePill(
                  label: _blendLabel(b),
                  selected: sel,
                  onTap: () {
                    setState(() => layer.blendMode = b);
                    _scheduleAutosave();
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _inputBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderColor),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Nudge (5px)',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _subColor)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _compactLayerIcon(Icons.arrow_back_rounded, 'Left', () {
                        setState(() {
                          layer.x -= 5;
                          _clampLayerInPage(layer);
                        });
                        _scheduleAutosave();
                      }),
                      _compactLayerIcon(Icons.arrow_upward_rounded, 'Up', () {
                        setState(() {
                          layer.y -= 5;
                          _clampLayerInPage(layer);
                        });
                        _scheduleAutosave();
                      }),
                      _compactLayerIcon(Icons.arrow_downward_rounded, 'Down',
                          () {
                        setState(() {
                          layer.y += 5;
                          _clampLayerInPage(layer);
                        });
                        _scheduleAutosave();
                      }),
                      _compactLayerIcon(Icons.arrow_forward_rounded, 'Right',
                          () {
                        setState(() {
                          layer.x += 5;
                          _clampLayerInPage(layer);
                        });
                        _scheduleAutosave();
                      }),
                      const SizedBox(width: 4),
                      _compactLayerIcon(
                        Icons.center_focus_strong_outlined,
                        'Center on Canvas',
                        () {
                          setState(() {
                            layer.x = (_page.width - layer.width) / 2;
                            layer.y = (_page.height - layer.height) / 2;
                            _clampLayerInPage(layer);
                          });
                          _scheduleAutosave();
                        },
                        color: _accentText,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Image-layer controls from the old Design tab (ratio lock,
  /// scale, corner radius). Flip lives in the overlay section, so
  /// it is not repeated here.
  Widget _buildImageControls(DesignLayer layer) {
    final curScale =
        ((layer.width / (_page.width <= 0 ? 1 : _page.width)) * 100.0)
            .clamp(10.0, 250.0);
    void applyImageScale(double pct) {
      final safePct = pct.clamp(10.0, 250.0);
      final ratio = layer.width / (layer.height <= 0 ? 1.0 : layer.height);
      final nextW = (_page.width * safePct / 100.0).clamp(24.0, 4000.0);
      // L1: same live path as the other sliders — mutate + repaint
      // tick, no setState. The +/- buttons below add their own
      // setState (they are taps, not ticks).
      _liveLayerChange(() {
        layer.width = nextW;
        if (layer.aspectLocked) {
          layer.height =
              (nextW / (ratio <= 0.05 ? 1.0 : ratio)).clamp(24.0, 4000.0);
        }
        _clampLayerInPage(layer);
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: layer.aspectLocked ? _inkPrimary : _chipBg,
                  foregroundColor:
                      layer.aspectLocked ? _onInkPrimary : _textColor,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () {
                  setState(() => layer.aspectLocked = !layer.aspectLocked);
                  _scheduleAutosave();
                },
                icon: Icon(layer.aspectLocked ? Icons.lock : Icons.lock_open,
                    size: 16),
                label: Text(
                    layer.aspectLocked ? 'Ratio Locked' : 'Free Stretch',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
        _SliderRow(
          'Image Scale %',
          curScale,
          10,
          250,
          applyImageScale,
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[100],
        ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _borderColor)),
                onPressed: () {
                  applyImageScale(curScale - 10);
                  setState(() {});
                  _scheduleAutosave();
                },
                child: const Text('− Smaller'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _borderColor)),
                onPressed: () {
                  applyImageScale(curScale + 10);
                  setState(() {});
                  _scheduleAutosave();
                },
                child: const Text('+ Larger'),
              ),
            ),
          ],
        ),
        _SliderRow(
          'Corner Radius',
          layer.borderRadius,
          0,
          160,
          (v) => _liveLayerChange(() => layer.borderRadius = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0],
        ),
      ],
    );
  }

  /// Shape controls from the old Design tab (style, fill, border).
  Widget _buildShapeControls(DesignLayer layer) {
    const shapeTypes = <(String, String)>[
      ('rect', 'Rectangle'),
      ('rounded', 'Rounded'),
      ('circle', 'Circle'),
      ('arrow', 'Arrow'),
      ('double_arrow', '2-Way Arrow'),
      ('line', 'Line'),
      ('triangle', 'Triangle'),
      ('star', 'Star'),
    ];
    final palette = <Color>[
      const Color(0xFF111317),
      const Color(0xFFFFFFFF),
      _amber,
      const Color(0xFF10B981),
      const Color(0xFFE11D48),
      const Color(0xFF2563EB),
      Colors.transparent,
    ];
    // Gradient stops: same palette minus transparent (a transparent
    // stop is legal in JSON but confusing as a picker choice), plus
    // gold for foil gradients (research §2).
    final gradientPalette = <Color>[
      const Color(0xFF111317),
      const Color(0xFFFFFFFF),
      _amber,
      const Color(0xFFD4AF37),
      const Color(0xFF10B981),
      const Color(0xFFE11D48),
      const Color(0xFF2563EB),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Shape Style',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: shapeTypes.map((st) {
            final sel = layer.shapeKind == st.$1;
            return ChoiceChip(
              label: Text(st.$2,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.w600)),
              selected: sel,
              selectedColor: _amberTintBg,
              backgroundColor: _chipBg,
              checkmarkColor: _accentText,
              side: BorderSide(color: sel ? _amberTintBorder : _borderColor),
              labelStyle: TextStyle(color: sel ? _accentText : _textColor),
              onSelected: (_) {
                setState(() => layer.shapeKind = st.$1);
                _scheduleAutosave();
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        _SliderRow(
          'Corner Radius',
          layer.borderRadius,
          0,
          120,
          (v) => _liveLayerChange(() => layer.borderRadius = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0],
        ),
        _SliderRow(
          'Border Width',
          layer.shapeStrokeWidth,
          0,
          20,
          (v) => _liveLayerChange(() => layer.shapeStrokeWidth = v),
          onChangeEnd: (_) => _endLiveLayerChange(),
          detents: const <double>[0],
        ),
        const SizedBox(height: 6),
        Text('Fill Color',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          children: palette.map((c) {
            final sel = layer.textColor.value == c.value;
            return GestureDetector(
              onTap: () {
                setState(() {
                  layer.textColor = c;
                  // Gradient on: the fill colour is the gradient's
                  // start stop (and the solid fallback when off).
                  if (layer.hasShapeGradient) {
                    layer.shapeGradientColors[0] = c;
                  }
                });
                _scheduleAutosave();
              },
              child: Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: c == Colors.transparent ? _chipBg : c,
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: sel ? _amber : _borderColor, width: sel ? 3 : 1.2),
                ),
                child: c == Colors.transparent
                    ? Icon(Icons.block_rounded, size: 15, color: _subColor)
                    : null,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        // Round-3 pro posters (research §8 #1): gradient fill.
        // Professional backgrounds, gold foil, glows and scrims are
        // gradients — never one flat colour. Two stops are editable
        // here; the server parser may emit a third stop, which is
        // kept and painted (only stops 1–2 are edited in the UI).
        // Fill Color above sets the start stop while this is on.
        SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: Text('Gradient Fill',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: _textColor)),
              ),
              Switch(
                value: layer.hasShapeGradient,
                activeColor: _amber,
                onChanged: (on) {
                  setState(() {
                    if (on) {
                      final start = layer.textColor.alpha > 0
                          ? layer.textColor
                          : _amber;
                      layer.shapeGradientColors = [start, Colors.white];
                    } else {
                      layer.shapeGradientColors = [];
                    }
                  });
                  _scheduleAutosave();
                },
              ),
            ],
          ),
        ),
        if (layer.hasShapeGradient) ...[
          Text('Gradient Start',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _subColor)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            children: gradientPalette
                .map((c) => _gradientStopSwatch(layer, c, 0))
                .toList(),
          ),
          const SizedBox(height: 10),
          Text('Gradient End',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _subColor)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            children: gradientPalette
                .map((c) => _gradientStopSwatch(layer, c, 1))
                .toList(),
          ),
          const SizedBox(height: 10),
          Text('Gradient Direction',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _subColor)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ('vertical', 'Vertical'),
              ('horizontal', 'Horizontal'),
              ('diagonal', 'Diagonal'),
            ].map((d) {
              return _choicePill(
                label: d.$2,
                selected: layer.shapeGradientDirection == d.$1,
                onTap: () {
                  setState(() => layer.shapeGradientDirection = d.$1);
                  _scheduleAutosave();
                },
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 10),
        Text('Border Color',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: _subColor)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          children: palette.map((c) {
            final sel = layer.shapeStrokeColor.value == c.value;
            return GestureDetector(
              onTap: () {
                setState(() {
                  layer.shapeStrokeColor = c;
                  if (c == Colors.transparent) {
                    layer.shapeStrokeWidth = 0;
                  } else if (layer.shapeStrokeWidth <= 0) {
                    layer.shapeStrokeWidth = 3;
                  }
                });
                _scheduleAutosave();
              },
              child: Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: c == Colors.transparent ? _chipBg : c,
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: sel ? _amber : _borderColor, width: sel ? 3 : 1.2),
                ),
                child: c == Colors.transparent
                    ? Icon(Icons.block_rounded, size: 15, color: _subColor)
                    : null,
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  /// Option A: floating layer pill (Canva pattern). Shown over the
  /// canvas while the sheet is at peek and a layer is selected. Edit
  /// opens the sheet at half with the layer's panel; the other three
  /// act directly.
  Widget _buildFloatingLayerPill(DesignLayer layer) {
    Widget pillBtn(IconData icon, String label, VoidCallback onTap,
        {Color? color}) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color ?? _textColor),
              const SizedBox(width: 4),
              Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: color ?? _textColor)),
            ],
          ),
        ),
      );
    }

    return Material(
      elevation: 6,
      shadowColor: Colors.black.withOpacity(0.28),
      borderRadius: BorderRadius.circular(999),
      color: _panelBg,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Quick Fill (29 Nov 2026, Huzaifa): the ONLY Fill entry
            // — inside the Studio, for the current page. Amber so
            // the shopkeeper finds it at a glance.
            pillBtn(Icons.edit_note_rounded, 'Fill',
                () => unawaited(_openQuickFillSheet()),
                color: _amber),
            pillBtn(Icons.edit_outlined, 'Edit', () {
              final kind = _panelKindForLayer(layer);
              if (kind != null) _showPanel(kind);
            }),
            pillBtn(Icons.copy_rounded, 'Duplicate', _duplicateSelectedLayer),
            if (!layer.isCanvasBackground)
              pillBtn(
                layer.locked
                    ? Icons.lock_outline_rounded
                    : Icons.lock_open_rounded,
                layer.locked ? 'Unlock' : 'Lock',
                () {
                  _pushUndoSnapshot(
                      label: layer.locked ? 'Unlock layer' : 'Lock layer');
                  setState(() => layer.locked = !layer.locked);
                  _scheduleAutosave();
                },
              ),
            if (!layer.isCanvasBackground)
              pillBtn(Icons.delete_outline_rounded, 'Delete',
                  () => unawaited(_deleteSelectedLayer()),
                  color: Colors.redAccent),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectedLayerActionBar(DesignLayer layer) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: _inputBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderColor),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              layer.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w700, color: _textColor),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: _duplicateSelectedLayer,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 12),
              decoration: BoxDecoration(
                color: _chipBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.copy_rounded, size: 13.5, color: _textColor),
                  const SizedBox(width: 4),
                  Text('Duplicate',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _textColor)),
                ],
              ),
            ),
          ),
          if (!layer.isCanvasBackground) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: () {
                _pushUndoSnapshot(
                    label: layer.locked ? 'Unlock layer' : 'Lock layer');
                setState(() => layer.locked = !layer.locked);
                _scheduleAutosave();
              },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 12),
                decoration: BoxDecoration(
                  color: _chipBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                        layer.locked
                            ? Icons.lock_outline_rounded
                            : Icons.lock_open_rounded,
                        size: 13.5,
                        color: _textColor),
                    const SizedBox(width: 4),
                    Text(layer.locked ? 'Unlock' : 'Lock',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _textColor)),
                  ],
                ),
              ),
            ),
          ],
          if (!layer.isCanvasBackground) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: _deleteSelectedLayer,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.redAccent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.redAccent.withOpacity(0.32)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline_rounded,
                        size: 13.5, color: Colors.redAccent),
                    SizedBox(width: 4),
                    Text('Delete',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.redAccent)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Flip H/V row, shared by the overlay section and the image
  /// controls. (H3)
  Widget _buildFlipRow(DesignLayer layer) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                side: BorderSide(color: layer.flipX ? _amber : _borderColor)),
            onPressed: () {
              setState(() => layer.flipX = !layer.flipX);
              _scheduleAutosave();
            },
            icon: const Icon(Icons.flip_rounded, size: 16),
            label: const Text('Flip H'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                side: BorderSide(color: layer.flipY ? _amber : _borderColor)),
            onPressed: () {
              setState(() => layer.flipY = !layer.flipY);
              _scheduleAutosave();
            },
            icon: const Icon(Icons.flip_camera_android_rounded, size: 16),
            label: const Text('Flip V'),
          ),
        ),
      ],
    );
  }

  Widget _choicePill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    String? fontFamily,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? _amberTintBg : _chipBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? _amberTintBorder : _borderColor),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontFamily: fontFamily,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? _accentText : _textColor,
          ),
        ),
      ),
    );
  }

  Widget _canvasAlignBtn(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _borderColor),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: _accentText),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _textColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _textAlignBtn(
      IconData icon, String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? _amberTintBg : _inputBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? _amberTintBorder : _borderColor),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: selected ? _accentText : _subColor),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? _accentText : _textColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Round-3: one gradient-stop swatch for a shape layer. Tapping
  /// sets stop [stopIndex] (0 = start, 1 = end); the start stop also
  /// updates the solid fill colour, so turning the gradient off
  /// keeps the same base colour.
  Widget _gradientStopSwatch(DesignLayer layer, Color c, int stopIndex) {
    final colors = layer.shapeGradientColors;
    final selected =
        stopIndex < colors.length && colors[stopIndex].value == c.value;
    return GestureDetector(
      onTap: () {
        setState(() {
          final next = List<Color>.from(layer.shapeGradientColors);
          while (next.length <= stopIndex) {
            next.add(Colors.white);
          }
          next[stopIndex] = c;
          layer.shapeGradientColors = next;
          if (stopIndex == 0) layer.textColor = c;
        });
        _scheduleAutosave();
      },
      child: Container(
        width: 30,
        height: 30,
        margin: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: c,
          shape: BoxShape.circle,
          border: Border.all(
              color: selected ? _amber : _borderColor,
              width: selected ? 3 : 1.2),
        ),
      ),
    );
  }

  Widget _compactLayerIcon(IconData icon, String tooltip, VoidCallback onTap,
      {Color? color}) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Icon(icon, size: 18, color: color ?? _subColor),
        ),
      ),
    );
  }

  Widget _buildExactSizeInputs(DesignLayer layer) {
    return Row(
      children: [
        Expanded(
          child: _ExactNumberBox(
            key: ValueKey('w_${layer.id}'),
            value: layer.width,
            min: 1.0,
            max: 20000.0,
            labelText: 'Width (px)',
            onChanged: (nextW) {
              setState(() {
                if (layer.type == LayerType.image &&
                    layer.aspectLocked &&
                    layer.width > 0 &&
                    layer.height > 0) {
                  final ratio = layer.width / layer.height;
                  layer.height = (nextW / ratio).clamp(1.0, 20000.0);
                }
                layer.width = nextW;
                _clampLayerInPage(layer);
              });
              _scheduleAutosave();
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ExactNumberBox(
            key: ValueKey('h_${layer.id}'),
            value: layer.height,
            min: 1.0,
            max: 20000.0,
            labelText: 'Height (px)',
            onChanged: (nextH) {
              setState(() {
                if (layer.type == LayerType.image &&
                    layer.aspectLocked &&
                    layer.width > 0 &&
                    layer.height > 0) {
                  final ratio = layer.width / layer.height;
                  layer.width = (nextH * ratio).clamp(1.0, 20000.0);
                }
                layer.height = nextH;
                _clampLayerInPage(layer);
              });
              _scheduleAutosave();
            },
          ),
        ),
      ],
    );
  }

  /// Line height for a font family, from the same table the font picker
  /// uses (Nastaliq 2.3, Gulzar 2.1, Naskh 1.9, ...). One place, so the
  /// old three writers can never disagree again.
  double _lineHeightForFont(String family) {
    for (final f in _availableTextFontOptions()) {
      if (f.$1 == family) return f.$4;
    }
    return 1.4;
  }

  /// Display label for a font family, from the same table the picker
  /// uses (falls back to the family name itself).
  String _fontLabelFor(String family) {
    for (final f in _availableTextFontOptions()) {
      if (f.$1 == family) return f.$2;
    }
    return family;
  }

  /// Effective alignment label for a text layer (explicit alignment,
  /// else the direction default: right for RTL, left for LTR).
  String _alignLabel(DesignLayer layer) {
    final a =
        layer.textAlign ?? (layer.isRtl ? TextAlign.right : TextAlign.left);
    return switch (a) {
      TextAlign.left => 'Left',
      TextAlign.center => 'Centre',
      TextAlign.right => 'Right',
      TextAlign.justify => 'Justify',
      _ => 'Left',
    };
  }

  /// Display name for the 6 text colours.
  static String _textColorName(Color c) {
    return switch (c.value) {
      0xFFFFFFFF => 'White',
      0xFFF59E0B => 'Amber',
      0xFF0F172A => 'Black',
      0xFF10B981 => 'Green',
      0xFFE11D48 => 'Red',
      0xFF2563EB => 'Blue',
      _ => 'Custom',
    };
  }

  /// Effects section header value, e.g. "Stroke Off · Shadow Off".
  static String _effectsSummary(DesignLayer layer) {
    final stroke = layer.textStrokeWidth > 0.05
        ? 'Stroke ${layer.textStrokeWidth.round()}'
        : 'Stroke Off';
    final shadowOn = layer.textShadowBlur > 0.05 ||
        layer.textShadowOffsetX.abs() > 0.1 ||
        layer.textShadowOffsetY.abs() > 0.1;
    return '$stroke · ${shadowOn ? 'Shadow On' : 'Shadow Off'}';
  }

  /// New Text panel section header (48px): title, current value on the
  /// right, chevron. Tapping toggles the section in [_openTextSections].
  Widget _textSectionHeader({
    required int index,
    required String title,
    required String value,
  }) {
    final open = _openTextSections.contains(index);
    return InkWell(
      onTap: () => setState(() {
        if (open) {
          _openTextSections.remove(index);
        } else {
          _openTextSections.add(index);
        }
      }),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            Text(title,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _textColor)),
            const Spacer(),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _subColor)),
            const SizedBox(width: 4),
            Icon(
              open
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: _subColor,
            ),
          ],
        ),
      ),
    );
  }

  /// New Text panel colour swatch: 48px hit area around a 30px dot, so
  /// the touch target is thumb-sized even though the dot is small.
  Widget _textSwatch({
    required Color color,
    required bool selected,
    required VoidCallback onTap,
    Widget? child,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? _amber : _borderColor,
                width: selected ? 3 : 1.2,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  /// Thumbnail of an image layer for the Quick Fill surfaces (full
  /// view + half-sheet), built from the layer's live data — best
  /// available image first (background-removed / enhanced / processed
  /// / local file), with the layer's colour filter applied.
  Widget _quickFillLayerThumb(DesignLayer l) {
    Widget? thumb;
    if (l.backgroundRemovedPath != null &&
        File(l.backgroundRemovedPath!).existsSync()) {
      thumb = Image.file(File(l.backgroundRemovedPath!),
          fit: BoxFit.contain, cacheWidth: 192, cacheHeight: 192);
    } else if (l.enhancedPath != null && File(l.enhancedPath!).existsSync()) {
      thumb = Image.file(File(l.enhancedPath!),
          fit: BoxFit.contain, cacheWidth: 192, cacheHeight: 192);
    } else if (l.filters.guilloche && l.processedGuillocheBytes != null) {
      thumb = Image.memory(l.processedGuillocheBytes!,
          fit: BoxFit.contain, cacheWidth: 192, cacheHeight: 192);
    } else if (l.processedWhiteRemovedBytes != null) {
      thumb = Image.memory(l.processedWhiteRemovedBytes!,
          fit: BoxFit.contain, cacheWidth: 192, cacheHeight: 192);
    } else if (l.localImagePath != null &&
        File(l.localImagePath!).existsSync()) {
      thumb = Image.file(File(l.localImagePath!),
          fit: BoxFit.contain, cacheWidth: 192, cacheHeight: 192);
    }
    if (thumb == null) {
      return Icon(Icons.image_outlined, color: _mutedColor);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColorFiltered(
        colorFilter: buildLayerColorFilter(l.filters),
        child: thumb,
      ),
    );
  }

  Future<void> _loadBusinessTemplate(String kind) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    late DesignProject tpl;
    if (kind == 'cash_memo') {
      tpl = DesignProject(
        id: 'tpl_bill_$now',
        name: 'Cash Memo / Bill (رسید)',
        updatedAt: now,
        pages: [
          DocumentPage(
            id: 'pg_bill_$now',
            title: 'Cash Memo A4',
            width: 992,
            height: 1403,
            backgroundColor: Colors.white,
            layers: [
              DesignLayer(
                id: 'bill_hdr_$now',
                name: 'Header Banner',
                type: LayerType.shape,
                x: 48,
                y: 48,
                width: 896,
                height: 170,
                textColor: const Color(0xFF0F172A),
                borderRadius: 16,
              ),
              DesignLayer(
                id: 'bill_shop_en_$now',
                name: 'Shop Name (English)',
                type: LayerType.text,
                x: 78,
                y: 78,
                width: 430,
                height: 110,
                text: 'AL-NOOR TRADERS\nWHOLESALE & PRINT HOUSE',
                fontFamily: 'PlusJakartaSans',
                fontSize: 30,
                fontWeight: 700,
                textAlign: TextAlign.left,
                isRtl: false,
                textColor: Colors.white,
                lineHeight: 1.3,
              ),
              DesignLayer(
                id: 'bill_shop_ur_$now',
                name: 'Shop Name (Urdu)',
                type: LayerType.text,
                x: 515,
                y: 70,
                width: 400,
                height: 125,
                text: 'النور ٹریڈرز اینڈ پرنٹرز\nکیش میمو / بل رسید',
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 28,
                fontWeight: 700,
                textAlign: TextAlign.right,
                isRtl: true,
                textColor: const Color(0xFFFBBF24),
                lineHeight: 1.95,
              ),
              DesignLayer(
                id: 'bill_meta_$now',
                name: 'Bill No & Date',
                type: LayerType.text,
                x: 56,
                y: 248,
                width: 880,
                height: 76,
                text:
                    'Bill No: #INV-1042      Date: 17 Nov 2025      Ph: 0300-1234567',
                fontFamily: 'PlusJakartaSans',
                fontSize: 22,
                fontWeight: 600,
                textAlign: TextAlign.left,
                isRtl: false,
                textColor: const Color(0xFF334155),
                textBgColor: const Color(0xFFF8FAFC),
              ),
              DesignLayer(
                id: 'bill_cust_$now',
                name: 'Customer Name (نام خریدار)',
                type: LayerType.text,
                x: 56,
                y: 344,
                width: 880,
                height: 92,
                text: 'نام خریدار: محمد بلال صاحب  |  Lahore Cantt',
                fontFamily: 'NotoNaskhArabic',
                fontSize: 27,
                fontWeight: 700,
                textAlign: TextAlign.right,
                isRtl: true,
                textColor: const Color(0xFF0F172A),
                textBgColor: const Color(0xFFFFFBEB),
                lineHeight: 1.65,
              ),
              DesignLayer(
                id: 'bill_items_$now',
                name: 'Items List (تفصیل اشیاء)',
                type: LayerType.text,
                x: 56,
                y: 468,
                width: 880,
                height: 460,
                text:
                    '1. Letterhead Printing (500 Sheets) — Rs. 4,500\n2. Business Rubber Stamp (گول مہر) — Rs. 1,200\n3. Custom Bill Books (10 Books) — Rs. 6,800\n4. Lamination & Binding — Rs. 1,500',
                fontFamily: 'PlusJakartaSans',
                fontSize: 25,
                fontWeight: 500,
                textAlign: TextAlign.left,
                isRtl: false,
                textColor: const Color(0xFF1E293B),
                textBgColor: const Color(0xFFF8FAFC),
                lineHeight: 2.0,
              ),
              DesignLayer(
                id: 'bill_total_$now',
                name: 'Total Amount (کل رقم)',
                type: LayerType.text,
                x: 56,
                y: 965,
                width: 880,
                height: 110,
                text: 'TOTAL PAYABLE / کل رقم:   Rs. 14,000 /-',
                fontFamily: 'PlusJakartaSans',
                fontSize: 33,
                fontWeight: 700,
                textAlign: TextAlign.center,
                isRtl: false,
                textColor: Colors.white,
                textBgColor: const Color(0xFF0F172A),
              ),
            ],
          ),
        ],
      );
    } else if (kind == 'letterhead') {
      tpl = DesignProject(
        id: 'tpl_lh_$now',
        name: 'Official Letterhead (دفتری لیٹر ہیڈ)',
        updatedAt: now,
        pages: [
          DocumentPage(
            id: 'pg_lh_$now',
            title: 'Letterhead A4',
            width: 992,
            height: 1403,
            backgroundColor: const Color(0xFFFAF9F6),
            layers: [
              DesignLayer(
                id: 'lh_bar_$now',
                name: 'Top Accent Stripe',
                type: LayerType.shape,
                x: 0,
                y: 0,
                width: 992,
                height: 22,
                textColor: const Color(0xFFB45309),
              ),
              DesignLayer(
                id: 'lh_en_$now',
                name: 'Company Name (English)',
                type: LayerType.text,
                x: 64,
                y: 66,
                width: 460,
                height: 110,
                text: 'QALAMIX ENTERPRISES\nLegal & Design Consultancy',
                fontFamily: 'PlayfairDisplay',
                fontSize: 34,
                fontWeight: 700,
                textAlign: TextAlign.left,
                isRtl: false,
                textColor: const Color(0xFF0F172A),
                lineHeight: 1.25,
              ),
              DesignLayer(
                id: 'lh_ur_$now',
                name: 'Company Name (Urdu)',
                type: LayerType.text,
                x: 520,
                y: 58,
                width: 408,
                height: 125,
                text: 'قلم انٹرپرائزز\nدفتری و تجارتی مراسلہ',
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 29,
                fontWeight: 700,
                textAlign: TextAlign.right,
                isRtl: true,
                textColor: const Color(0xFF92400E),
                lineHeight: 2.0,
              ),
              DesignLayer(
                id: 'lh_ref_$now',
                name: 'Ref & Date',
                type: LayerType.text,
                x: 64,
                y: 225,
                width: 864,
                height: 55,
                text:
                    'Ref No: QE/2025/084                    Date: 17 / 11 / 2025',
                fontFamily: 'PlusJakartaSans',
                fontSize: 21,
                fontWeight: 600,
                textAlign: TextAlign.left,
                isRtl: false,
                textColor: const Color(0xFF475569),
              ),
              DesignLayer(
                id: 'lh_body_$now',
                name: 'Letter Body (متن تحریر)',
                type: LayerType.text,
                x: 64,
                y: 325,
                width: 864,
                height: 580,
                text:
                    'بخدمت جناب مینیجر صاحب،\n\nگزارش ہے کہ ہمارے ادارے کی جانب سے تمام دستاویزات کی تصدیق مکمل ہو چکی ہے۔ آپ Fill tab سے نام اور تاریخ بدل کر پرنٹ کر سکتے ہیں اور Sign/Seal tab سے مہر شامل کر سکتے ہیں۔\n\nوالسلام',
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 28,
                textAlign: TextAlign.right,
                isRtl: true,
                textColor: const Color(0xFF0F172A),
                lineHeight: 2.3,
              ),
              DesignLayer(
                id: 'lh_ftr_$now',
                name: 'Footer Contact Bar',
                type: LayerType.text,
                x: 64,
                y: 1285,
                width: 864,
                height: 70,
                text:
                    'Office 14, Shahrah-e-Quaid-e-Azam, Lahore · 042-3555-0192',
                fontFamily: 'PlusJakartaSans',
                fontSize: 20,
                fontWeight: 600,
                textAlign: TextAlign.center,
                isRtl: false,
                textColor: const Color(0xFF475569),
                textBgColor: const Color(0xFFF1F5F9),
              ),
            ],
          ),
        ],
      );
    } else {
      tpl = DesignProject(
        id: 'tpl_sanad_$now',
        name: 'Urdu Sanad / Certificate (سند)',
        updatedAt: now,
        pages: [
          DocumentPage(
            id: 'pg_sanad_$now',
            title: 'Certificate 4:3',
            width: 1200,
            height: 900,
            backgroundColor: const Color(0xFFB45309),
            layers: [
              DesignLayer(
                id: 'snd_in_$now',
                name: 'Certificate Paper Card',
                type: LayerType.shape,
                x: 32,
                y: 32,
                width: 1136,
                height: 836,
                textColor: const Color(0xFFFFFDF7),
                borderRadius: 18,
              ),
              DesignLayer(
                id: 'snd_ttl_$now',
                name: 'Certificate Title',
                type: LayerType.text,
                x: 140,
                y: 110,
                width: 920,
                height: 170,
                text:
                    'سندِ اعزاز و امتیازی کارکردگی\nCERTIFICATE OF EXCELLENCE',
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 38,
                fontWeight: 700,
                textAlign: TextAlign.center,
                isRtl: true,
                textColor: const Color(0xFF0F172A),
                lineHeight: 1.9,
              ),
              DesignLayer(
                id: 'snd_rec_$now',
                name: 'Recipient Name (نام)',
                type: LayerType.text,
                x: 180,
                y: 340,
                width: 840,
                height: 120,
                text: 'محمد حمزہ طارق',
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 48,
                fontWeight: 700,
                textAlign: TextAlign.center,
                isRtl: true,
                textColor: const Color(0xFFB45309),
                textBgColor: const Color(0xFFFEF3C7),
                lineHeight: 1.95,
              ),
              DesignLayer(
                id: 'snd_cit_$now',
                name: 'Citation Text (تفصیل)',
                type: LayerType.text,
                x: 130,
                y: 505,
                width: 940,
                height: 165,
                text:
                    'کو سالانہ امتحانات و نصابی سرگرمیوں میں شاندار کارکردگی کا مظاہرہ کرنے پر یہ سندِ اعزاز پیش کی جاتی ہے۔',
                fontFamily: 'NotoNastaliqUrdu',
                fontSize: 28,
                textAlign: TextAlign.center,
                isRtl: true,
                textColor: const Color(0xFF334155),
                lineHeight: 2.2,
              ),
              DesignLayer(
                id: 'snd_ftr_$now',
                name: 'Date & Principal Sign',
                type: LayerType.text,
                x: 120,
                y: 740,
                width: 960,
                height: 70,
                text:
                    'Date: 17 Nov 2025                      Principal Sign & Official Seal',
                fontFamily: 'PlayfairDisplay',
                fontSize: 22,
                fontWeight: 700,
                textAlign: TextAlign.center,
                isRtl: false,
                textColor: const Color(0xFF1E293B),
              ),
            ],
          ),
        ],
      );
    }

    await _runWithSavingHud(
      savingTitle: 'Creating Template...',
      savingSubtitle: tpl.name,
      savedTitle: 'Template Saved',
      savedSubtitle: tpl.name,
      action: () async {
        await LocalProjectStore.instance.saveProject(tpl);
        final all = await LocalProjectStore.instance.loadAllProjects();
        if (!mounted) return;
        setState(() {
          _projects = all;
          _project = tpl;
          _pageIndex = 0;
          _selectedLayerId = null;
          _clearUndoHistory();
        });
        _enterStudio();
      },
    );
  }

  /// Studio pages (29 Nov 2026, Huzaifa): the pages strip above the
  /// canvas is the ONE place to see, switch, add and duplicate pages.
  /// A new page is a blank A4 (992×1403, white) — the same size the
  /// old Docs "Add A4 Page" used. Duplicating clones the page and
  /// gives every layer a fresh id, exactly like the old Docs button.
  void _addStudioPage() {
    _pushUndoSnapshot(label: 'Add page');
    setState(() {
      _project.pages.add(DocumentPage(
        id: 'pg_${DateTime.now().microsecondsSinceEpoch}',
        title: 'Page ${_project.pages.length + 1}',
        width: 992,
        height: 1403,
        backgroundColor: const Color(0xFFFAF9F6),
        layers: [],
      ));
      _pageIndex = _project.pages.length - 1;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
    });
    _scheduleAutosave();
  }

  Future<void> _duplicateStudioPage(int i) async {
    if (i < 0 || i >= _project.pages.length) return;
    _pushUndoSnapshot(label: 'Duplicate page');
    final pg = _project.pages[i];
    final clone = DocumentPage.fromJson(pg.toJson());
    clone.id = 'pg_${DateTime.now().microsecondsSinceEpoch}';
    clone.title = '${pg.title} Copy';
    for (int k = 0; k < clone.layers.length; k++) {
      clone.layers[k].id = 'dup_${DateTime.now().microsecondsSinceEpoch}_$k';
    }
    setState(() {
      _project.pages.insert(i + 1, clone);
      _pageIndex = i + 1;
      _selectedLayerId = null;
    });
    await _runWithSavingHud(
      savingTitle: 'Duplicating Page...',
      savedTitle: 'Page Duplicated',
      savedSubtitle: clone.title,
      action: () async {
        await _rehydrateProjectFilters(_project);
        await _saveCurrentProject(showToast: false);
      },
    );
  }

  void _deleteStudioPage(int i) {
    if (_project.pages.length <= 1) return;
    if (i < 0 || i >= _project.pages.length) return;
    _pushUndoSnapshot(label: 'Delete page');
    setState(() {
      _project.pages.removeAt(i);
      _pageIndex = 0;
      _selectedLayerId = null;
    });
    _scheduleAutosave();
  }

  /// Long-press a page chip in the strip: Duplicate or Delete
  /// (delete only when more than one page exists).
  Future<void> _showPageActionsSheet(int i) async {
    final canDelete = _project.pages.length > 1;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _cardBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: Text('Duplicate Page ${i + 1}'),
              onTap: () => Navigator.pop(ctx, 'duplicate'),
            ),
            if (canDelete)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: Colors.redAccent),
                title: const Text('Delete this page',
                    style: TextStyle(color: Colors.redAccent)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'duplicate') {
      await _duplicateStudioPage(i);
    } else if (choice == 'delete') {
      _deleteStudioPage(i);
    }
  }

  /// Docs view — scanner-only (29 Nov 2026, Huzaifa). The document
  /// scanner card (ML Kit, already wired) plus "My Scans": the scanned
  /// pages of this session, tap one to open it in the scanner sheet.
  /// The business starters moved to the Templates section and the
  /// project's pages list + "Add A4 Page" moved into the Studio
  /// (pages strip) — this view holds no projects and no templates.
  Widget _buildScansView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 18),
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _scannerTealBorder, width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _scannerTealBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _scannerTealBorder),
                    ),
                    child: Icon(Icons.document_scanner_rounded,
                        color: _scannerTeal, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Document Scanner',
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: _textColor),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Scan or upload pages · Live Preview · PDF / JPEG',
                          style: TextStyle(fontSize: 12, color: _subColor),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: _scannerTeal,
                        foregroundColor:
                            _isDark ? const Color(0xFF0A0C0F) : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _openDocumentScannerSheet,
                      icon:
                          const Icon(Icons.document_scanner_outlined, size: 17),
                      label: const Text('Scan',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _accentText,
                        side: BorderSide(color: _amberTintBorder),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _openPdfForEditing,
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                      label: const Text('Edit PDF',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Text('My Scans',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(
          _scannedPages.isEmpty
              ? 'No scans yet — tap Scan to capture a document'
              : '${_scannedPages.length} scanned page(s) · tap one to open it',
          style: TextStyle(fontSize: 12, color: _subColor),
        ),
        const SizedBox(height: 10),
        if (_scannedPages.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _borderColor),
            ),
            child: Row(
              children: [
                Icon(Icons.document_scanner_outlined,
                    color: _subColor, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Your scanned documents will appear here. Scan a page '
                    'above, or open a PDF to edit it.',
                    style:
                        TextStyle(fontSize: 13, color: _subColor, height: 1.5),
                  ),
                ),
              ],
            ),
          )
        else
          ...List.generate(_scannedPages.length, (i) {
            final scan = _scannedPages[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                onTap: () {
                  setState(() => _activeScanIdx = i);
                  _openDocumentScannerSheet();
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _cardBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          scan.previewBytes,
                          width: 40,
                          height: 52,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Scan ${i + 1}',
                              style: const TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${scan.width} × ${scan.height} px',
                              style: TextStyle(fontSize: 12, color: _subColor),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: _subColor),
                    ],
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _shareProjectFile(DesignProject proj) async {
    await _runWithSavingHud(
      savingTitle: 'Preparing Project File...',
      savingSubtitle: proj.name,
      savedTitle: 'Project Ready to Share',
      savedSubtitle: '${proj.pages.length} page(s)',
      action: () async {
        final embedded = <String, String>{};
        for (final pg in proj.pages) {
          for (final l in pg.layers) {
            if (l.type == LayerType.image &&
                l.localImagePath != null &&
                l.localImagePath!.isNotEmpty) {
              final f = File(l.localImagePath!);
              if (f.existsSync() && !embedded.containsKey(l.localImagePath!)) {
                embedded[l.localImagePath!] =
                    base64Encode(await f.readAsBytes());
              }
            }
          }
        }
        final bundle = <String, dynamic>{
          'format': 'qalamix_project_v1',
          'exportedAt': DateTime.now().millisecondsSinceEpoch,
          'project': jsonDecode(proj.encode()),
          'embeddedImages': embedded,
        };
        final safeName = proj.name
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
            .replaceAll(RegExp(r'^-|-$'), '');
        final fileName =
            '${safeName.isEmpty ? "qalamix-project" : safeName}.qalamix.json';
        final tmpDir = await getTemporaryDirectory();
        final outPath = p.join(tmpDir.path, fileName);
        await File(outPath).writeAsString(jsonEncode(bundle));
        await Share.shareXFiles(
          [XFile(outPath)],
          subject: 'Qalamix Project: ${proj.name}',
          text: 'Qalamix Project (${proj.pages.length} page(s))',
        );
      },
    );
  }

  /// Writes a base64 / data-URI image into `qalamix_images/` and returns
  /// the local path. Restored from git history (Phase 1 removed it with
  /// the More-sheet Import entry) — the import helper below needs it.
  Future<String?> _writeBase64ToLocalImage(
      String b64OrDataUri, String prefix) async {
    try {
      var raw = b64OrDataUri.trim();
      var ext = '.png';
      if (raw.startsWith('data:')) {
        final comma = raw.indexOf(',');
        if (comma == -1) return null;
        final header = raw.substring(0, comma).toLowerCase();
        if (header.contains('jpeg') || header.contains('jpg')) ext = '.jpg';
        raw = raw.substring(comma + 1);
      }
      final bytes = base64Decode(raw);
      final docsDir = await getApplicationDocumentsDirectory();
      final imgDir = Directory(p.join(docsDir.path, 'qalamix_images'));
      if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
      final dest = p.join(imgDir.path,
          '${prefix}_${DateTime.now().microsecondsSinceEpoch}$ext');
      await File(dest).writeAsBytes(bytes);
      return dest;
    } catch (_) {
      return null;
    }
  }

  /// Import a `.qalamix.json` project file (Phase 2 integration, plan
  /// R12): restored from git history — the More-sheet entry is gone, so
  /// Projects is its home now (header Import button below).
  Future<void> _importProjectFile() async {
    try {
      String? raw;
      if (Platform.isAndroid) {
        raw = await _mediaChannel.invokeMethod<String>('pickProjectFile');
      }
      if (raw == null || raw.trim().isEmpty) return;

      final imported = await parseImportedProjectBundle(
        raw,
        writeImage: _writeBase64ToLocalImage,
      );

      await _runWithSavingHud(
        savingTitle: 'Importing Project...',
        savingSubtitle: imported.name,
        savedTitle: 'Project Imported',
        savedSubtitle: imported.name,
        action: () async {
          await LocalProjectStore.instance.saveProject(imported);
          final list = await LocalProjectStore.instance.loadAllProjects();
          if (!mounted) return;
          setState(() {
            _projects = list;
            _project = imported;
            _pageIndex = 0;
            _selectedLayerId = null;
            _clearUndoHistory();
          });
          await _rehydrateProjectFilters(imported);
          if (mounted) _enterStudio();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not import project file: $e')),
      );
    }
  }

  String _blendLabel(BlendMode b) {
    switch (b) {
      case BlendMode.srcOver:
        return 'Normal';
      case BlendMode.multiply:
        return 'Multiply';
      case BlendMode.screen:
        return 'Screen';
      case BlendMode.overlay:
        return 'Overlay';
      case BlendMode.softLight:
        return 'Soft Light';
      case BlendMode.hardLight:
        return 'Hard Light';
      case BlendMode.darken:
        return 'Darken';
      case BlendMode.lighten:
        return 'Lighten';
      case BlendMode.colorDodge:
        return 'Color Dodge';
      case BlendMode.colorBurn:
        return 'Color Burn';
      case BlendMode.difference:
        return 'Difference';
      case BlendMode.exclusion:
        return 'Exclusion';
      default:
        return b.name;
    }
  }

  static final List<_PhotoEffectSpec> _photoEffectSpecs = [
    _PhotoEffectSpec(
      id: 'vivid-pinkhaze-silk',
      name: 'Vivid Tone & PinkHaze Warm Silk',
      subtitle: 'Boosts color depth, warmth, and soft lighting.',
      assetPath: 'assets/images/scenic_botanical_sample.jpg',
      filters: FilterSettings(
        brightness: 1.06,
        contrast: 1.14,
        saturate: 1.38,
        sepia: 0.12,
        softGlow: 36,
        rosyTint: 50,
        skinSmooth: 18,
      ),
    ),
    _PhotoEffectSpec(
      id: 'rosy-haze-freckles',
      name: 'Rosy Haze & Freckles Out',
      subtitle: 'Soft rosy tint paired with natural skin clarity.',
      assetPath: 'assets/images/portrait_male_sample.jpg',
      filters: FilterSettings(
        brightness: 1.08,
        contrast: 1.02,
        saturate: 1.14,
        sepia: 0.06,
        softGlow: 30,
        rosyTint: 66,
        skinSmooth: 64,
      ),
    ),
    _PhotoEffectSpec(
      id: 'glow-makeup',
      name: 'Glow Effect with Makeup',
      subtitle: 'Radiant skin smoothing with light styling glow.',
      assetPath: 'assets/images/portrait_male_sample.jpg',
      filters: FilterSettings(
        brightness: 1.09,
        contrast: 1.11,
        saturate: 1.24,
        sepia: 0.06,
        softGlow: 68,
        rosyTint: 40,
        skinSmooth: 56,
      ),
    ),
    _PhotoEffectSpec(
      id: 'portrait-blur-v3',
      name: 'Portrait Blur V3',
      subtitle: 'Softens backgrounds while keeping portraits sharp.',
      assetPath: 'assets/images/portrait_male_sample.jpg',
      filters: FilterSettings(
        brightness: 1.04,
        contrast: 1.12,
        saturate: 1.14,
        sepia: 0.04,
        softGlow: 18,
        rosyTint: 12,
        skinSmooth: 14,
        portraitBlur: 78,
      ),
    ),
    _PhotoEffectSpec(
      id: 'golden-hour-silk',
      name: 'Golden Hour Silk',
      subtitle: 'Sunlit amber highlights & soft nature depth.',
      assetPath: 'assets/images/scenic_botanical_sample.jpg',
      filters: FilterSettings(
        brightness: 1.07,
        contrast: 1.11,
        saturate: 1.26,
        sepia: 0.24,
        softGlow: 42,
        portraitBlur: 26,
      ),
    ),
    _PhotoEffectSpec(
      id: 'soft-peach-cream',
      name: 'Soft Peach Cream',
      subtitle: 'Airy pastel tones with gentle silk softness.',
      assetPath: 'assets/images/scenic_botanical_sample.jpg',
      filters: FilterSettings(
        brightness: 1.10,
        contrast: 0.98,
        saturate: 1.12,
        sepia: 0.14,
        softGlow: 38,
        rosyTint: 34,
        skinSmooth: 48,
      ),
    ),
    _PhotoEffectSpec(
      id: 'editorial-teal-amber',
      name: 'Editorial Teal & Amber',
      subtitle: 'Rich botanical contrast with balanced warm tones.',
      assetPath: 'assets/images/scenic_botanical_sample.jpg',
      filters: FilterSettings(
        brightness: 1.01,
        contrast: 1.20,
        saturate: 1.18,
        sepia: 0.14,
        portraitBlur: 24,
      ),
    ),
    _PhotoEffectSpec(
      id: 'velvet-studio-noir',
      name: 'Velvet Studio Noir',
      subtitle: 'Crisp high-contrast monochrome portrait bokeh.',
      assetPath: 'assets/images/portrait_male_sample.jpg',
      filters: FilterSettings(
        brightness: 1.05,
        contrast: 1.32,
        saturate: 0.0,
        blackAndWhite: true,
        grayscale: 1.0,
        portraitBlur: 36,
      ),
    ),
  ];

  Future<void> _pickCustomPreviewPhotoForEffects() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 85,
    );
    if (picked == null || !mounted) return;
    setState(() => _customEffectPreviewPath = picked.path);
  }

  Future<void> _openProjectWithPhotoEffect(_PhotoEffectSpec spec) async {
    await _runWithSavingHud(
      savingTitle: 'Applying ${spec.name}...',
      savedTitle: 'Studio Ready',
      savedSubtitle: spec.name,
      action: () async {
        final docsDir = await getApplicationDocumentsDirectory();
        final assetsDir = Directory(p.join(docsDir.path, 'qalamix_assets'));
        if (!assetsDir.existsSync()) assetsDir.createSync(recursive: true);

        late final String targetPath;
        if (_customEffectPreviewPath != null &&
            File(_customEffectPreviewPath!).existsSync()) {
          final ext = p.extension(_customEffectPreviewPath!).isEmpty
              ? '.jpg'
              : p.extension(_customEffectPreviewPath!);
          targetPath = p.join(assetsDir.path,
              'fx_${DateTime.now().microsecondsSinceEpoch}$ext');
          await File(_customEffectPreviewPath!).copy(targetPath);
        } else {
          final data = await rootBundle.load(spec.assetPath);
          final bytes = data.buffer.asUint8List();
          targetPath = p.join(assetsDir.path,
              'fx_${spec.id}_${DateTime.now().microsecondsSinceEpoch}.jpg');
          await File(targetPath).writeAsBytes(bytes);
        }

        final now = DateTime.now().millisecondsSinceEpoch;
        final layerId = 'img_${DateTime.now().microsecondsSinceEpoch}';
        final fresh = DesignProject(
          id: 'proj_fx_$now',
          name: spec.name,
          updatedAt: now,
          pages: [
            DocumentPage(
              id: 'page_1',
              title: 'Photo 1',
              width: 900,
              height: 1200,
              backgroundColor: const Color(0xFF111317),
              layers: [
                DesignLayer(
                  id: layerId,
                  name: 'Photo Layer',
                  type: LayerType.image,
                  x: 0,
                  y: 0,
                  width: 900,
                  height: 1200,
                  isCanvasBackground: true,
                  aspectLocked: false,
                  objectFit: BoxFit.cover,
                  localImagePath: targetPath,
                  filters: spec.filters.copy(),
                ),
              ],
            ),
          ],
        );

        await LocalProjectStore.instance.saveProject(fresh);
        final list = await LocalProjectStore.instance.loadAllProjects();
        if (!mounted) return;
        setState(() {
          _projects = list;
          _project = fresh;
          _pageIndex = 0;
          _selectedLayerId = layerId;
          _panelKind = _StudioPanel.advanced;
          _sheetExpanded = true;
          _sheetTall = false;
          _clearUndoHistory();
          _studioEntrySnapshot = (0, fresh.encode());
          _inStudio = true;
        });
      },
    );
  }

  Widget _buildProjectsPhotoEffectsSection() {
    final hasCustom = _customEffectPreviewPath != null &&
        File(_customEffectPreviewPath!).existsSync();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.auto_awesome_rounded, size: 17, color: _brandNib),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Photo & Portrait Effects',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ),
            if (hasCustom)
              TextButton(
                onPressed: () =>
                    setState(() => _customEffectPreviewPath = null),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text('Samples',
                    style: TextStyle(fontSize: 12, color: _subColor)),
              ),
            OutlinedButton.icon(
              onPressed: _pickCustomPreviewPhotoForEffects,
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: _borderColor),
                foregroundColor: _textColor,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: const Size(0, 32),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              icon:
                  Icon(Icons.photo_camera_outlined, size: 14, color: _brandNib),
              label: Text(
                hasCustom ? 'Change Photo' : 'My Photo',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          'Tap any effect card to open Studio with that look ready to adjust & export.',
          style: TextStyle(fontSize: 12, color: _subColor),
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _photoEffectSpecs.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.75,
          ),
          itemBuilder: (context, idx) {
            final spec = _photoEffectSpecs[idx];
            return InkWell(
              onTap: () => _openProjectWithPhotoEffect(spec),
              borderRadius: BorderRadius.circular(12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    buildOpticalFilteredImageWidget(
                      filters: spec.filters,
                      childBuilder: () => hasCustom
                          ? Image.file(
                              File(_customEffectPreviewPath!),
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              cacheWidth: 480,
                              cacheHeight: 480,
                            )
                          : Image.asset(
                              spec.assetPath,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                            ),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        border:
                            Border.all(color: _borderColor.withOpacity(0.5)),
                        borderRadius: BorderRadius.circular(12),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withOpacity(0.28),
                            Colors.black.withOpacity(0.88),
                          ],
                          stops: const [0.42, 0.68, 1.0],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            spec.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            spec.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.82),
                              fontSize: 12,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  /// New-project flow shared by the "New Project" button and the
  /// projects empty-state card.
  Future<void> _createNewProject() async {
    final res = await showNewProjectSheet(context);
    if (!mounted || res == null) return;
    if (res.openPdf) {
      await _openPdfForEditing();
      return;
    }
    final fresh = res.project;
    if (fresh == null) return;
    await _runWithSavingHud(
      savingTitle: 'Creating Project...',
      savingSubtitle: fresh.name,
      savedTitle: 'Project Saved',
      savedSubtitle: fresh.name,
      action: () async {
        await LocalProjectStore.instance.saveProject(fresh);
        final list = await LocalProjectStore.instance.loadAllProjects();
        if (!mounted) return;
        setState(() {
          _projects = list;
          _project = fresh;
          _pageIndex = 0;
          _selectedLayerId = null;
          _panelKind = null;
          _sheetExpanded = false;
          _sheetTall = false;
          _clearUndoHistory();
          _studioEntrySnapshot = (0, fresh.encode());
          _inStudio = true;
        });
        unawaited(_generateAndCacheProjectThumb(fresh));
      },
    );
    // First project created from the New Project sheet — show the 3
    // coach marks (first run only).
    await _showCoachMarksIfNeeded();
  }

  // Grade 1: hub view builders. Home / Templates / Docs Tools live in
  // their own files; this state only wires callbacks to existing flows.
  Widget _buildHomeView() {
    return QalamixHomeScreen(
      projects: _projects,
      projectsLoading: _projectsLoading,
      thumbnailFor: (proj) => _projectThumbCache[proj.id],
      formatRelativeDay: _relativeDay,
      onCreate: _createNewProject,
      onRemoveBackground: () => _openPhotoWithAiTool(removeBackground: true),
      onEnhance: () => _openPhotoWithAiTool(removeBackground: false),
      onOpenTemplates: () => setState(() => _navIndex = 3),
      onUseTemplate: _useTemplate,
      onOpenProject: _openExistingProject,
      onSeeAllProjects: () => setState(() => _navIndex = 1),
      onOpenDocsTools: () => setState(() {
        _navIndex = 4;
        _docsTool = null;
      }),
      onOpenPaperMaker: _openPaperMaker,
      // Phase 2 integration (W3 job entries): start a job directly
      // instead of opening the empty studio — Shop photo runs the BG
      // remover, Eid post opens the template, Status opens a blank 9:16.
      onShopPhoto: () => _openPhotoWithAiTool(removeBackground: true),
      onEidPost: () => _useTemplate('eid-post'),
      onStatusPost: () => _createBlankProject(1080, 1920, 'WhatsApp Status'),
      onAiChat: _openAiChat,
      onFontPicker: _openFontPickerForHome,
      onNotificationsTap: _showAnnouncements,
      // Online backend: the avatar opens the account screen; the
      // bell lists server announcements; the latest one banners Home.
      onAccountTap: _openAccountScreen,
      accountInitial: _accountInitial,
      announcements: _visibleAnnouncements,
      onAnnouncementTap: _showAnnouncements,
      onDismissAnnouncement: () {
        final visible = _visibleAnnouncements;
        if (visible.isNotEmpty) {
          setState(() => _dismissedAnnouncementId = visible.first.id);
        }
      },
      onLearnTap: (title) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Learn: $title — watch @qalamixapp Shorts on YouTube',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      },
      onSeeSample: _openSampleDesign,
      onRenameProject: _renameProjectDialog,
      onDuplicateProject: (proj) => unawaited(_duplicateProject(proj)),
      onExportProject: _shareProjectFile,
      onDeleteProject: _confirmDeleteProject,
    );
  }

  Widget _buildTemplatesView() {
    final session = QalamixSession.instance;
    return QalamixTemplatesScreen(
      onUseTemplate: _useTemplate,
      onOpenTemplate: _openTemplateDetail,
      // Online backend: server templates (cached offline) with the
      // premium flag from /me. Offline / logged out → isPremiumUser
      // is false and only the premium-flagged server templates lock;
      // the bundled templates are untouched.
      remoteTemplates: session.remoteTemplates,
      isPremiumUser: session.isPremium,
      onUseRemoteTemplate: (template) {
        unawaited(_useRemoteTemplate(template));
      },
      onPremiumTemplateTap: (_) => _showProPaywall(),
    );
  }

  /// Paper Maker (research plan §8): opens My Papers. Reached from the
  /// Docs hub card, the Home card, and the Create chooser.
  void _openPaperMaker() {
    unawaited(
      Navigator.of(context).push(
        QalamixPageRoute<void>(
          page: const PaperListScreen(),
        ),
      ),
    );
  }

  Widget _buildDocsToolsView() {
    // Relocated Sign & Seal / Docs: same views as before, only
    // their entry point moved from the main nav into this hub.
    // Quick Fill is NOT here — it lives only inside the Studio.
    if (_docsTool == 'sign') return _buildSignatureView();
    if (_docsTool == 'docs') return _buildScansView();
    return QalamixDocsToolsScreen(
      // Single scan entry (2 Dec 2026): the Scanner card opens the
      // scans view — Document Scanner card (Scan / Edit PDF) plus the
      // saved-scans list — instead of opening the scanner sheet
      // directly. The old "My Scans" card did the same job, so it
      // was removed; nothing is lost, the list lives in this view.
      onScanner: () => _openDocsTool('docs'),
      onSignSeal: () => _openDocsTool('sign'),
      onPaperMaker: _openPaperMaker,
      onProTap: _showProPaywall,
      onSettings: _openSettingsScreen,
      onHelp: _showQuickTourSheet,
      themeMode: appThemeMode,
      onThemeModeChanged: (mode) {
        appThemeMode.value = mode;
        unawaited(saveAppThemeMode(mode));
      },
      trueBlackMode: appTrueBlackMode,
      onTrueBlackChanged: (next) {
        appTrueBlackMode.value = next;
        unawaited(saveAppTrueBlackMode(next));
        if (next && appThemeMode.value == ThemeMode.light) {
          appThemeMode.value = ThemeMode.dark;
          unawaited(saveAppThemeMode(ThemeMode.dark));
        }
      },
    );
  }

  void _openDocsTool(String tool) {
    setState(() => _docsTool = tool);
  }

  DesignLayer? _quickFillLayerById(String id) {
    for (final l in _page.layers) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// Quick Fill half-sheet (research plan §4, decision D3): at most 5
  /// fields, one per row, labels above inputs, amber Done pinned at
  /// the bottom, "Skip — edit on canvas" link. Text edits apply live
  /// to the layers (the canvas behind the sheet updates in place);
  /// layout and coordinates are never touched. Closing by any path
  /// (Done / ✕ / swipe down / tap outside) keeps the edits — they are
  /// already applied and autosaved — and remembers the values for the
  /// next fresh template (see [_saveQuickFillLastUsed]).
  /// Quick Fill sheet (Studio only, 29 Nov 2026, Huzaifa) — see
  /// `quick_fill_sheet.dart` for the sheet itself. LIVE PREVIEW: a
  /// small render of the current page sits at the top of the sheet
  /// and refreshes (debounced 400 ms) whenever a value changes, so
  /// the user sees the design update as they type. Renders use the
  /// same `renderPagePngBytes` the export/thumbnail path uses — no
  /// second engine. The first render fires immediately on open.
  Future<void> _openQuickFillSheet() async {
    final fillable = _page.layers
        .where((l) => l.type == LayerType.text || l.type == LayerType.image)
        .toList();
    final shown = fillable.take(5).toList();
    final preview = ValueNotifier<Uint8List?>(null);
    Timer? debounce;
    Future<void> refreshPreview() async {
      final bytes = await renderPagePngBytes(
        _page,
        pixelRatio: 0.25,
        maxLongestSide: 480,
      );
      if (bytes != null && bytes.isNotEmpty) preview.value = bytes;
    }

    void schedulePreviewRefresh() {
      debounce?.cancel();
      debounce = Timer(
        const Duration(milliseconds: 400),
        () => unawaited(refreshPreview()),
      );
    }

    unawaited(refreshPreview());
    await showQuickFillSheet(
      context,
      projectName: _project.name,
      previewListenable: preview,
      fields: [
        for (final l in shown)
          QuickFillField(
            layerId: l.id,
            name: l.name,
            isImage: l.type == LayerType.image,
            text: l.type == LayerType.text ? l.text : '',
            isRtl: l.isRtl,
            fontFamily: l.fontFamily,
            fontWeight: l.fontWeight,
          ),
      ],
      totalFieldCount: fillable.length,
      thumbBuilder: (field) {
        final layer = _quickFillLayerById(field.layerId);
        if (layer == null) return const SizedBox.shrink();
        return _quickFillLayerThumb(layer);
      },
      onTextChanged: (layerId, value) {
        final layer = _quickFillLayerById(layerId);
        if (layer == null) return;
        setState(() {
          layer.text = value;
          if (_selectedLayerId == layer.id) _textController.text = value;
        });
        _scheduleAutosave();
        schedulePreviewRefresh();
      },
      onReplaceImage: (layerId) async {
        final layer = _quickFillLayerById(layerId);
        if (layer == null) return;
        await _replaceLayerImageKeepingConfig(layer);
        schedulePreviewRefresh();
      },
    );
    debounce?.cancel();
    preview.dispose();
    await _saveQuickFillLastUsed();
  }

  /// Quick Fill pre-fill (plan §4, D3): last-used values by layer
  /// name, kept in the same flag-file store as the theme / font flags
  /// — no new table, no new package. Written when the fill sheet
  /// closes; applied when a fresh business template is filled, so a
  /// shopkeeper's shop name and phone carry over to the next memo.
  /// Lines are `layer name<TAB>value`; newlines in a value are
  /// flattened to spaces.
  static const _quickFillLastFile = 'qalamix_quickfill_last.txt';

  Future<void> _saveQuickFillLastUsed() async {
    final lines = <String>[];
    for (final l in _page.layers) {
      if (l.type == LayerType.text) {
        final value = l.text.replaceAll('\n', ' ').trim();
        if (value.isNotEmpty) lines.add('${l.name}\t$value');
      }
    }
    await QalamixFlagStore.write(_quickFillLastFile, lines.join('\n'));
  }

  Future<void> _applyQuickFillLastUsed() async {
    final raw = await QalamixFlagStore.read(_quickFillLastFile);
    if (raw == null || raw.isEmpty) return;
    final last = <String, String>{};
    for (final line in raw.split('\n')) {
      final tab = line.indexOf('\t');
      if (tab <= 0) continue;
      last[line.substring(0, tab)] = line.substring(tab + 1);
    }
    if (last.isEmpty || !mounted) return;
    setState(() {
      for (final l in _page.layers) {
        if (l.type == LayerType.text) {
          final value = last[l.name];
          if (value != null && value.isNotEmpty) l.text = value;
        }
      }
    });
    _scheduleAutosave();
  }

  /// Opens an existing project in the Studio — same steps as tapping a
  /// project card in the Projects list.
  /// First-run guided flow (Phase 2 integration, plan §"First-run
  /// guided flow"): 3 coach marks on the first project the user creates
  /// (template / job / blank). No-ops after the first showing — the flag
  /// lives in `qalamix_coach_marks_seen.txt`.
  Future<void> _showCoachMarksIfNeeded() async {
    if (!mounted) return;
    await CoachMarks.showIfNeeded(context);
  }

  Future<void> _openExistingProject(DesignProject proj) async {
    setState(() {
      _project = proj;
      _pageIndex = 0;
      _selectedLayerId = null;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, proj.encode());
      _inStudio = true;
      _sheetExpanded = false;
      _sheetTall = false;
    });
    await _rehydrateProjectFilters(proj);
  }

  /// Grade 1: "Use template" — creates a blank portrait project named
  /// after the template and opens it in the Studio. Template content
  /// (real designs) comes later; the placeholder only starts the flow.
  /// Business starters (Cash Memo / Letterhead / Urdu Sanad) are the
  /// exception — they are REAL designs: using one loads its layers
  /// (A4 992×1403) and pre-fills shop name / phone from the last
  /// Quick Fill, so the shopkeeper's details carry over.
  Future<void> _useTemplate(String templateId) async {
    const businessKinds = <String, String>{
      'cash-memo': 'cash_memo',
      'letterhead': 'letterhead',
      'urdu-sanad': 'sanad',
    };
    final kind = businessKinds[templateId];
    if (kind != null) {
      await _loadBusinessTemplate(kind);
      if (!mounted) return;
      await _applyQuickFillLastUsed();
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = DesignProject(
      id: 'proj_tpl_$now',
      name: qalamixTemplateById(templateId)?.name ?? 'Template Design',
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Design 1',
          width: 1080,
          height: 1350,
          backgroundColor: const Color(0xFFFAF9F6),
          layers: const [],
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = null;
      _panelKind = null;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    // First project created from a template — show the 3 coach marks
    // (first run only).
    await _showCoachMarksIfNeeded();
  }

  /// Opens AI Chat with the Studio tool registry wired to the open
  /// project, so the chat model can operate the Studio (layers, text,
  /// background, stickers, templates) through tools. The screen asks
  /// the user before running any dangerous tool (delete).
  Future<void> _openAiChat() async {
    // AI Chat lock (Dec 2026): locked until the next Play Store update.
    // Flip kAiChatLocked in lib/ui/ai_chat_screen.dart to unlock.
    // This is the only route to AiChatScreen, so guarding here locks
    // the feature everywhere (Home tile included).
    if (kAiChatLocked) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(kAiChatLockedMessage)),
        );
      }
      return;
    }
    final registry = AiToolRegistry(<String, AiToolHandler>{
      'removeBackground': (_) => _aiRemoveBackground(),
      'enhanceImage': (_) => _aiEnhanceImage(),
      'getProjectState': (_) => _aiGetProjectState(),
      'findText': _aiFindText,
      'addText': _aiAddText,
      'editText': _aiEditText,
      'openTemplate': _aiOpenTemplate,
      'createTemplate': _aiCreateTemplate,
      'addSticker': _aiAddSticker,
      'changeBackground': _aiChangeBackground,
      'moveLayerTo': _aiMoveLayerTo,
      'reorderLayer': _aiReorderLayer,
      'duplicateLayer': _aiDuplicateLayer,
      'deleteLayer': _aiDeleteLayer,
    });
    _aiToolRegistry = registry;
    await Navigator.of(context).push(
      QalamixPageRoute(page: AiChatScreen(tools: registry)),
    );
  }

  /// Auto-fit for AI Chat text edits (audit option D / gap G4).
  ///
  /// After a text change, fits the text to its box: shrinks the font
  /// (down to 12pt) so a longer replacement does not overflow, and
  /// only grows the box when shrinking is not enough — never past
  /// the page bottom or into the next layer below. Returns a short
  /// summary for the tool result (final size, box and position,
  /// overflow flag) so the model knows what actually happened (G6).
  String _autoFitTextLayer(DesignLayer layer) {
    final hasBg = layer.textBgColor.alpha > 0;
    final innerW = math.max(1.0, layer.width - (hasBg ? 28.0 : 0.0));
    // Max height: space to the page bottom, and to the top edge of
    // the nearest layer below this one (x-overlapping), so the grown
    // box never covers the next layer.
    var maxH = _page.height - layer.y;
    for (final other in _page.layers) {
      if (other.id == layer.id || !other.visible) continue;
      final xOverlap = layer.x < other.x + other.width &&
          other.x < layer.x + layer.width;
      if (!xOverlap || other.y <= layer.y) continue;
      maxH = math.min(maxH, other.y - layer.y - 8.0);
    }
    maxH = math.max(layer.height, maxH);
    final result = autoFitText(
      text: layer.text,
      fontFamily: layer.fontFamily,
      fontSize: layer.fontSize,
      fontWeight: layer.fontWeight,
      lineHeight: layer.lineHeight,
      letterSpacing: layer.letterSpacing,
      isRtl: layer.isRtl,
      innerWidth: innerW,
      currentHeight: layer.height,
      maxHeight: maxH,
    );
    setState(() {
      layer.fontSize = result.fontSize;
      layer.height = result.height;
    });
    _clampLayerInPage(layer);
    _scheduleAutosave();
    final pos =
        'at (${layer.x.toStringAsFixed(0)}, ${layer.y.toStringAsFixed(0)})';
    final box =
        'box ${layer.width.toStringAsFixed(0)}x${result.height.toStringAsFixed(0)}';
    if (result.overflow) {
      return 'size ${result.fontSize.toStringAsFixed(0)}pt, $box $pos — '
          'note: the text is still too long for its box even at the '
          'smallest size, so it may overflow.';
    }
    return 'size ${result.fontSize.toStringAsFixed(0)}pt, $box $pos.';
  }

  /// One line of project state for the model (getProjectState): id,
  /// type, text (truncated), position, size and style. The model
  /// reads this to target the right layer by id.
  Map<String, dynamic> _layerStateJson(DesignLayer layer) {
    final text = layer.text;
    return <String, dynamic>{
      'id': layer.id,
      'name': layer.name,
      'type': layer.type.name,
      if (layer.type == LayerType.text) ...{
        'text': text.length > 120 ? '${text.substring(0, 117)}…' : text,
        'fontSize': layer.fontSize,
        'bold': layer.fontWeight >= 700,
        'color':
            '#${layer.textColor.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
      },
      'x': layer.x.round(),
      'y': layer.y.round(),
      'width': layer.width.round(),
      'height': layer.height.round(),
      'visible': layer.visible,
      'locked': layer.locked,
    };
  }

  /// Tool handlers for AI Chat. Each returns a short result string
  /// for the model — never throws for a bad situation (no photo, no
  /// text selected, unknown template), it says so instead.

  Future<String> _aiGetProjectState() async {
    final layers = _page.layers.map(_layerStateJson).toList();
    final state = <String, dynamic>{
      'project': _project.name,
      'page': '${_page.width.toInt()}x${_page.height.toInt()}',
      'background': _page.hasBackgroundGradient
          ? 'gradient ${_page.backgroundGradientColors.map((c) => '#${c.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}').join(', ')}'
          : '#${_page.backgroundColor.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
      'selectedLayerId': _selectedLayerId,
      'layerCount': layers.length,
      'layers': layers.length > 40 ? layers.sublist(0, 40) : layers,
    };
    return jsonEncode(state);
  }

  Future<String> _aiFindText(Map<String, dynamic> args) async {
    final needle = (args['text'] as String?)?.trim() ?? '';
    if (needle.isEmpty) return 'No text was given to search for.';
    final query = needle.toLowerCase();
    final matches = <Map<String, dynamic>>[];
    for (final layer in _page.layers) {
      if (layer.type != LayerType.text) continue;
      if (!layer.text.toLowerCase().contains(query)) continue;
      matches.add(_layerStateJson(layer));
    }
    if (matches.isEmpty) {
      return "No text layer contains '$needle' on this page.";
    }
    return jsonEncode(<String, dynamic>{
      'matches': matches.length > 10 ? matches.sublist(0, 10) : matches,
      'count': matches.length,
    });
  }

  Future<String> _aiRemoveBackground() async {
    final layer = _targetImageLayer();
    if (layer == null) {
      return 'No photo on the canvas yet — ask the user to add a photo first.';
    }
    final before = layer.backgroundRemovedPath;
    final turnId = _aiToolRegistry?.turnId;
    await _applyBackgroundRemoval(
      layer,
      silent: true,
      turnId: turnId,
      fromChat: turnId != null,
    );
    if (!mounted) return 'Background removal was interrupted.';
    if (layer.backgroundRemovedPath != null &&
        layer.backgroundRemovedPath != before) {
      return "Background removed from '${layer.name}'.";
    }
    return 'Background removal did not finish — the photo may need a '
        'login or a connection.';
  }

  Future<String> _aiEnhanceImage() async {
    final layer = _targetImageLayer();
    if (layer == null) {
      return 'No photo on the canvas yet — ask the user to add a photo first.';
    }
    final before = layer.enhancedPath;
    final turnId = _aiToolRegistry?.turnId;
    await _applyEnhance(
      layer,
      silent: true,
      turnId: turnId,
      fromChat: turnId != null,
    );
    if (!mounted) return 'Enhance was interrupted.';
    if (layer.enhancedPath != null && layer.enhancedPath != before) {
      return "Enhanced '${layer.name}'.";
    }
    return 'Enhance did not finish — the photo may need a login or a '
        'connection.';
  }

  Future<String> _aiAddText(Map<String, dynamic> args) async {
    final text = (args['text'] as String?)?.trim() ?? '';
    if (text.isEmpty) return 'No text was given to add.';
    final size = (args['fontSize'] as num?)?.toDouble();
    final color = _parseAiColor((args['color'] as String?)?.trim() ?? '');
    final bold = args['bold'] == true;
    final urdu = _containsUrdu(text);
    final layer = _addTextLayerWith(
      text: text,
      fontFamily: urdu ? 'NotoNastaliqUrdu' : 'PlusJakartaSans',
      fontSize: (size ?? 44).clamp(12, 200),
      textColor: color,
      fontWeight: bold ? 700 : 400,
      isRtl: urdu,
      lineHeight: urdu ? 2.3 : 1.35,
    );
    final fit = _autoFitTextLayer(layer);
    return "Added text: '$text' (layer '${layer.id}', $fit)";
  }

  Future<String> _aiEditText(Map<String, dynamic> args) async {
    final layerId = (args['layerId'] as String?)?.trim();
    DesignLayer? layer;
    if (layerId != null && layerId.isNotEmpty) {
      for (final l in _page.layers) {
        if (l.id == layerId) layer = l;
      }
      if (layer == null) {
        return "No layer with id '$layerId' on this page — use "
            'getProjectState to see the layer ids.';
      }
      if (layer.type != LayerType.text) {
        return "Layer '$layerId' is not a text layer.";
      }
    } else {
      layer = _activeLayer;
      if (layer == null || layer.type != LayerType.text) {
        return 'No text layer is selected — ask the user to tap a text '
            'layer first, or use findText to find it by its words.';
      }
    }
    final target = layer;
    final newText = (args['text'] as String?)?.trim();
    final size = (args['fontSize'] as num?)?.toDouble();
    final colorRaw = (args['color'] as String?)?.trim() ?? '';
    final color = colorRaw.isEmpty ? null : _parseAiColor(colorRaw);
    if (colorRaw.isNotEmpty && color == null) {
      return "I don't know the colour '$colorRaw'. Try a hex colour "
          'like #F59E0B.';
    }
    final bold = args['bold'] as bool?;
    if ((newText == null || newText.isEmpty) &&
        size == null &&
        color == null &&
        bold == null) {
      return 'Nothing to change — give a new text, size, colour or bold.';
    }
    _pushUndoSnapshot(label: 'Edit text');
    setState(() {
      if (newText != null && newText.isNotEmpty) {
        target.text = newText;
        if (target.id == _selectedLayerId) _textController.text = newText;
      }
      if (size != null) target.fontSize = size.clamp(12, 200);
      if (color != null) target.textColor = color;
      if (bold != null) target.fontWeight = bold ? 700 : 400;
    });
    _scheduleAutosave();
    final fit = _autoFitTextLayer(target);
    final what = <String>[];
    if (newText != null && newText.isNotEmpty) what.add("text '$newText'");
    if (size != null) what.add('size ${size.toStringAsFixed(0)}');
    if (color != null) what.add('colour $colorRaw');
    if (bold != null) what.add(bold ? 'bold' : 'not bold');
    return "Updated the text layer '${target.name}' (${what.join(', ')}). "
        'After auto-fit: $fit';
  }

  Future<String> _aiOpenTemplate(Map<String, dynamic> args) async {
    final rawId =
        (args['templateId'] as String?)?.trim().toLowerCase() ?? '';
    final rawName = (args['templateName'] as String?)?.trim() ?? '';
    if (rawId.isEmpty && rawName.isEmpty) {
      return 'No template was named — give a template id, an occasion '
          'word, or the catalog name.';
    }
    // 1) Built-in template by id or occasion word (as before).
    const byOccasion = <String, String>{
      'birthday': 'birthday-card',
      'eid': 'eid-post',
      'ramadan': 'ramadan-kareem',
      'wedding': 'shaadi-card',
      'shaadi': 'shaadi-card',
      'mehndi': 'mehndi-night',
      'sale': 'sale-poster',
      'business': 'business-card',
      'quote': 'urdu-quote',
      'cv': 'cv-modern',
      'resume': 'cv-modern',
    };
    final id = byOccasion[rawId] ?? rawId;
    if (id.isNotEmpty && qalamixTemplateById(id) != null) {
      await _useTemplate(id);
      return "Opened the '$id' template.";
    }
    // 2) Server catalog by exact name or id (F6): the system prompt
    // tells the model to use catalog names like "Simple Birthday Card",
    // which the old handler could not resolve at all.
    final wanted = (rawName.isNotEmpty ? rawName : rawId).toLowerCase();
    try {
      final remote = await QalamixApi().templates();
      QalamixRemoteTemplate? match;
      for (final t in remote) {
        if (t.name.toLowerCase() == wanted ||
            t.id.toLowerCase() == wanted) {
          match = t;
          break;
        }
      }
      if (match == null) {
        for (final t in remote) {
          if (t.name.toLowerCase().contains(wanted)) {
            match = t;
            break;
          }
        }
      }
      if (match != null) {
        if (match.isPremium && !QalamixSession.instance.isPremium) {
          return "The '${match.name}' template needs Qalamix PRO.";
        }
        await _useRemoteTemplate(match);
        return "Opened the '${match.name}' template.";
      }
    } on QalamixApiException catch (e) {
      return 'Could not reach the template catalog: ${e.message}';
    }
    return "I don't know a template called "
        "'${rawName.isNotEmpty ? rawName : rawId}'. Try birthday, eid, "
        'ramadan, wedding, sale, business or cv.';
  }

  Future<String> _aiCreateTemplate(Map<String, dynamic> args) async {
    final size = (args['size'] as String?)?.toLowerCase() ?? 'poster';
    final (w, h) = switch (size) {
      'story' => (1080.0, 1920.0),
      'post' => (1080.0, 1080.0),
      _ => (1080.0, 1350.0),
    };
    final name = (args['name'] as String?)?.trim() ?? '';
    final occasion = (args['occasion'] as String?)?.trim() ?? '';
    final category = (args['category'] as String?)?.trim() ?? '';
    final title = name.isNotEmpty
        ? name
        : occasion.isNotEmpty
            ? '$occasion Design'
            : 'New Design';
    await _createBlankProject(w, h, title);
    final label = size == 'story'
        ? 'story'
        : size == 'post'
            ? 'post'
            : 'poster';
    return 'Created a new $label canvas named "$title"'
        '${category.isEmpty ? '' : ' ($category)'}.';
  }

  Future<String> _aiAddSticker(Map<String, dynamic> args) async {
    // 1) Server sticker packs by id / name / category (F6): the
    // backend offers the packs, the old handler could only do
    // shapes and glyphs.
    final stickerId = (args['stickerId'] as String?)?.trim() ?? '';
    final stickerName = (args['stickerName'] as String?)?.trim() ?? '';
    final category = (args['category'] as String?)?.trim() ?? '';
    if (stickerId.isNotEmpty || stickerName.isNotEmpty) {
      try {
        final remote = await QalamixApi().stickers();
        QalamixRemoteSticker? match;
        for (final s in remote) {
          if (!s.enabled) continue;
          if (stickerId.isNotEmpty && s.id == stickerId) {
            match = s;
            break;
          }
          if (stickerName.isNotEmpty &&
              s.name.toLowerCase() == stickerName.toLowerCase() &&
              (category.isEmpty ||
                  s.category.toLowerCase() == category.toLowerCase())) {
            match = s;
            break;
          }
        }
        if (match == null && stickerName.isNotEmpty) {
          for (final s in remote) {
            if (!s.enabled) continue;
            if (s.name.toLowerCase().contains(stickerName.toLowerCase()) &&
                (category.isEmpty ||
                    s.category.toLowerCase() ==
                        category.toLowerCase())) {
              match = s;
              break;
            }
          }
        }
        if (match != null) {
          return await _addOnlineSticker(match, silent: true);
        }
        return "I don't know a sticker called "
            "'${stickerName.isNotEmpty ? stickerName : stickerId}'.";
      } on QalamixApiException catch (e) {
        return 'Could not reach the sticker packs: ${e.message}';
      }
    }
    // 2) Shape / glyph sticker (as before).
    final shapeRaw = (args['shape'] as String?)?.toLowerCase() ?? '';
    final glyph = (args['glyph'] as String?)?.trim() ?? '';
    final shape = switch (shapeRaw) {
      'crescent' => StickerShape.crescent,
      'star' => StickerShape.star,
      'heart' => StickerShape.heart,
      'flower' => StickerShape.flower,
      _ => StickerShape.none,
    };
    if (shape == StickerShape.none && glyph.isEmpty) {
      return 'Tell me which sticker — a sticker name, a shape '
          '(crescent, star, heart, flower) or a character.';
    }
    _addStickerLayer(
      StickerData(
        id: 'chat_${DateTime.now().microsecondsSinceEpoch}',
        label: glyph.isNotEmpty ? glyph : shapeRaw,
        category: 'Chat',
        glyph: glyph.isNotEmpty ? glyph : null,
        shape: shape,
      ),
    );
    return 'Added a ${glyph.isNotEmpty ? glyph : shapeRaw} sticker.';
  }

  Future<String> _aiChangeBackground(Map<String, dynamic> args) async {
    // Gradient first: two or more colours (F6 — the old handler
    // read only `color`, so gradients silently became solid).
    final gradientRaw = args['gradientColors'];
    if (gradientRaw is List && gradientRaw.length >= 2) {
      final colors = <Color>[];
      for (final raw in gradientRaw) {
        final c = _parseAiColor(raw?.toString() ?? '');
        if (c != null) colors.add(c);
      }
      if (colors.length < 2) {
        return 'A gradient needs two or more colours — try hex colours '
            'like ["#F59E0B", "#B45309"].';
      }
      _pushUndoSnapshot(label: 'Change background gradient');
      setState(() {
        _page.backgroundGradientColors = colors;
        _page.backgroundGradientDirection = 'vertical';
        // First stop stays the page colour, so exports that only read
        // backgroundColor still get a sensible colour.
        _page.backgroundColor = colors.first;
      });
      _scheduleAutosave();
      return 'Background changed to a gradient.';
    }
    final raw = (args['color'] as String?)?.trim() ?? '';
    final color = _parseAiColor(raw);
    if (color == null) {
      return "I don't know the colour '$raw'. Try a hex colour like "
          '#F59E0B or a name like amber, gold, white, black.';
    }
    _pushUndoSnapshot(label: 'Change background');
    setState(() {
      _page.backgroundColor = color;
      _page.backgroundGradientColors = const [];
    });
    _scheduleAutosave();
    return 'Background colour changed.';
  }

  /// Parses a chat colour: hex (#RRGGBB) or a plain name.
  Color? _parseAiColor(String raw) {
    final s = raw.trim().toLowerCase();
    const names = <String, int>{
      'white': 0xFFFFFFFF,
      'black': 0xFF111111,
      'amber': 0xFFF59E0B,
      'gold': 0xFFD4A017,
      'red': 0xFFDC2626,
      'green': 0xFF16A34A,
      'blue': 0xFF2563EB,
      'pink': 0xFFEC4899,
      'cream': 0xFFFAF9F6,
      'dark': 0xFF1C1917,
      'orange': 0xFFEA580C,
      'purple': 0xFF7C3AED,
      'yellow': 0xFFFACC15,
      'grey': 0xFF78716C,
      'gray': 0xFF78716C,
    };
    final named = names[s];
    if (named != null) return Color(named);
    var hex = s.replaceFirst('#', '');
    if (hex.length == 6) hex = 'ff$hex';
    if (hex.length != 8) return null;
    final value = int.tryParse(hex, radix: 16);
    return value == null ? null : Color(value);
  }

  /// Resolves the layer a chat tool targets: by `layerId` when one
  /// is given, else the selected layer. Returns null (with the
  /// reason in [reason]) when there is nothing to act on.
  DesignLayer? _aiResolveLayer(Map<String, dynamic> args) {
    final layerId = (args['layerId'] as String?)?.trim();
    if (layerId != null && layerId.isNotEmpty) {
      for (final l in _page.layers) {
        if (l.id == layerId) return l;
      }
      return null;
    }
    return _activeLayer;
  }

  Future<String> _aiMoveLayerTo(Map<String, dynamic> args) async {
    final layer = _aiResolveLayer(args);
    if (layer == null) {
      final layerId = (args['layerId'] as String?)?.trim();
      return layerId != null && layerId.isNotEmpty
          ? "No layer with id '$layerId' on this page — use "
              'getProjectState to see the layer ids.'
          : 'No layer is selected — ask the user to tap a layer first.';
    }
    final x = (args['x'] as num?)?.toDouble();
    final y = (args['y'] as num?)?.toDouble();
    if (x == null || y == null) {
      return 'Give both x and y to move the layer to.';
    }
    final target = layer;
    _pushUndoSnapshot(label: 'Move layer');
    setState(() {
      target.x = x;
      target.y = y;
      _clampLayerInPage(target);
    });
    _scheduleAutosave();
    return "Moved '${target.name}' to "
        '(${target.x.toStringAsFixed(0)}, ${target.y.toStringAsFixed(0)}).';
  }

  Future<String> _aiReorderLayer(Map<String, dynamic> args) async {
    final layer = _aiResolveLayer(args);
    if (layer == null) {
      final layerId = (args['layerId'] as String?)?.trim();
      return layerId != null && layerId.isNotEmpty
          ? "No layer with id '$layerId' on this page — use "
              'getProjectState to see the layer ids.'
          : 'No layer is selected — ask the user to tap a layer first.';
    }
    final direction = (args['direction'] as String?)?.toLowerCase() ?? '';
    final layers = _page.layers;
    final i = layers.indexWhere((l) => l.id == layer.id);
    if (i < 0) return 'The selected layer is not on this page.';
    // The canvas background, if any, is pinned at index 0 and can
    // never be crossed (same rule as the Studio's own _moveLayer).
    final minIdx =
        layers.isNotEmpty && layers.first.isCanvasBackground ? 1 : 0;
    final int targetIndex;
    final String how;
    switch (direction) {
      case 'forward':
        if (i >= layers.length - 1) {
          return "'${layer.name}' is already on top.";
        }
        targetIndex = i + 1;
        how = 'forward one step';
      case 'backward':
        if (i <= minIdx) {
          return "'${layer.name}' is already at the bottom.";
        }
        targetIndex = i - 1;
        how = 'backward one step';
      case 'front':
        if (i >= layers.length - 1) {
          return "'${layer.name}' is already on top.";
        }
        targetIndex = layers.length - 1;
        how = 'to the front';
      case 'back':
        if (i <= minIdx) {
          return "'${layer.name}' is already at the bottom.";
        }
        targetIndex = minIdx;
        how = 'to the back';
      default:
        return "Direction must be 'forward', 'backward', 'front' "
            "or 'back'.";
    }
    _pushUndoSnapshot(label: 'Reorder layer');
    setState(() {
      final moved = layers.removeAt(i);
      layers.insert(targetIndex, moved);
    });
    _scheduleAutosave();
    return "Moved '${layer.name}' $how "
        '(now layer ${targetIndex + 1} of ${layers.length}).';
  }

  Future<String> _aiDuplicateLayer(Map<String, dynamic> args) async {
    final layer = _aiResolveLayer(args);
    if (layer == null) {
      final layerId = (args['layerId'] as String?)?.trim();
      return layerId != null && layerId.isNotEmpty
          ? "No layer with id '$layerId' on this page — use "
              'getProjectState to see the layer ids.'
          : 'No layer is selected — ask the user to tap a layer first.';
    }
    final target = layer;
    _pushUndoSnapshot(label: 'Duplicate layer');
    final copy =
        target.cloneWithNewId('dup_${DateTime.now().microsecondsSinceEpoch}');
    _clampLayerInPage(copy);
    setState(() {
      _page.layers.add(copy);
      _selectedLayerId = copy.id;
      if (copy.type == LayerType.text) _textController.text = copy.text;
    });
    _scheduleAutosave();
    return "Duplicated '${target.name}' (new layer id '${copy.id}').";
  }

  Future<String> _aiDeleteLayer(Map<String, dynamic> args) async {
    final layer = _aiResolveLayer(args);
    if (layer == null) {
      final layerId = (args['layerId'] as String?)?.trim();
      return layerId != null && layerId.isNotEmpty
          ? "No layer with id '$layerId' on this page."
          : 'No layer is selected — nothing to delete.';
    }
    final target = layer;
    if (target.isCanvasBackground) {
      return 'The canvas background photo cannot be deleted from chat.';
    }
    final name = target.name;
    // The chat screen already asked the user (dangerous tool), so the
    // Studio's own delete dialog is skipped here.
    setState(() => _selectedLayerId = target.id);
    await _deleteSelectedLayer(confirm: false);
    return "Deleted layer '$name'.";
  }

  /// Grade 1: Home AI tools — pick a photo, open it in the Studio as a
  /// new project, then run the same AI tool the Studio uses
  /// (server-side background remover / one-tap Enhance). No new engine code.
  Future<void> _openPhotoWithAiTool({required bool removeBackground}) async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 85,
    );
    if (picked == null) return;
    final permanentPath = await _persistPickedImageOffline(picked.path);
    final bytes = await File(permanentPath).readAsBytes();
    // L3: dimensions come from the encoded header only (no full-res
    // decode), and the canvas is capped at 2048 px longest side.
    final dims = await _imageDimensionsFromBytes(bytes);
    var natW = dims?.$1 ?? 1080;
    var natH = dims?.$2 ?? 1080;
    final longestSide = math.max(natW, natH);
    if (longestSide > 2048) {
      final factor = 2048 / longestSide;
      natW *= factor;
      natH *= factor;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final layerId = 'img_${DateTime.now().microsecondsSinceEpoch}';
    final fresh = DesignProject(
      id: 'proj_ai_$now',
      name: removeBackground ? 'Background Remover' : 'Enhance',
      updatedAt: now,
      pages: [
        DocumentPage(
          id: 'page_1',
          title: 'Photo 1',
          width: natW,
          height: natH,
          backgroundColor: const Color(0xFF111317),
          layers: [
            DesignLayer(
              id: layerId,
              name: 'Photo Layer',
              type: LayerType.image,
              x: 0,
              y: 0,
              width: natW,
              height: natH,
              isCanvasBackground: true,
              aspectLocked: false,
              objectFit: BoxFit.cover,
              localImagePath: permanentPath,
            ),
          ],
        ),
      ],
    );
    await LocalProjectStore.instance.saveProject(fresh);
    final list = await LocalProjectStore.instance.loadAllProjects();
    if (!mounted) return;
    setState(() {
      _projects = list;
      _project = fresh;
      _pageIndex = 0;
      _selectedLayerId = layerId;
      _panelKind = _StudioPanel.advanced;
      _sheetExpanded = false;
      _sheetTall = false;
      _clearUndoHistory();
      _compareActive = false;
      _compareOriginalFile = null;
      _studioEntrySnapshot = (0, fresh.encode());
      _inStudio = true;
    });
    unawaited(_generateAndCacheProjectThumb(fresh));
    if (removeBackground) {
      // Phase 2 (M3): the Home "Shop photo" job runs the SAME BG flow
      // as the rail BG button (remover + finish strip).
      await _openBgRemoverFlow();
    } else {
      // Phase 2 (M2): the Home "Enhance" job opens the one Enhance UI
      // (Looks sheet) instead of auto-running the baked Enhance.
      await _openLooksSheet();
    }
    // First project created from a photo job — show the 3 coach marks
    // (first run only).
    await _showCoachMarksIfNeeded();
  }

  /// Mockup screen ③: "My Projects" header + ＋ button, search with
  /// clear, sort chips, and a 2-column grid of cards (thumbnail 92px,
  /// name 12px, meta "Today • 1080 × 1080" from the project's real
  /// first-page size). New Project lives in the header ＋ and the Create
  /// action. Import .qalamix was in the More sheet (removed in Phase 1 —
  /// integration adds the entry here in Projects).
  Widget _buildProjectsView() {
    final query = _projectSearchQuery.trim();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'My Projects',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                ),
                InkWell(
                  onTap: _createNewProject,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF78716C).withOpacity(0.12),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.add_rounded,
                      size: 20,
                      color: _textColor,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: _importProjectFile,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF78716C).withOpacity(0.12),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.file_upload_outlined,
                      size: 20,
                      color: _textColor,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => setState(() {
                    _projectSelectMode = !_projectSelectMode;
                    if (!_projectSelectMode) _selectedProjectIds.clear();
                  }),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: _projectSelectMode
                          ? _amber
                          : const Color(0xFF78716C).withOpacity(0.12),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.checklist_rounded,
                      size: 20,
                      color: _projectSelectMode ? Colors.white : _textColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_projectSelectMode) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _amberTintBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _amberTintBorder),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_selectedProjectIds.length} selected',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _accentText,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed:
                          _selectedProjectIds.isEmpty ? null : _openBatchEdit,
                      child: const Text('Batch edit'),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _projectSelectMode = false;
                        _selectedProjectIds.clear();
                      }),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (_isBatchRunning) ...[
              ExportQueueRow(done: _batchDone, total: _batchTotal),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _projectSearchController,
              onChanged: (v) => setState(() => _projectSearchQuery = v),
              decoration: InputDecoration(
                hintText: 'Search projects…',
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                suffixIcon: _projectSearchQuery.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          _projectSearchController.clear();
                          setState(() => _projectSearchQuery = '');
                        },
                      ),
                filled: true,
                fillColor: _inputBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: _borderColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: _borderColor),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: _amber),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
            if (_projects.isNotEmpty) ...[
              const SizedBox(height: 10),
              _buildProjectSortChips(),
              const SizedBox(height: 12),
              if (_filteredProjects.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No projects match "$_projectSearchQuery".',
                    style: TextStyle(fontSize: 13, color: _subColor),
                  ),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    // Fixed card height: 92px thumbnail + info row.
                    mainAxisExtent: 152,
                  ),
                  itemCount: _filteredProjects.length,
                  itemBuilder: (context, index) =>
                      _buildProjectGridCard(_filteredProjects[index]),
                ),
            ] else ...[
              const SizedBox(height: 12),
              if (query.isEmpty)
                _buildProjectsEmptyState()
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No projects match "$_projectSearchQuery".',
                    style: TextStyle(fontSize: 13, color: _subColor),
                  ),
                ),
            ],
            const SizedBox(height: 18),
            _buildProjectsPhotoEffectsSection(),
          ],
        ),
      ),
    );
  }

  /// Mockup sort chips: selected = amber bg + white text.
  Widget _buildProjectSortChips() {
    const sorts = <(String, String)>[
      ('newest', 'Newest first'),
      ('name', 'Name A–Z'),
      ('oldest', 'Oldest'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < sorts.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            InkWell(
              onTap: () => setState(() => _projectSort = sorts[i].$1),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: _projectSort == sorts[i].$1 ? _amber : _chipBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _projectSort == sorts[i].$1 ? _amber : _borderColor,
                  ),
                ),
                child: Text(
                  sorts[i].$2,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color:
                        _projectSort == sorts[i].$1 ? Colors.white : _textColor,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Mockup empty state: "No projects yet" + reason + amber New project.
  Widget _buildProjectsEmptyState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _amberTintBg,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.design_services_outlined,
                size: 30, color: _accentText),
          ),
          const SizedBox(height: 14),
          const Text(
            'No projects yet',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Every design you make will be saved here — never lost inside '
            'your phone.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: _subColor, height: 1.4),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _amber,
              foregroundColor: _onInkPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: _createNewProject,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('New project',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// Mockup project card: radius 20, 92px thumbnail, name 12px, meta
  /// 10.5px "Today • 1080 × 1080". Tap opens the project; the ⋮ menu
  /// keeps Rename / Duplicate / Share / Delete reachable.
  Widget _buildProjectGridCard(DesignProject proj) {
    final isCurrent = proj.id == _project.id;
    final thumbBytes = _projectThumbCache[proj.id];
    final day = _relativeDay(proj.updatedAt);
    final size = proj.pages.isNotEmpty
        ? '${proj.pages.first.width.round()} × '
            '${proj.pages.first.height.round()}'
        : null;
    final meta = size == null ? day : '$day • $size';
    final isSelected = _selectedProjectIds.contains(proj.id);
    return Material(
      color: _cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isSelected || isCurrent ? _brandNib : _borderColor,
          width: isSelected || isCurrent ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (_projectSelectMode) {
            setState(() {
              if (isSelected) {
                _selectedProjectIds.remove(proj.id);
              } else {
                _selectedProjectIds.add(proj.id);
              }
            });
            return;
          }
          _openExistingProject(proj);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                SizedBox(
                  height: 92,
                  width: double.infinity,
                  child: thumbBytes != null
                      ? Image.memory(
                          thumbBytes,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          cacheWidth: 480,
                          cacheHeight: 276,
                        )
                      : Container(
                          color: _amberTintBg,
                          alignment: Alignment.center,
                          child: Icon(
                            isCurrent
                                ? Icons.layers_rounded
                                : Icons.folder_open_rounded,
                            color: _accentText,
                            size: 22,
                          ),
                        ),
                ),
                if (_projectSelectMode)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: isSelected ? _amber : _cardBg,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? _amber : _borderColor,
                          width: 1.5,
                        ),
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check_rounded,
                              size: 15,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 6, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          proj.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _textColor),
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Project options',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 16,
                          color: _subColor,
                        ),
                        onSelected: (value) async {
                          if (value == 'rename') {
                            _renameProjectDialog(proj);
                          } else if (value == 'duplicate') {
                            await _duplicateProject(proj);
                          } else if (value == 'share') {
                            _shareProjectFile(proj);
                          } else if (value == 'delete') {
                            _confirmDeleteProject(proj);
                          }
                        },
                        itemBuilder: (ctx) => const [
                          PopupMenuItem(value: 'rename', child: Text('Rename')),
                          PopupMenuItem(
                              value: 'duplicate', child: Text('Duplicate')),
                          PopupMenuItem(value: 'share', child: Text('Share')),
                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: _subColor),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Duplicates a project (same flow the old projects list used).
  Future<void> _duplicateProject(DesignProject proj) async {
    final dup = DesignProject.decode(proj.encode());
    dup.id = 'proj_dup_${DateTime.now().millisecondsSinceEpoch}';
    dup.name = '${proj.name} (Copy)';
    dup.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _runWithSavingHud(
      savingTitle: 'Duplicating Project...',
      savingSubtitle: dup.name,
      savedTitle: 'Project Duplicated',
      savedSubtitle: dup.name,
      action: () async {
        await LocalProjectStore.instance.saveProject(dup);
        final list = await LocalProjectStore.instance.loadAllProjects();
        if (mounted) setState(() => _projects = list);
      },
    );
  }

  static const List<(String, String, String, bool)> _signatureFonts = [
    ('GreatVibes', 'Great Vibes', 'Royal Calligraphy', false),
    ('AlexBrush', 'Alex Brush', 'Clean Executive', false),
    ('Allura', 'Allura', 'Formal Flow', false),
    ('Sacramento', 'Sacramento', 'Fine Pen', false),
    ('Parisienne', 'Parisienne', 'Graceful Cursive', false),
    ('PinyonScript', 'Pinyon Script', 'Aristocrat', false),
    ('HerrVonMuellerhoff', 'Muellerhoff', 'Vintage Nib', false),
    ('MrDafoe', 'Mr Dafoe', 'Bold Marker', false),
    ('Satisfy', 'Satisfy', 'Classic Sign', false),
    ('DancingScript', 'Dancing Script', 'Modern Ink', false),
    ('Pacifico', 'Pacifico', 'Brush Sign', false),
    ('HomemadeApple', 'Homemade Apple', 'Handwritten', false),
    ('Caveat', 'Caveat', 'Natural Pen', false),
    ('MarckScript', 'Marck Script', 'Slanted Ink', false),
    ('Yesteryear', 'Yesteryear', 'Retro Script', false),
    ('ReenieBeanie', 'Reenie Beanie', 'Quick Ballpoint', false),
    ('NotoNastaliqUrdu', 'Urdu Nastaliq', 'Urdu Signature', true),
    ('Gulzar', 'Gulzar Urdu', 'Urdu Calligraphy', true),
  ];

  Offset _toCanonicalPadPoint(Offset localPos, Size widgetSize) {
    final sx = widgetSize.width / math.max(1.0, _sigCanvasSize.width);
    final sy = widgetSize.height / math.max(1.0, _sigCanvasSize.height);
    final scale = math.min(sx, sy);
    final dx = (widgetSize.width - _sigCanvasSize.width * scale) / 2.0;
    final dy = (widgetSize.height - _sigCanvasSize.height * scale) / 2.0;
    return Offset((localPos.dx - dx) / math.max(0.001, scale),
        (localPos.dy - dy) / math.max(0.001, scale));
  }

  void _undoSignatureStroke() {
    if (_sigStrokes.isEmpty) return;
    setState(() {
      _sigRedoStrokes.add(_sigStrokes.removeLast());
    });
  }

  void _redoSignatureStroke() {
    if (_sigRedoStrokes.isEmpty) return;
    setState(() {
      _sigStrokes.add(_sigRedoStrokes.removeLast());
    });
  }

  void _clearSignatureStrokes() {
    if (_sigStrokes.isEmpty) return;
    setState(() {
      _sigStrokes.clear();
      _sigRedoStrokes.clear();
    });
  }

  Widget _buildSignaturePenSelector({VoidCallback? onChanged}) {
    const pens = [
      ('fountain', 'Fountain Nib'),
      ('brush', 'Brush Pen'),
      ('calligraphy', 'Chisel 45°'),
      ('ballpoint', 'Ballpoint'),
      ('fineliner', 'Fine Liner'),
      ('marker', 'Soft Marker'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ...pens.map((p) {
                final selected = _sigPenType == p.$1;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(p.$2,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w600)),
                    selected: selected,
                    selectedColor: _amberTintBg,
                    backgroundColor: _chipBg,
                    checkmarkColor: _accentText,
                    side: BorderSide(
                        color: selected ? _amberTintBorder : _borderColor),
                    labelStyle:
                        TextStyle(color: selected ? _accentText : _textColor),
                    onSelected: (_) {
                      setState(() => _sigPenType = p.$1);
                      onChanged?.call();
                    },
                  ),
                );
              }),
              ChoiceChip(
                label: Text(
                  _sigAutoSmooth ? 'Auto Smooth: On' : 'Auto Smooth: Off',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700),
                ),
                selected: _sigAutoSmooth,
                selectedColor: _amberTintBg,
                backgroundColor: _chipBg,
                checkmarkColor: _accentText,
                side: BorderSide(
                    color: _sigAutoSmooth ? _amberTintBorder : _borderColor),
                labelStyle:
                    TextStyle(color: _sigAutoSmooth ? _accentText : _subColor),
                onSelected: (_) {
                  setState(() => _sigAutoSmooth = !_sigAutoSmooth);
                  onChanged?.call();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openFullScreenSignaturePad() async {
    const inkSwatches = [
      Color(0xFF0F172A),
      Color(0xFF1D4ED8),
      Color(0xFF1E3A8A),
      Color(0xFF047857),
      Color(0xFFB91C1C),
    ];

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (routeCtx) {
          return StatefulBuilder(
            builder: (ctx, setModalState) {
              return Scaffold(
                backgroundColor:
                    _isDark ? const Color(0xFF12141A) : const Color(0xFFF6F4EF),
                appBar: AppBar(
                  backgroundColor: _cardBg,
                  leading: IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                  title: const Text('Draw Signature',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  actions: [
                    IconButton(
                      tooltip: 'Undo',
                      onPressed: _sigStrokes.isEmpty
                          ? null
                          : () {
                              _undoSignatureStroke();
                              setModalState(() {});
                            },
                      icon: const Icon(Icons.undo_rounded),
                    ),
                    IconButton(
                      tooltip: 'Redo',
                      onPressed: _sigRedoStrokes.isEmpty
                          ? null
                          : () {
                              _redoSignatureStroke();
                              setModalState(() {});
                            },
                      icon: const Icon(Icons.redo_rounded),
                    ),
                    IconButton(
                      tooltip: 'Clear All',
                      onPressed: _sigStrokes.isEmpty
                          ? null
                          : () {
                              _clearSignatureStrokes();
                              setModalState(() {});
                            },
                      icon: const Icon(Icons.delete_outline_rounded,
                          color: Colors.redAccent),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 10, left: 4),
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: _inkPrimary,
                          foregroundColor: _onInkPrimary,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.check_rounded, size: 17),
                        label: const Text('Done',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ),
                body: SafeArea(
                  child: Column(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final padSize = Size(
                                  constraints.maxWidth, constraints.maxHeight);
                              if (_sigStrokes.isEmpty) {
                                _sigCanvasSize = padSize;
                              }
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: Container(
                                  width: padSize.width,
                                  height: padSize.height,
                                  decoration: BoxDecoration(
                                    color: _sigTransparentBg
                                        ? const Color(0xFFF8FAFC)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                        color: _amber.withOpacity(0.75),
                                        width: 1.6),
                                  ),
                                  child: Stack(
                                    children: [
                                      Positioned(
                                        left: 24,
                                        right: 24,
                                        bottom: padSize.height * 0.28,
                                        child: Container(
                                          height: 1,
                                          color: const Color(0xFFCBD5E1),
                                        ),
                                      ),
                                      if (_sigStrokes.isEmpty)
                                        const Center(
                                          child: Text(
                                            'Draw your signature freely with your finger',
                                            style: TextStyle(
                                                fontSize: 14,
                                                color: Color(0xFF94A3B8)),
                                          ),
                                        ),
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onPanStart: (d) {
                                          if (_sigStrokes.isEmpty) {
                                            _sigCanvasSize = padSize;
                                          }
                                          final pt = _toCanonicalPadPoint(
                                              d.localPosition, padSize);
                                          _sigCurrentStroke = [
                                            _SigPoint(
                                                pt,
                                                DateTime.now()
                                                    .millisecondsSinceEpoch)
                                          ];
                                          _sigRedoStrokes.clear();
                                          _sigStrokes.add(_SigStroke(
                                            points: _sigCurrentStroke!,
                                            color: _sigInkColor,
                                            width: _sigPenWidth,
                                            penType: _sigPenType,
                                          ));
                                          setModalState(() {});
                                          setState(() {});
                                        },
                                        onPanUpdate: (d) {
                                          if (_sigCurrentStroke == null) return;
                                          final pt = _toCanonicalPadPoint(
                                              d.localPosition, padSize);
                                          final prev =
                                              _sigCurrentStroke!.last.pos;
                                          if ((pt - prev).distance < 2.0)
                                            return;
                                          _sigCurrentStroke!.add(_SigPoint(
                                              pt,
                                              DateTime.now()
                                                  .millisecondsSinceEpoch));
                                          setModalState(() {});
                                          setState(() {});
                                        },
                                        onPanEnd: (_) {
                                          if (_sigAutoSmooth &&
                                              _sigStrokes.isNotEmpty) {
                                            final last = _sigStrokes.last;
                                            last.points =
                                                _smoothSigPoints(last.points);
                                            setModalState(() {});
                                            setState(() {});
                                          }
                                          _sigCurrentStroke = null;
                                        },
                                        child: CustomPaint(
                                          painter: _SignaturePadPainter(
                                              _sigStrokes, _sigCanvasSize),
                                          size: padSize,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                        decoration: BoxDecoration(
                          color: _cardBg,
                          border: Border(top: BorderSide(color: _borderColor)),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildSignaturePenSelector(
                                onChanged: () => setModalState(() {})),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Text('Ink:',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: _subColor)),
                                const SizedBox(width: 8),
                                ...inkSwatches.map(
                                  (c) => Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: GestureDetector(
                                      onTap: () {
                                        setState(() => _sigInkColor = c);
                                        setModalState(() {});
                                      },
                                      child: Container(
                                        width: 28,
                                        height: 28,
                                        decoration: BoxDecoration(
                                          color: c,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: _sigInkColor == c
                                                ? _amber
                                                : _borderColor,
                                            width: _sigInkColor == c ? 3 : 1.2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                _choicePill(
                                  label: _sigTransparentBg
                                      ? 'Transparent'
                                      : 'White BG',
                                  selected: _sigTransparentBg,
                                  onTap: () {
                                    setState(() =>
                                        _sigTransparentBg = !_sigTransparentBg);
                                    setModalState(() {});
                                  },
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                SizedBox(
                                  width: 68,
                                  child: Text('Pen Size',
                                      style: TextStyle(
                                          fontSize: 12, color: _subColor)),
                                ),
                                Expanded(
                                  child: Slider(
                                    value: _sigPenWidth.clamp(2.0, 14.0),
                                    min: 2.0,
                                    max: 14.0,
                                    activeColor: _amber,
                                    onChanged: (v) {
                                      // L1: the modal rebuilds itself via
                                      // setModalState; the studio behind
                                      // it does not need to rebuild (and
                                      // must not — that is all five tabs).
                                      _sigPenWidth = v;
                                      setModalState(() {});
                                    },
                                  ),
                                ),
                                SizedBox(
                                  width: 32,
                                  child: Text('${_sigPenWidth.round()}',
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<Uint8List?> _renderSignaturePngBytes({bool? forceTransparent}) async {
    final useTransparent = forceTransparent ?? _sigTransparentBg;
    const w = 1100.0;
    const h = 420.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));
    if (!useTransparent) {
      canvas.drawRect(
          const Rect.fromLTWH(0, 0, w, h), Paint()..color = Colors.white);
    }
    if (_sigMode == 0) {
      final raw = _sigTextController.text.trim();
      final text = raw.isEmpty ? 'Signature' : raw;
      final isRtl = RegExp(r'[\u0600-\u06FF]').hasMatch(text) ||
          _sigFontFamily == 'NotoNastaliqUrdu' ||
          _sigFontFamily == 'Gulzar';
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: _sigFontFamily,
            fontSize: _sigFontSize * 1.35,
            fontWeight: _sigBold ? FontWeight.bold : FontWeight.normal,
            fontStyle:
                (_sigSlanted && !isRtl) ? FontStyle.italic : FontStyle.normal,
            color: _sigInkColor,
            letterSpacing: _sigLetterSpacing,
            height: isRtl ? 2.0 : 1.3,
          ),
        ),
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: w - 80);
      tp.paint(canvas, Offset((w - tp.width) / 2, (h - tp.height) / 2));
    } else if (_sigStrokes.isNotEmpty) {
      double minX = double.infinity, minY = double.infinity;
      double maxX = -double.infinity, maxY = -double.infinity;
      for (final s in _sigStrokes) {
        for (final pt in s.points) {
          if (pt.pos.dx < minX) minX = pt.pos.dx;
          if (pt.pos.dy < minY) minY = pt.pos.dy;
          if (pt.pos.dx > maxX) maxX = pt.pos.dx;
          if (pt.pos.dy > maxY) maxY = pt.pos.dy;
        }
      }
      final bw = math.max(20.0, maxX - minX);
      final bh = math.max(20.0, maxY - minY);
      const pad = 44.0;
      final scale = math.min((w - pad * 2) / bw, (h - pad * 2) / bh);
      final offX = (w - bw * scale) / 2.0 - minX * scale;
      final offY = (h - bh * scale) / 2.0 - minY * scale;

      _paintSignatureStrokeList(
        canvas,
        _sigStrokes,
        scale: scale,
        offsetX: offX,
        offsetY: offY,
        widthMultiplier: math.min(2.6, math.max(1.2, scale * 0.85)),
      );
    }
    final uiImg = await recorder.endRecording().toImage(w.toInt(), h.toInt());
    final byteData = await uiImg.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _reprocessScannedSignature() async {
    final rawPath = _sigScanRawPath;
    if (rawPath == null) return;
    if (mounted) setState(() => _sigScanProcessing = true);
    try {
      final png = await extractScannedSignatureOffline(
        ScanSignatureRequest(
          filePath: rawPath,
          sensitivity: _sigScanSensitivity,
          recolorArgb: _sigScanRecolor?.value,
          autoTrim: _sigScanAutoTrim,
          transparentBg: _sigTransparentBg,
        ),
      );
      if (mounted && _sigScanRawPath == rawPath) {
        setState(() => _sigScanProcessedBytes = png);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not clean scanned signature: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _sigScanProcessing = false);
    }
  }

  Future<void> _scanSignatureWithDocScanner() async {
    DocumentScanner? scanner;
    try {
      final options = DocumentScannerOptions(
        documentFormat: DocumentFormat.jpeg,
        mode: ScannerMode.full,
        pageLimit: 1,
        isGalleryImport: true,
      );
      scanner = DocumentScanner(options: options);
      final result = await scanner.scanDocument();
      if (result.images.isNotEmpty) {
        setState(() {
          _sigScanRawPath = result.images.first;
          _sigScanShowOriginal = false;
        });
        await _reprocessScannedSignature();
      }
    } on PlatformException catch (e) {
      final msg = e.message ?? '';
      if (!msg.toLowerCase().contains('cancel') && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Scanner: ${msg.isEmpty ? e.code : msg}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Scanner unavailable: $e')),
        );
      }
    } finally {
      try {
        await scanner?.close();
      } catch (_) {}
    }
  }

  Future<void> _pickScannedSignatureImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      if (picked == null) return;
      setState(() {
        _sigScanRawPath = picked.path;
        _sigScanShowOriginal = false;
      });
      await _reprocessScannedSignature();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Image picker error: $e')),
        );
      }
    }
  }

  Future<void> _addSignatureToProjectCanvas() async {
    if (_sigMode == 1 && _sigStrokes.isEmpty) return;
    if (_sigMode == 2 && _sigScanRawPath == null) return;
    await _runWithSavingHud(
      savingTitle: _sigMode == 2
          ? 'Placing Scanned Signature...'
          : 'Saving Signature...',
      savedTitle: 'Signature Added',
      savedSubtitle: 'Placed on Studio Canvas',
      action: () async {
        Uint8List? bytes;
        if (_sigMode == 2 && _sigScanRawPath != null) {
          bytes = await extractScannedSignatureOffline(
            ScanSignatureRequest(
              filePath: _sigScanRawPath!,
              sensitivity: _sigScanSensitivity,
              recolorArgb: _sigScanRecolor?.value,
              autoTrim: _sigScanAutoTrim,
              transparentBg: true,
            ),
          );
        } else {
          bytes = await _renderSignaturePngBytes(forceTransparent: true);
        }
        if (bytes == null) throw Exception('Signature render failed');
        final docsDir = await getApplicationDocumentsDirectory();
        final assetsDir = Directory(p.join(docsDir.path, 'qalamix_assets'));
        if (!assetsDir.existsSync()) assetsDir.createSync(recursive: true);
        final filePath = p.join(
            assetsDir.path, 'sig_${DateTime.now().microsecondsSinceEpoch}.png');
        await File(filePath).writeAsBytes(bytes);

        double targetW = _page.width * 0.55;
        double targetH = targetW * (420.0 / 1100.0);
        if (_sigMode == 2) {
          final decoded = img.decodeImage(bytes);
          if (decoded != null && decoded.width > 0 && decoded.height > 0) {
            final aspect = decoded.width / decoded.height;
            targetW = _page.width * 0.52;
            targetH = targetW / aspect;
            if (targetH > _page.height * 0.36) {
              targetH = _page.height * 0.36;
              targetW = targetH * aspect;
            }
          }
        }

        final sigLabel = _sigTextController.text.trim();
        final layer = DesignLayer(
          id: 'sig_${DateTime.now().microsecondsSinceEpoch}',
          name: _sigMode == 0
              ? 'Sign: ${sigLabel.isEmpty ? 'Signature' : sigLabel}'
              : _sigMode == 2
                  ? 'Scanned Signature'
                  : 'Drawn Signature',
          type: LayerType.image,
          x: (_page.width - targetW) / 2,
          y: _page.height * 0.65,
          width: targetW,
          height: targetH,
          localImagePath: filePath,
          aspectLocked: true,
          objectFit: BoxFit.contain,
        );
        if (mounted) {
          setState(() {
            _page.layers.add(layer);
            _selectedLayerId = layer.id;
            _panelKind = _StudioPanel.advanced;
            _sheetExpanded = true;
            _sheetTall = false;
            _inStudio = true;
          });
        }
        await _saveCurrentProject(showToast: false);
      },
    );
  }

  Future<void> _exportSignaturePng({required bool shareOnly}) async {
    if (_sigMode == 1 && _sigStrokes.isEmpty) return;
    if (_sigMode == 2 && _sigScanRawPath == null) return;
    await _runWithSavingHud(
      savingTitle:
          shareOnly ? 'Preparing Signature...' : 'Saving Signature PNG...',
      savedTitle: shareOnly ? 'Ready to Share' : 'Signature Saved',
      savedSubtitle: shareOnly ? 'PNG ready' : 'Saved to Gallery',
      action: () async {
        final bytes = _sigMode == 2 && _sigScanRawPath != null
            ? await extractScannedSignatureOffline(
                ScanSignatureRequest(
                  filePath: _sigScanRawPath!,
                  sensitivity: _sigScanSensitivity,
                  recolorArgb: _sigScanRecolor?.value,
                  autoTrim: _sigScanAutoTrim,
                  transparentBg: _sigTransparentBg,
                ),
              )
            : await _renderSignaturePngBytes();
        if (bytes == null) throw Exception('Signature render failed');
        final fileName =
            'qalamix_signature_${DateTime.now().millisecondsSinceEpoch}.png';
        final tmpDir = await getTemporaryDirectory();
        final tmpPath = p.join(tmpDir.path, fileName);
        await File(tmpPath).writeAsBytes(bytes);
        if (shareOnly) {
          await Share.shareXFiles([XFile(tmpPath)], text: 'Digital Signature');
        } else {
          await _saveBytesToDeviceGallery(bytes, fileName);
        }
      },
    );
  }

  Future<Uint8List?> _renderStampPngBytes({bool? forceTransparent}) async {
    final useTransparent = forceTransparent ?? _stampTransparentBg;
    const size = 640.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));
    if (!useTransparent) {
      canvas.drawRect(
          const Rect.fromLTWH(0, 0, size, size), Paint()..color = Colors.white);
    }
    _StampPainter(
      shape: _stampShape,
      org: _stampOrgCtrl.text,
      status: _stampStatusCtrl.text,
      sub: _stampSubCtrl.text,
      inkColor: _stampInkColor,
      showDate: _stampShowDate,
      transparentBg: useTransparent,
    ).paint(canvas, const Size(size, size));
    final uiImg =
        await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final byteData = await uiImg.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _addStampToProjectCanvas() async {
    final bytes = await _renderStampPngBytes(forceTransparent: true);
    if (bytes == null) return;
    final docsDir = await getApplicationDocumentsDirectory();
    final assetsDir = Directory(p.join(docsDir.path, 'qalamix_assets'));
    if (!assetsDir.existsSync()) assetsDir.createSync(recursive: true);
    final filePath = p.join(
        assetsDir.path, 'stamp_${DateTime.now().microsecondsSinceEpoch}.png');
    await File(filePath).writeAsBytes(bytes);

    final targetDim = math.min(_page.width, _page.height) * 0.32;
    final layer = DesignLayer(
      id: 'stamp_${DateTime.now().microsecondsSinceEpoch}',
      name:
          'Stamp: ${_stampStatusCtrl.text.trim().isEmpty ? 'Seal' : _stampStatusCtrl.text.trim()}',
      type: LayerType.image,
      x: (_page.width - targetDim) * 0.85,
      y: (_page.height - targetDim) * 0.82,
      width: targetDim,
      height: targetDim,
      localImagePath: filePath,
      aspectLocked: true,
      objectFit: BoxFit.contain,
    );
    _pushUndoSnapshot();
    setState(() {
      _page.layers.add(layer);
      _selectedLayerId = layer.id;
      _panelKind = _StudioPanel.advanced;
      _sheetExpanded = true;
      _sheetTall = false;
      _inStudio = true;
    });
    await _runWithSavingHud(
      savingTitle: 'Saving Stamp...',
      savedTitle: 'Official Stamp Saved',
      savedSubtitle: 'Placed on Studio Canvas',
      action: () => _saveCurrentProject(showToast: false),
    );
  }

  Future<void> _exportStampPng({required bool shareOnly}) async {
    await _runWithSavingHud(
      savingTitle: shareOnly ? 'Preparing Stamp...' : 'Saving Stamp PNG...',
      savedTitle: shareOnly ? 'Ready to Share' : 'Stamp Saved',
      savedSubtitle: shareOnly ? 'PNG ready' : 'Saved to Gallery',
      action: () async {
        final bytes = await _renderStampPngBytes();
        if (bytes == null) throw Exception('Stamp render failed');
        final fileName =
            'qalamix_stamp_${DateTime.now().millisecondsSinceEpoch}.png';
        final tmpDir = await getTemporaryDirectory();
        final tmpPath = p.join(tmpDir.path, fileName);
        await File(tmpPath).writeAsBytes(bytes);
        if (shareOnly) {
          await Share.shareXFiles([XFile(tmpPath)], text: 'Official Stamp');
        } else {
          await _saveBytesToDeviceGallery(bytes, fileName);
        }
      },
    );
  }

  Widget _buildSignatureView() {
    const inkSwatches = [
      Color(0xFF0F172A),
      Color(0xFF1D4ED8),
      Color(0xFF1E3A8A),
      Color(0xFF047857),
      Color(0xFFB91C1C),
    ];
    final raw = _sigTextController.text.trim();
    final previewText = raw.isEmpty ? 'Signature' : raw;
    final isRtl = RegExp(r'[\u0600-\u06FF]').hasMatch(previewText) ||
        _sigFontFamily == 'NotoNastaliqUrdu' ||
        _sigFontFamily == 'Gulzar';
    const paperPreviewBg = Color(0xFFF8FAFC);

    Widget sigTabBtn(int idx, IconData icon, String label) {
      final sel = _sigMode == idx;
      return Expanded(
        child: InkWell(
          onTap: () => setState(() => _sigMode = idx),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            decoration: BoxDecoration(
              color: sel ? _amberTintBg : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: sel ? Border.all(color: _amberTintBorder) : null,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: sel ? _accentText : _subColor,
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.w600,
                      color: sel ? _accentText : _textColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _amberTintBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _amberTintBorder),
                    ),
                    child: Icon(
                      _sigMode == 3
                          ? Icons.verified_outlined
                          : _sigMode == 2
                              ? Icons.document_scanner_rounded
                              : Icons.draw_rounded,
                      color: _accentText,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sign & Official Seal Studio',
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: _textColor),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Type Fonts · Smooth Draw · Scan Sign · Stamp / مہر',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: _subColor),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: _chipBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _borderColor),
                ),
                child: Row(
                  children: [
                    sigTabBtn(0, Icons.title_rounded, '18 Fonts'),
                    sigTabBtn(1, Icons.draw_rounded, 'Draw'),
                    sigTabBtn(2, Icons.document_scanner_rounded, 'Scan Sign'),
                    sigTabBtn(3, Icons.verified_outlined, 'Stamp'),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_sigMode == 0)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _sigTextController,
                    textDirection:
                        isRtl ? TextDirection.rtl : TextDirection.ltr,
                    onChanged: (_) {
                      setState(() {});
                      _scheduleSignSealAutosave();
                    },
                    decoration: const InputDecoration(
                      labelText: 'Enter Signature Name (English / Urdu)',
                      hintText: 'Your Name / دستخط',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    height: 140,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _sigTransparentBg ? paperPreviewBg : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: Stack(
                      children: [
                        Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              previewText,
                              textDirection:
                                  isRtl ? TextDirection.rtl : TextDirection.ltr,
                              style: TextStyle(
                                fontFamily: _sigFontFamily,
                                fontSize: _sigFontSize,
                                fontWeight: _sigBold
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                fontStyle: (_sigSlanted && !isRtl)
                                    ? FontStyle.italic
                                    : FontStyle.normal,
                                letterSpacing: _sigLetterSpacing,
                                height: isRtl ? 2.0 : 1.3,
                                color: _sigInkColor,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.06),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _sigTransparentBg
                                  ? 'Transparent PNG'
                                  : 'White Paper',
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF475569)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text('Ink Color:',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _subColor)),
                      const SizedBox(width: 10),
                      ...inkSwatches.map(
                        (c) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () {
                              setState(() => _sigInkColor = c);
                              _scheduleSignSealAutosave();
                            },
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color:
                                      _sigInkColor == c ? _amber : _borderColor,
                                  width: _sigInkColor == c ? 3 : 1.2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _SliderRow(
                    'Size',
                    _sigFontSize,
                    42,
                    130,
                    (v) => setState(() => _sigFontSize = v),
                    onChangeEnd: (_) => _scheduleSignSealAutosave(),
                  ),
                  _SliderRow(
                    'Spacing',
                    _sigLetterSpacing,
                    -4,
                    12,
                    (v) => setState(() => _sigLetterSpacing = v),
                    onChangeEnd: (_) => _scheduleSignSealAutosave(),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _choicePill(
                        label: 'Slant',
                        selected: _sigSlanted,
                        onTap: () {
                          setState(() => _sigSlanted = !_sigSlanted);
                          _scheduleSignSealAutosave();
                        },
                      ),
                      _choicePill(
                        label: 'Bold Ink',
                        selected: _sigBold,
                        onTap: () {
                          setState(() => _sigBold = !_sigBold);
                          _scheduleSignSealAutosave();
                        },
                      ),
                      _choicePill(
                        label: _sigTransparentBg
                            ? 'BG: Transparent'
                            : 'BG: White Paper',
                        selected: _sigTransparentBg,
                        onTap: () {
                          setState(
                              () => _sigTransparentBg = !_sigTransparentBg);
                          _scheduleSignSealAutosave();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        else if (_sigMode == 1)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: _amber.withOpacity(0.8)),
                        foregroundColor: _accentText,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _openFullScreenSignaturePad,
                      icon: const Icon(Icons.open_in_full_rounded, size: 17),
                      label: const Text(
                          'Open Full-Screen Draw Pad (Easier Signing)',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      ...inkSwatches.map(
                        (c) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => setState(() => _sigInkColor = c),
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color:
                                      _sigInkColor == c ? _amber : _borderColor,
                                  width: _sigInkColor == c ? 3 : 1.2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Undo',
                        onPressed:
                            _sigStrokes.isEmpty ? null : _undoSignatureStroke,
                        icon: const Icon(Icons.undo_rounded),
                      ),
                      IconButton(
                        tooltip: 'Redo',
                        onPressed: _sigRedoStrokes.isEmpty
                            ? null
                            : _redoSignatureStroke,
                        icon: const Icon(Icons.redo_rounded),
                      ),
                      IconButton(
                        tooltip: 'Clear',
                        onPressed:
                            _sigStrokes.isEmpty ? null : _clearSignatureStrokes,
                        icon: const Icon(Icons.delete_outline_rounded,
                            color: Colors.redAccent),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _buildSignaturePenSelector(
                      onChanged: _scheduleSignSealAutosave),
                  _SliderRow(
                    'Pen Size',
                    _sigPenWidth,
                    2,
                    14,
                    (v) => setState(() => _sigPenWidth = v),
                    onChangeEnd: (_) => _scheduleSignSealAutosave(),
                  ),
                  LayoutBuilder(
                    builder: (context, padConstraints) {
                      final padW = padConstraints.maxWidth;
                      const padH = 195.0;
                      final padSize = Size(padW, padH);
                      if (_sigStrokes.isEmpty) {
                        _sigCanvasSize = padSize;
                      }
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: padW,
                          height: padH,
                          decoration: BoxDecoration(
                            color: _sigTransparentBg
                                ? paperPreviewBg
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: _amber.withOpacity(0.7), width: 1.4),
                          ),
                          child: Stack(
                            children: [
                              Positioned(
                                left: 22,
                                right: 22,
                                bottom: 42,
                                child: IgnorePointer(
                                  child: Container(
                                    height: 1,
                                    color: const Color(0xFF94A3B8)
                                        .withOpacity(0.45),
                                  ),
                                ),
                              ),
                              if (_sigStrokes.isEmpty)
                                const Center(
                                  child: Text(
                                    'Sign above the line or open Big Pad',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFF94A3B8)),
                                  ),
                                ),
                              GestureDetector(
                                onPanStart: (d) => setState(() {
                                  if (_sigStrokes.isEmpty)
                                    _sigCanvasSize = padSize;
                                  final pt = _toCanonicalPadPoint(
                                      d.localPosition, padSize);
                                  _sigCurrentStroke = [
                                    _SigPoint(pt,
                                        DateTime.now().millisecondsSinceEpoch)
                                  ];
                                  _sigRedoStrokes.clear();
                                  _sigStrokes.add(_SigStroke(
                                    points: _sigCurrentStroke!,
                                    color: _sigInkColor,
                                    width: _sigPenWidth,
                                    penType: _sigPenType,
                                  ));
                                }),
                                onPanUpdate: (d) {
                                  if (_sigCurrentStroke == null) return;
                                  final pt = _toCanonicalPadPoint(
                                      d.localPosition, padSize);
                                  final prev = _sigCurrentStroke!.last.pos;
                                  if ((pt - prev).distance < 2.0) return;
                                  setState(() => _sigCurrentStroke!.add(
                                      _SigPoint(
                                          pt,
                                          DateTime.now()
                                              .millisecondsSinceEpoch)));
                                },
                                onPanEnd: (_) {
                                  if (_sigAutoSmooth &&
                                      _sigStrokes.isNotEmpty) {
                                    setState(() {
                                      _sigStrokes.last.points =
                                          _smoothSigPoints(
                                              _sigStrokes.last.points);
                                    });
                                  }
                                  _sigCurrentStroke = null;
                                },
                                child: CustomPaint(
                                  painter: _SignaturePadPainter(
                                      _sigStrokes, _sigCanvasSize),
                                  size: padSize,
                                ),
                              ),
                              Positioned(
                                right: 6,
                                bottom: 6,
                                child: InkWell(
                                  onTap: _openFullScreenSignaturePad,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withOpacity(0.72),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.fullscreen_rounded,
                                            size: 15, color: Colors.white),
                                        SizedBox(width: 4),
                                        Text('Big Pad',
                                            style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: Colors.white)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  _choicePill(
                    label: _sigTransparentBg
                        ? 'BG: Transparent PNG'
                        : 'BG: White Paper',
                    selected: _sigTransparentBg,
                    onTap: () {
                      setState(() => _sigTransparentBg = !_sigTransparentBg);
                      _scheduleSignSealAutosave();
                    },
                  ),
                ],
              ),
            ),
          )
        else if (_sigMode == 2)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Paper Signature Scanner',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: _textColor),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Scan your signature from white paper with ML Kit Scanner — shadows & paper background are removed automatically.',
                    style: TextStyle(fontSize: 12, color: _subColor),
                  ),
                  const SizedBox(height: 12),
                  if (_sigScanRawPath == null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 22),
                      decoration: BoxDecoration(
                        color: _cardBg,
                        borderRadius: BorderRadius.circular(16),
                        border:
                            Border.all(color: _scannerTealBorder, width: 1.3),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              color: _scannerTealBg,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: _scannerTealBorder),
                            ),
                            child: Icon(Icons.document_scanner_rounded,
                                color: _scannerTeal, size: 26),
                          ),
                          const SizedBox(height: 11),
                          Text(
                            'Scan Handwritten Signature',
                            style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: _textColor),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Sign on plain paper, scan cleanly, and export a transparent PNG cutout.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: _subColor),
                          ),
                          const SizedBox(height: 15),
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: _inkPrimary,
                                foregroundColor: _onInkPrimary,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12)),
                              ),
                              onPressed: _scanSignatureWithDocScanner,
                              icon: Icon(Icons.document_scanner_outlined,
                                  size: 18, color: _brandNibOnInk),
                              label: const Text('Scan with Document Scanner',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(height: 9),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: _amberTintBg,
                                    foregroundColor: _brandNibInk,
                                    side: BorderSide(color: _amberTintBorder),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                  onPressed: () => _pickScannedSignatureImage(
                                      ImageSource.camera),
                                  icon: Icon(Icons.camera_alt_outlined,
                                      size: 16, color: _brandNibInk),
                                  label: const Text('Camera',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700)),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: _scannerTealBg,
                                    foregroundColor: _scannerTeal,
                                    side: BorderSide(color: _scannerTealBorder),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                  onPressed: () => _pickScannedSignatureImage(
                                      ImageSource.gallery),
                                  icon: Icon(Icons.photo_library_outlined,
                                      size: 16, color: _scannerTeal),
                                  label: const Text('Gallery',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700)),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                  else ...[
                    Container(
                      width: double.infinity,
                      height: 195,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _sigScanShowOriginal
                            ? _inputBg
                            : (_sigTransparentBg
                                ? paperPreviewBg
                                : Colors.white),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _borderColor),
                      ),
                      child: Stack(
                        children: [
                          Center(
                            child: _sigScanShowOriginal
                                ? Image.file(File(_sigScanRawPath!),
                                    fit: BoxFit.contain,
                                    cacheWidth: 900,
                                    cacheHeight: 900)
                                : (_sigScanProcessedBytes != null
                                    ? Image.memory(
                                        _sigScanProcessedBytes!,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                        cacheWidth: 900,
                                        cacheHeight: 900,
                                      )
                                    : const SizedBox.shrink()),
                          ),
                          if (_sigScanProcessing)
                            Positioned(
                              right: 0,
                              top: 0,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.75),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Cleaning...',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _choicePill(
                          label: 'Re-scan',
                          selected: false,
                          onTap: _scanSignatureWithDocScanner,
                        ),
                        _choicePill(
                          label: 'Gallery',
                          selected: false,
                          onTap: () =>
                              _pickScannedSignatureImage(ImageSource.gallery),
                        ),
                        _choicePill(
                          label: _sigScanShowOriginal
                              ? 'Showing Original'
                              : 'Compare Original',
                          selected: _sigScanShowOriginal,
                          onTap: () => setState(() =>
                              _sigScanShowOriginal = !_sigScanShowOriginal),
                        ),
                        _choicePill(
                          label: 'Clear',
                          selected: false,
                          onTap: () => setState(() {
                            _sigScanRawPath = null;
                            _sigScanProcessedBytes = null;
                            _sigScanShowOriginal = false;
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _SliderRow(
                      'Paper Clean',
                      _sigScanSensitivity,
                      15,
                      92,
                      (v) => setState(() => _sigScanSensitivity = v),
                      onChangeEnd: (_) => _reprocessScannedSignature(),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text('Ink:',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _subColor)),
                        const SizedBox(width: 8),
                        _choicePill(
                          label: 'Original',
                          selected: _sigScanRecolor == null,
                          onTap: () {
                            setState(() => _sigScanRecolor = null);
                            _reprocessScannedSignature();
                          },
                        ),
                        const SizedBox(width: 8),
                        ...inkSwatches.map(
                          (c) => Padding(
                            padding: const EdgeInsets.only(right: 7),
                            child: GestureDetector(
                              onTap: () {
                                setState(() => _sigScanRecolor = c);
                                _reprocessScannedSignature();
                              },
                              child: Container(
                                width: 25,
                                height: 25,
                                decoration: BoxDecoration(
                                  color: c,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _sigScanRecolor == c
                                        ? _brandNib
                                        : _borderColor,
                                    width: _sigScanRecolor == c ? 2.8 : 1.2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _choicePill(
                          label: _sigScanAutoTrim
                              ? 'Auto-Trim: On'
                              : 'Auto-Trim: Off',
                          selected: _sigScanAutoTrim,
                          onTap: () {
                            setState(
                                () => _sigScanAutoTrim = !_sigScanAutoTrim);
                            _reprocessScannedSignature();
                          },
                        ),
                        _choicePill(
                          label: _sigTransparentBg
                              ? 'BG: Transparent PNG'
                              : 'BG: White Paper',
                          selected: _sigTransparentBg,
                          onTap: () {
                            setState(
                                () => _sigTransparentBg = !_sigTransparentBg);
                            _reprocessScannedSignature();
                          },
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 210,
                      height: 210,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color:
                            _stampTransparentBg ? paperPreviewBg : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: CustomPaint(
                        painter: _StampPainter(
                          shape: _stampShape,
                          org: _stampOrgCtrl.text,
                          status: _stampStatusCtrl.text,
                          sub: _stampSubCtrl.text,
                          inkColor: _stampInkColor,
                          showDate: _stampShowDate,
                          transparentBg: _stampTransparentBg,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _choicePill(
                          label: 'Round Seal',
                          selected: _stampShape == 'round',
                          onTap: () {
                            setState(() => _stampShape = 'round');
                            _scheduleSignSealAutosave();
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _choicePill(
                          label: 'Oval Stamp',
                          selected: _stampShape == 'oval',
                          onTap: () {
                            setState(() => _stampShape = 'oval');
                            _scheduleSignSealAutosave();
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _choicePill(
                          label: 'Box Stamp',
                          selected: _stampShape == 'box',
                          onTap: () {
                            setState(() => _stampShape = 'box');
                            _scheduleSignSealAutosave();
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _stampOrgCtrl,
                    onChanged: (_) {
                      setState(() {});
                      _scheduleSignSealAutosave();
                    },
                    decoration: const InputDecoration(
                      labelText: 'Organization Name (Top)',
                      hintText: 'Organization Name',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _stampStatusCtrl,
                    onChanged: (_) {
                      setState(() {});
                      _scheduleSignSealAutosave();
                    },
                    decoration: const InputDecoration(
                      labelText: 'Center Badge (Status)',
                      hintText: 'APPROVED / VERIFIED',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      'APPROVED',
                      'VERIFIED',
                      'ORIGINAL',
                      'منظور شدہ',
                      'وصول پایا'
                    ]
                        .map(
                          (preset) => _choicePill(
                            label: preset,
                            selected: _stampStatusCtrl.text == preset,
                            onTap: () {
                              setState(() => _stampStatusCtrl.text = preset);
                              _scheduleSignSealAutosave();
                            },
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _stampSubCtrl,
                    onChanged: (_) {
                      setState(() {});
                      _scheduleSignSealAutosave();
                    },
                    decoration: const InputDecoration(
                      labelText: 'City / Reg No. (Bottom)',
                      hintText: 'City or Reg No.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text('Ink:',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _subColor)),
                      const SizedBox(width: 8),
                      ...[
                        const Color(0xFF1E3A8A),
                        const Color(0xFFB91C1C),
                        const Color(0xFF047857),
                        const Color(0xFF0F172A),
                      ].map(
                        (c) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () {
                              setState(() => _stampInkColor = c);
                              _scheduleSignSealAutosave();
                            },
                            child: Container(
                              width: 26,
                              height: 26,
                              margin: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _stampInkColor == c
                                      ? _amber
                                      : _borderColor,
                                  width: _stampInkColor == c ? 3 : 1.2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      _choicePill(
                        label: _stampShowDate ? 'Date: On' : 'Date: Off',
                        selected: _stampShowDate,
                        onTap: () {
                          setState(() => _stampShowDate = !_stampShowDate);
                          _scheduleSignSealAutosave();
                        },
                      ),
                      const SizedBox(width: 6),
                      _choicePill(
                        label: _stampTransparentBg ? 'Clear PNG' : 'White',
                        selected: _stampTransparentBg,
                        onTap: () {
                          setState(
                              () => _stampTransparentBg = !_stampTransparentBg);
                          _scheduleSignSealAutosave();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _inkPrimary,
              foregroundColor: _onInkPrimary,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: _sigMode == 3
                ? _addStampToProjectCanvas
                : ((_sigMode == 1 && _sigStrokes.isEmpty) ||
                        (_sigMode == 2 &&
                            (_sigScanProcessedBytes == null ||
                                _sigScanProcessing)))
                    ? null
                    : _addSignatureToProjectCanvas,
            icon: const Icon(Icons.add_to_photos_outlined, size: 18),
            label: Text(
              _sigMode == 3
                  ? 'Add Stamp (مہر) to Studio Canvas'
                  : _sigMode == 2
                      ? 'Add Scanned Signature to Canvas'
                      : 'Add Signature to Studio Canvas',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _borderColor),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: ((_sigMode == 1 && _sigStrokes.isEmpty) ||
                          (_sigMode == 2 &&
                              (_sigScanProcessedBytes == null ||
                                  _sigScanProcessing)))
                      ? null
                      : () => _sigMode == 3
                          ? _exportStampPng(shareOnly: false)
                          : _exportSignaturePng(shareOnly: false),
                  icon: const Icon(Icons.save_alt_rounded, size: 18),
                  label: const Text('Save PNG'),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 44,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _borderColor),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: ((_sigMode == 1 && _sigStrokes.isEmpty) ||
                          (_sigMode == 2 &&
                              (_sigScanProcessedBytes == null ||
                                  _sigScanProcessing)))
                      ? null
                      : () => _sigMode == 3
                          ? _exportStampPng(shareOnly: true)
                          : _exportSignaturePng(shareOnly: true),
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: const Text('Share'),
                ),
              ),
            ),
          ],
        ),
        if (_sigMode == 0) ...[
          const SizedBox(height: 16),
          const Text('Signature Fonts (18 Styles)',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.5,
            ),
            itemCount: _signatureFonts.length,
            itemBuilder: (ctx, i) {
              final f = _signatureFonts[i];
              final sel = f.$1 == _sigFontFamily;
              return InkWell(
                onTap: () => setState(() => _sigFontFamily = f.$1),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: sel ? _amber.withOpacity(0.14) : _cardBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: sel ? _amber : _borderColor,
                        width: sel ? 1.8 : 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: sel ? _accentText : _textColor,
                        ),
                      ),
                      Text(
                        f.$3,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: _mutedColor),
                      ),
                      Expanded(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              previewText,
                              textDirection:
                                  f.$4 ? TextDirection.rtl : TextDirection.ltr,
                              style: TextStyle(
                                fontFamily: f.$1,
                                fontSize: f.$4 ? 22 : 28,
                                color: sel ? _accentText : _textColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Future<_ScannedDocPage> _renderScannedDocPreview(
    String id,
    String rawPath,
    Uint8List rawBytes,
    int rotationDeg,
  ) async {
    final res = await compute(
      _decodeAndRenderScanIsolate,
      _ScanRenderArgs(rawBytes, rotationDeg),
    );
    return _ScannedDocPage(
      id: id,
      rawPath: rawPath,
      rawBytes: rawBytes,
      previewBytes: res.previewBytes,
      rotationDeg: rotationDeg,
      width: res.width,
      height: res.height,
    );
  }

  Future<void> _appendScannedPaths(
    List<String> paths,
    void Function(void Function()) setModalState,
  ) async {
    if (paths.isEmpty) return;
    final added = <_ScannedDocPage>[];
    for (final srcPath in paths) {
      try {
        final permanent = await _persistPickedImageOffline(srcPath);
        final bytes = await File(permanent).readAsBytes();
        final pageObj = await _renderScannedDocPreview(
          'scan_${DateTime.now().microsecondsSinceEpoch}_${added.length}',
          permanent,
          bytes,
          0,
        );
        added.add(pageObj);
      } catch (_) {}
    }
    if (!mounted || added.isEmpty) return;
    setModalState(() {
      final startIdx = _scannedPages.length;
      _scannedPages.addAll(added);
      _activeScanIdx = startIdx;
    });
  }

  static const List<_FontCatalogEntry> _kFontsCatalog = [
    _FontCatalogEntry(
      family: 'NotoNastaliqUrdu',
      name: 'Noto Nastaliq Urdu',
      script: 'Urdu',
      sample: 'خوش آمدید — قلمکس اردو نستعلیق',
      isRtl: true,
      defaultLineHeight: 2.3,
      bundled: true,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/notonastaliqurdu/NotoNastaliqUrdu%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'Gulzar',
      name: 'Gulzar Nastaliq',
      script: 'Urdu',
      sample: 'گلزار خطاطی — اردو و فارسی',
      isRtl: true,
      defaultLineHeight: 2.1,
      bundled: true,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/gulzar/Gulzar-Regular.ttf',
    ),
    _FontCatalogEntry(
      family: 'NotoNaskhArabic',
      name: 'Noto Naskh Arabic',
      script: 'Urdu',
      sample: 'معیاری نسخ خط — اردو دستاویزات',
      isRtl: true,
      defaultLineHeight: 1.9,
      bundled: true,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/notonaskharabic/NotoNaskhArabic%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'IBMPlexSansArabicSemiBold',
      name: 'IBM Plex SemiBold',
      script: 'Urdu',
      sample: 'جدید اردو اور انگلش ہیڈنگ',
      isRtl: true,
      defaultLineHeight: 1.8,
      bundled: true,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/ibmplexsansarabic/IBMPlexSansArabic-SemiBold.ttf',
    ),
    _FontCatalogEntry(
      family: 'Amiri',
      name: 'Amiri Classical',
      script: 'Calligraphy',
      sample: 'امیری خطاطی — بسم اللہ الرحمن الرحیم',
      isRtl: true,
      defaultLineHeight: 1.95,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/amiri/Amiri-Regular.ttf',
    ),
    _FontCatalogEntry(
      family: 'Lateef',
      name: 'Lateef Naskh',
      script: 'Urdu',
      sample: 'لطیف اردو خط — واضح تحریر',
      isRtl: true,
      defaultLineHeight: 1.9,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/lateef/Lateef-Regular.ttf',
    ),
    _FontCatalogEntry(
      family: 'ScheherazadeNew',
      name: 'Scheherazade New',
      script: 'Arabic',
      sample: 'شہر زاد عربی و اردو خط',
      isRtl: true,
      defaultLineHeight: 1.95,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/scheherazadenew/ScheherazadeNew-Regular.ttf',
    ),
    _FontCatalogEntry(
      family: 'Cairo',
      name: 'Cairo Modern',
      script: 'Arabic',
      sample: 'قاہرہ ماڈرن سانس ٹائپوگرافی',
      isRtl: true,
      defaultLineHeight: 1.75,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/cairo/Cairo%5Bslnt%2Cwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'Tajawal',
      name: 'Tajawal Clean',
      script: 'Arabic',
      sample: 'تجوّل صاف اور جدید عربی خط',
      isRtl: true,
      defaultLineHeight: 1.75,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/tajawal/Tajawal-Regular.ttf',
    ),
    _FontCatalogEntry(
      family: 'ReemKufi',
      name: 'Reem Kufi Display',
      script: 'Calligraphy',
      sample: 'ریم کوفی — منفرد خطاطی',
      isRtl: true,
      defaultLineHeight: 1.85,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/reemkufi/ReemKufi%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'ArefRuqaa',
      name: 'Aref Ruqaa Ink',
      script: 'Calligraphy',
      sample: 'عارف رقعہ — دستخط اور خطاطی',
      isRtl: true,
      defaultLineHeight: 1.95,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/arefruqaa/ArefRuqaa-Regular.ttf',
    ),
    _FontCatalogEntry(
      family: 'PlusJakartaSans',
      name: 'Plus Jakarta Sans',
      script: 'English',
      sample: 'Qalamix Modern Studio UI',
      isRtl: false,
      defaultLineHeight: 1.35,
      bundled: true,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/plusjakartasans/PlusJakartaSans%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'PlayfairDisplay',
      name: 'Playfair Display Serif',
      script: 'English',
      sample: 'Editorial Elegance & Titles',
      isRtl: false,
      defaultLineHeight: 1.3,
      bundled: true,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/playfairdisplay/PlayfairDisplay%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'Montserrat',
      name: 'Montserrat Geometric',
      script: 'English',
      sample: 'CLEAN BRANDING & POSTERS',
      isRtl: false,
      defaultLineHeight: 1.3,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/montserrat/Montserrat%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'Poppins',
      name: 'Poppins Rounded',
      script: 'English',
      sample: 'Friendly Headline Typeface',
      isRtl: false,
      defaultLineHeight: 1.35,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/poppins/Poppins-SemiBold.ttf',
    ),
    _FontCatalogEntry(
      family: 'Lora',
      name: 'Lora Document Serif',
      script: 'English',
      sample: 'Formal Letters & Certificates',
      isRtl: false,
      defaultLineHeight: 1.4,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/lora/Lora%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'Oswald',
      name: 'Oswald Condensed',
      script: 'English',
      sample: 'BOLD THUMBNAIL DISPLAY',
      isRtl: false,
      defaultLineHeight: 1.2,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/oswald/Oswald%5Bwght%5D.ttf',
    ),
    _FontCatalogEntry(
      family: 'BebasNeue',
      name: 'Bebas Neue Poster',
      script: 'English',
      sample: 'CINEMATIC BANNER HEADLINES',
      isRtl: false,
      defaultLineHeight: 1.1,
      bundled: false,
      ttfUrl:
          'https://raw.githubusercontent.com/google/fonts/main/ofl/bebasneue/BebasNeue-Regular.ttf',
    ),
  ];

  List<(String, String, bool, double)> _availableTextFontOptions() {
    final base = <(String, String, bool, double)>[
      ('NotoNastaliqUrdu', 'Urdu Nastaliq', true, 2.3),
      ('Gulzar', 'Gulzar Urdu', true, 2.1),
      ('NotoNaskhArabic', 'Naskh Urdu', true, 1.9),
      ('IBMPlexSansArabicSemiBold', 'IBM Plex SemiBold', true, 1.8),
      ('PlusJakartaSans', 'Jakarta Sans', false, 1.35),
      ('PlayfairDisplay', 'Playfair Serif', false, 1.3),
    ];
    final seen = base.map((e) => e.$1).toSet();
    for (final c in _customFonts) {
      if (seen.add(c.family)) {
        base.add((c.family, c.name, c.isRtl, c.defaultLineHeight));
      }
    }
    return base;
  }

  Future<void> _loadInstalledCustomFonts() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final idxFile = File(p.join(docsDir.path, 'qalamix_fonts_index.json'));
      if (!idxFile.existsSync()) return;
      final decoded = jsonDecode(await idxFile.readAsString());
      if (decoded is! List) return;
      final restored = <_CustomInstalledFont>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final family = (item['family'] ?? '').toString();
        final name = (item['name'] ?? family).toString();
        final script = (item['script'] ?? 'Urdu').toString();
        final filePath = (item['filePath'] ?? '').toString();
        final isRtl = item['isRtl'] == true;
        final lh = (item['defaultLineHeight'] as num?)?.toDouble() ??
            (isRtl ? 2.0 : 1.35);
        if (family.isEmpty || filePath.isEmpty || !File(filePath).existsSync())
          continue;
        final bytes = await File(filePath).readAsBytes();
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
        restored.add(_CustomInstalledFont(
          family: family,
          name: name,
          script: script,
          filePath: filePath,
          isRtl: isRtl,
          defaultLineHeight: lh,
        ));
        _loadedFontFamilies.add(family);
      }
      if (mounted && restored.isNotEmpty) {
        setState(() {
          _customFonts
            ..clear()
            ..addAll(restored);
        });
      }
    } catch (_) {}
  }

  Future<void> _persistCustomFontsIndex() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final idxFile = File(p.join(docsDir.path, 'qalamix_fonts_index.json'));
      final payload = _customFonts
          .map((f) => {
                'family': f.family,
                'name': f.name,
                'script': f.script,
                'filePath': f.filePath,
                'isRtl': f.isRtl,
                'defaultLineHeight': f.defaultLineHeight,
              })
          .toList();
      await idxFile.writeAsString(jsonEncode(payload));
    } catch (_) {}
  }

  Future<Uint8List> _downloadBytesRaw(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      final chunks = <int>[];
      await for (final chunk in resp) {
        chunks.addAll(chunk);
      }
      final bytes = Uint8List.fromList(chunks);
      if (bytes.length < 512) throw Exception('Invalid payload');
      return bytes;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _resolveGoogleCssTtfUrl(String familyName) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final encoded =
          Uri.encodeComponent(familyName.trim()).replaceAll('%20', '+');
      final req = await client.getUrl(
        Uri.parse(
            'https://fonts.googleapis.com/css2?family=$encoded&display=swap'),
      );
      req.headers.set(HttpHeaders.userAgentHeader, 'Dart/3.4 (dart:io)');
      final resp = await req.close();
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final css = await utf8.decoder.bind(resp).join();
      final match = RegExp(r'https://[^\s)]+\.ttf').firstMatch(css);
      return match?.group(0);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<Uint8List> _fetchRemoteFontBytes(String primaryUrl,
      {String? fallbackFamilyName}) async {
    if (primaryUrl.isNotEmpty) {
      try {
        final raw = await _downloadBytesRaw(primaryUrl);
        if (raw.length >= 1024) return raw;
      } catch (_) {}
    }
    if (fallbackFamilyName != null && fallbackFamilyName.trim().isNotEmpty) {
      final ttfUrl = await _resolveGoogleCssTtfUrl(fallbackFamilyName);
      if (ttfUrl != null) {
        final raw = await _downloadBytesRaw(ttfUrl);
        if (raw.length >= 1024) return raw;
      }
    }
    throw Exception('Could not download font from Google Fonts');
  }

  List<_FontCatalogEntry> _mapGoogleDirectoryJson(List<dynamic> rawList) {
    final result = <_FontCatalogEntry>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString();
      final familyName = (item['family'] ?? '').toString();
      if (id.isEmpty || familyName.isEmpty) continue;
      final subsetsRaw = item['subsets'];
      final subsets = subsetsRaw is List
          ? subsetsRaw.map((e) => e.toString()).toList()
          : const ['latin'];
      final weightsRaw = item['weights'];
      final weights = weightsRaw is List
          ? weightsRaw.whereType<num>().map((e) => e.toInt()).toList()
          : [400];
      final defSubset = (item['defSubset'] ??
              (subsets.contains('latin') ? 'latin' : subsets.first))
          .toString();
      final category =
          (item['category'] ?? 'sans-serif').toString().toLowerCase();
      final lower = familyName.toLowerCase();
      final isArabic = subsets.contains('arabic');
      String script = 'English';
      if (isArabic) {
        script = (lower.contains('nastaliq') ||
                lower.contains('urdu') ||
                lower.contains('gulzar'))
            ? 'Urdu'
            : 'Arabic';
      } else if (category == 'handwriting') {
        script = 'Calligraphy';
      }
      final w = weights.contains(400)
          ? 400
          : (weights.isNotEmpty ? weights.first : 400);
      final safeFamily = 'GF_${id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}';
      result.add(_FontCatalogEntry(
        family: safeFamily,
        name: familyName,
        script: script,
        sample: isArabic
            ? 'خوش آمدید — اردو و عربی خطاطی'
            : (script == 'Calligraphy'
                ? 'Signature & Handwritten Style'
                : 'Qalamix Studio — AaBbCc 123'),
        isRtl: isArabic,
        defaultLineHeight:
            (lower.contains('nastaliq') || lower.contains('gulzar'))
                ? 2.15
                : (isArabic ? 1.75 : 1.35),
        bundled: false,
        ttfUrl:
            'https://cdn.jsdelivr.net/fontsource/fonts/$id@latest/$defSubset-$w-normal.ttf',
      ));
    }
    return result;
  }

  Future<void> _ensureGoogleFontsDirectoryLoaded(
      [void Function(void Function())? setModalState]) async {
    if (_googleDirectoryFonts.isNotEmpty || _loadingGoogleDirectory) return;
    _loadingGoogleDirectory = true;
    setModalState?.call(() {});
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final cacheFile = File(p.join(docsDir.path, 'qalamix_gf_directory.json'));
      if (cacheFile.existsSync()) {
        final age = DateTime.now().difference(cacheFile.lastModifiedSync());
        if (age.inHours < 24) {
          final parsed = jsonDecode(await cacheFile.readAsString());
          if (parsed is List && parsed.isNotEmpty) {
            _googleDirectoryFonts = _mapGoogleDirectoryJson(parsed);
            if (mounted) setState(() {});
            setModalState?.call(() {});
            return;
          }
        }
      }

      final bytes =
          await _downloadBytesRaw('https://api.fontsource.org/v1/fonts');
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is List && decoded.isNotEmpty) {
        final slim = decoded
            .whereType<Map>()
            .map((e) => {
                  'id': e['id'],
                  'family': e['family'],
                  'subsets': e['subsets'],
                  'weights': e['weights'],
                  'defSubset': e['defSubset'],
                  'category': e['category'],
                })
            .toList();
        await cacheFile.writeAsString(jsonEncode(slim));
        _googleDirectoryFonts = _mapGoogleDirectoryJson(slim);
        if (mounted) setState(() {});
      }
    } catch (_) {
    } finally {
      _loadingGoogleDirectory = false;
      setModalState?.call(() {});
    }
  }

  Future<void> _preloadPreviewFont(
    _FontCatalogEntry entry,
    void Function(void Function()) setModalState,
  ) async {
    if (entry.bundled ||
        _loadedFontFamilies.contains(entry.family) ||
        _previewLoadingFamilies.contains(entry.family)) {
      return;
    }
    _previewLoadingFamilies.add(entry.family);
    try {
      final raw = await _fetchRemoteFontBytes(entry.ttfUrl,
          fallbackFamilyName: entry.name);
      final loader = FontLoader(entry.family)
        ..addFont(Future.value(ByteData.sublistView(raw)));
      await loader.load();
      _loadedFontFamilies.add(entry.family);
      setModalState(() {});
    } catch (_) {
    } finally {
      _previewLoadingFamilies.remove(entry.family);
    }
  }

  Future<void> _installOrApplyCatalogFont(_FontCatalogEntry entry) async {
    if (!entry.bundled && !_loadedFontFamilies.contains(entry.family)) {
      final bytes = await _runWithSavingHud<Uint8List>(
        savingTitle: 'Installing ${entry.name}...',
        savingSubtitle: 'Saving offline font',
        savedTitle: '${entry.name} Ready',
        savedSubtitle: 'Installed & applied to Studio',
        action: () async {
          final raw = await _fetchRemoteFontBytes(entry.ttfUrl,
              fallbackFamilyName: entry.name);
          final docsDir = await getApplicationDocumentsDirectory();
          final dir = Directory(p.join(docsDir.path, 'qalamix_fonts'));
          if (!dir.existsSync()) dir.createSync(recursive: true);
          final outPath = p.join(dir.path, '${entry.family}.ttf');
          await File(outPath).writeAsBytes(raw);
          final loader = FontLoader(entry.family)
            ..addFont(Future.value(ByteData.sublistView(raw)));
          await loader.load();
          _loadedFontFamilies.add(entry.family);
          _customFonts.removeWhere((f) => f.family == entry.family);
          _customFonts.add(_CustomInstalledFont(
            family: entry.family,
            name: entry.name,
            script: entry.script,
            filePath: outPath,
            isRtl: entry.isRtl,
            defaultLineHeight: entry.defaultLineHeight,
          ));
          await _persistCustomFontsIndex();
          return raw;
        },
      );
      if (bytes == null) return;
    }

    if (!mounted) return;
    setState(() {
      final active = _activeLayer;
      if (active != null && active.type == LayerType.text) {
        active.fontFamily = entry.family;
        active.isRtl = entry.isRtl;
        active.lineHeight = entry.defaultLineHeight;
      } else {
        // Same luminance rule as _addTextLayer: white text on the
        // default light page (#FAF9F6) would be invisible.
        final lightBg = _page.backgroundColor.alpha == 0 ||
            _page.backgroundColor.computeLuminance() > 0.45;
        final newLayer = DesignLayer(
          id: 'txt_${DateTime.now().microsecondsSinceEpoch}',
          name: entry.isRtl ? 'Urdu Typography' : 'Heading Text',
          type: LayerType.text,
          x: _page.width * 0.1,
          y: _page.height * 0.25,
          width: _page.width * 0.8,
          height: 180,
          text: entry.isRtl ? 'نیا عنوان لکھیں' : 'Qalamix Heading',
          fontFamily: entry.family,
          fontSize: 46,
          fontWeight: 600,
          lineHeight: entry.defaultLineHeight,
          isRtl: entry.isRtl,
          textColor: lightBg
              ? const Color(0xFF0F172A)
              : const Color(0xFFFFFFFF),
        );
        _page.layers.add(newLayer);
        _selectedLayerId = newLayer.id;
        _textController.text = newLayer.text;
        _panelKind = _StudioPanel.text;
      }
      _inStudio = true;
    });
  }

  Future<void> _downloadFontFileToDevice(_FontCatalogEntry entry) async {
    String? savedPath;
    String? tmpPath;
    await _runWithSavingHud<void>(
      savingTitle: 'Downloading ${entry.name}.ttf...',
      savingSubtitle: 'Fetching typeface file',
      savedTitle: 'Font Saved (.TTF)',
      savedSubtitle: '${entry.name} saved to Downloads/Qalamix/Fonts',
      action: () async {
        Uint8List bytes;
        final existing = _customFonts
            .cast<_CustomInstalledFont?>()
            .firstWhere((f) => f!.family == entry.family, orElse: () => null);
        if (existing != null && File(existing.filePath).existsSync()) {
          bytes = await File(existing.filePath).readAsBytes();
        } else {
          bytes = await _fetchRemoteFontBytes(entry.ttfUrl,
              fallbackFamilyName: entry.name);
        }
        final fname = '${entry.family}.ttf';
        if (Platform.isAndroid) {
          try {
            savedPath = await _mediaChannel
                .invokeMethod<String>('saveFontToDownloads', {
              'bytes': bytes,
              'name': fname,
            });
          } catch (_) {}
        }
        final tmpDir = await getTemporaryDirectory();
        tmpPath = p.join(tmpDir.path, fname);
        await File(tmpPath!).writeAsBytes(bytes);
      },
    );
    if (!mounted || tmpPath == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(savedPath != null
            ? 'Saved: $savedPath'
            : '${entry.name}.ttf ready'),
        action: SnackBarAction(
          label: 'Share .TTF',
          onPressed: () => Share.shareXFiles([XFile(tmpPath!)],
              text: '${entry.name} Font (.ttf)'),
        ),
      ),
    );
  }

  Future<void> _importLocalFontFromDevice(
      void Function(void Function()) setModalState) async {
    try {
      final res = await _mediaChannel.invokeMethod<dynamic>('pickFontFile');
      if (res is! Map) return;
      final fileName = (res['name'] ?? 'CustomFont.ttf').toString();
      final rawBytes = res['bytes'];
      if (rawBytes is! Uint8List || rawBytes.isEmpty) return;

      final lower = fileName.toLowerCase();
      if (!lower.endsWith('.ttf') && !lower.endsWith('.otf')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Please pick a valid .ttf or .otf font file')),
          );
        }
        return;
      }

      final cleanLabel = p
          .basenameWithoutExtension(fileName)
          .replaceAll(RegExp(r'[_-]+'), ' ')
          .trim();
      final family = 'Custom_${DateTime.now().millisecondsSinceEpoch}';
      final isUrduGuess = RegExp(
              r'urdu|nastaliq|jameel|noori|alvi|faiz|mehr|arabic|naskh',
              caseSensitive: false)
          .hasMatch(fileName);

      await _runWithSavingHud<void>(
        savingTitle: 'Importing $cleanLabel...',
        savedTitle: 'Custom Font Installed',
        savedSubtitle: cleanLabel,
        action: () async {
          final docsDir = await getApplicationDocumentsDirectory();
          final dir = Directory(p.join(docsDir.path, 'qalamix_fonts'));
          if (!dir.existsSync()) dir.createSync(recursive: true);
          final outPath = p.join(dir.path, '$family${p.extension(fileName)}');
          await File(outPath).writeAsBytes(rawBytes);

          final loader = FontLoader(family)
            ..addFont(Future.value(ByteData.sublistView(rawBytes)));
          await loader.load();

          _loadedFontFamilies.add(family);
          _customFonts.add(_CustomInstalledFont(
            family: family,
            name: cleanLabel.isEmpty ? 'Custom Font' : cleanLabel,
            script: isUrduGuess ? 'Urdu' : 'English',
            filePath: outPath,
            isRtl: isUrduGuess,
            defaultLineHeight: isUrduGuess ? 2.1 : 1.35,
          ));
          await _persistCustomFontsIndex();
        },
      );
      if (mounted) setState(() {});
      setModalState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Font import error: $e')),
        );
      }
    }
  }

  Future<void> _openFontsLibrarySheet() async {
    String filterTab = 'All';
    String searchQuery = '';
    double previewSize = 22.0;
    final sampleCtrl =
        TextEditingController(text: 'خوش آمدید · Qalamix Typography');
    bool triggeredDir = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            if (!triggeredDir) {
              triggeredDir = true;
              Future.microtask(
                  () => _ensureGoogleFontsDirectoryLoaded(setModalState));
            }
            final seenNames = <String>{};
            final entries = <_FontCatalogEntry>[];
            for (final c in _customFonts) {
              if (_kFontsCatalog.any((k) => k.family == c.family)) continue;
              seenNames.add(c.name.toLowerCase());
              entries.add(_FontCatalogEntry(
                family: c.family,
                name: c.name,
                script: c.script,
                sample: c.isRtl
                    ? 'خوش آمدید — قلمکس'
                    : 'Installed Custom Font Preview',
                isRtl: c.isRtl,
                defaultLineHeight: c.defaultLineHeight,
                bundled: true,
                ttfUrl:
                    'https://cdn.jsdelivr.net/fontsource/fonts/${c.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')}@latest/latin-400-normal.ttf',
              ));
            }
            for (final k in _kFontsCatalog) {
              seenNames.add(k.name.toLowerCase());
              entries.add(k);
            }
            for (final g in _googleDirectoryFonts) {
              if (seenNames.add(g.name.toLowerCase())) {
                entries.add(g);
              }
            }

            final q = searchQuery.trim().toLowerCase();
            var matched = entries.where((e) {
              if (q.isNotEmpty &&
                  !e.name.toLowerCase().contains(q) &&
                  !e.script.toLowerCase().contains(q)) {
                return false;
              }
              if (filterTab == 'Installed') {
                return e.bundled || _loadedFontFamilies.contains(e.family);
              }
              if (filterTab != 'All') {
                return e.script == filterTab;
              }
              return true;
            }).toList();

            if (q.isNotEmpty) {
              matched.sort((a, b) {
                final an = a.name.toLowerCase();
                final bn = b.name.toLowerCase();
                final aRank = an == q ? 0 : (an.startsWith(q) ? 1 : 2);
                final bRank = bn == q ? 0 : (bn.startsWith(q) ? 1 : 2);
                if (aRank != bRank) return aRank - bRank;
                final aReady =
                    (a.bundled || _loadedFontFamilies.contains(a.family))
                        ? 0
                        : 1;
                final bReady =
                    (b.bundled || _loadedFontFamilies.contains(b.family))
                        ? 0
                        : 1;
                return aReady.compareTo(bReady);
              });
            }

            var filtered = matched.take(60).toList();
            if (q.isNotEmpty && filtered.isEmpty) {
              final rawName = searchQuery.trim();
              final slug = rawName
                  .toLowerCase()
                  .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
                  .replaceAll(RegExp(r'^-|-$'), '');
              filtered = [
                _FontCatalogEntry(
                  family: 'GF_${slug.replaceAll('-', '_')}',
                  name: rawName,
                  script: 'English',
                  sample: 'Qalamix Studio — $rawName',
                  isRtl: false,
                  defaultLineHeight: 1.35,
                  bundled: false,
                  ttfUrl: slug.isNotEmpty
                      ? 'https://cdn.jsdelivr.net/fontsource/fonts/$slug@latest/latin-400-normal.ttf'
                      : '',
                ),
              ];
            }

            if (q.length >= 2) {
              for (final topItem in filtered.take(3)) {
                Future.microtask(
                    () => _preloadPreviewFont(topItem, setModalState));
              }
            }

            return SafeArea(
              child: DraggableScrollableSheet(
                initialChildSize: 0.9,
                minChildSize: 0.55,
                maxChildSize: 0.96,
                expand: false,
                builder: (_, scrollCtrl) {
                  return ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 22),
                    children: [
                      Center(
                        child: Container(
                          width: 42,
                          height: 4,
                          decoration: BoxDecoration(
                            color: _mutedColor.withOpacity(0.4),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: _amber.withOpacity(0.16),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(Icons.font_download_rounded,
                                color: _accentText, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Qalamix Fonts Library',
                                    style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800)),
                                Text(
                                  _loadingGoogleDirectory
                                      ? 'Loading full Google Fonts directory...'
                                      : '${entries.length} Google Fonts · Search, Preview & Save .TTF',
                                  style:
                                      TextStyle(fontSize: 12, color: _subColor),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              decoration: const InputDecoration(
                                hintText:
                                    'Search any Google Font (e.g. Roboto, Poppins, Amiri)...',
                                prefixIcon:
                                    Icon(Icons.search_rounded, size: 19),
                                isDense: true,
                              ),
                              onChanged: (v) =>
                                  setModalState(() => searchQuery = v),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: _inkPrimary,
                              foregroundColor: _onInkPrimary,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 13),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () =>
                                _importLocalFontFromDevice(setModalState),
                            icon:
                                const Icon(Icons.upload_file_rounded, size: 18),
                            label: const Text('Import .TTF',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: sampleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Live Preview Text',
                          isDense: true,
                        ),
                        onChanged: (_) => setModalState(() {}),
                      ),
                      _SliderRow('Preview Size', previewSize, 14, 38,
                          (v) => setModalState(() => previewSize = v)),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            'All',
                            'Urdu',
                            'Arabic',
                            'Calligraphy',
                            'English',
                            'Installed'
                          ].map((tab) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: _choicePill(
                                label: tab,
                                selected: filterTab == tab,
                                onTap: () =>
                                    setModalState(() => filterTab = tab),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      ...filtered.map((entry) {
                        final installed = entry.bundled ||
                            _loadedFontFamilies.contains(entry.family);
                        final previewText = sampleCtrl.text.trim().isEmpty
                            ? entry.sample
                            : sampleCtrl.text;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: _inputBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: installed
                                  ? _amber.withOpacity(0.45)
                                  : _borderColor,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      entry.name,
                                      style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: installed
                                          ? const Color(0xFF10B981)
                                              .withOpacity(0.16)
                                          : _chipBg,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      installed
                                          ? '${entry.script} · Ready'
                                          : entry.script,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: installed
                                            ? const Color(0xFF10B981)
                                            : _subColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 10),
                                decoration: BoxDecoration(
                                  color: _cardBg,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: _borderColor),
                                ),
                                child: Text(
                                  previewText,
                                  textDirection: entry.isRtl
                                      ? TextDirection.rtl
                                      : TextDirection.ltr,
                                  textAlign: entry.isRtl
                                      ? TextAlign.right
                                      : TextAlign.left,
                                  style: TextStyle(
                                    fontFamily: installed ? entry.family : null,
                                    fontSize: previewSize,
                                    height: entry.isRtl ? 1.9 : 1.3,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: _inkPrimary,
                                        foregroundColor: _onInkPrimary,
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 9),
                                        shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(12)),
                                      ),
                                      onPressed: () async {
                                        await _installOrApplyCatalogFont(entry);
                                        if (ctx.mounted) Navigator.pop(ctx);
                                      },
                                      icon: Icon(
                                          installed
                                              ? Icons.check_circle_outline
                                              : Icons.download_done_rounded,
                                          size: 16),
                                      label: Text(
                                        installed
                                            ? 'Use in Studio'
                                            : 'Install & Use',
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                  ),
                                  if (entry.ttfUrl.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        side: BorderSide(color: _borderColor),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 9),
                                        shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(8)),
                                      ),
                                      onPressed: () =>
                                          _downloadFontFileToDevice(entry),
                                      icon: const Icon(Icons.download_rounded,
                                          size: 16),
                                      label: const Text('.TTF',
                                          style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700)),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
    sampleCtrl.dispose();
  }

  Future<void> _openDocumentScannerSheet() async {
    bool localBusy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final safeIdx = _scannedPages.isEmpty
                ? 0
                : _activeScanIdx.clamp(0, _scannedPages.length - 1);
            final activePage =
                _scannedPages.isEmpty ? null : _scannedPages[safeIdx];

            Future<void> runDocumentScanner() async {
              setModalState(() => localBusy = true);
              DocumentScanner? scanner;
              try {
                final options = DocumentScannerOptions(
                  documentFormat: DocumentFormat.jpeg,
                  mode: ScannerMode.full,
                  pageLimit: 12,
                  isGalleryImport: true,
                );
                scanner = DocumentScanner(options: options);
                final result = await scanner.scanDocument();
                if (result.images.isNotEmpty) {
                  await _appendScannedPaths(result.images, setModalState);
                }
              } on PlatformException catch (e) {
                final msg = e.message ?? '';
                if (!msg.toLowerCase().contains('cancel') && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text(
                            'Document Scanner: ${msg.isEmpty ? e.code : msg}')),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Document Scanner error: $e')),
                  );
                }
              } finally {
                try {
                  await scanner?.close();
                } catch (_) {}
                if (ctx.mounted) setModalState(() => localBusy = false);
              }
            }

            Future<void> rotateActivePage(int nextRot) async {
              if (activePage == null) return;
              setModalState(() => localBusy = true);
              try {
                final updated = await _renderScannedDocPreview(
                  activePage.id,
                  activePage.rawPath,
                  activePage.rawBytes,
                  nextRot,
                );
                if (ctx.mounted) {
                  setModalState(() {
                    _scannedPages[safeIdx] = updated;
                  });
                }
              } finally {
                if (ctx.mounted) setModalState(() => localBusy = false);
              }
            }

            Future<Uint8List> buildScannerPdfBytes() async {
              final doc = pw.Document();
              for (final pg in _scannedPages) {
                final pdfImg = pw.MemoryImage(pg.previewBytes);
                doc.addPage(
                  pw.Page(
                    pageFormat: PdfPageFormat(
                        pg.width.toDouble(), pg.height.toDouble()),
                    margin: pw.EdgeInsets.zero,
                    build: (_) => pw.Center(
                        child: pw.Image(pdfImg, fit: pw.BoxFit.contain)),
                  ),
                );
              }
              return doc.save();
            }

            Future<void> downloadScannerPdf() async {
              if (_scannedPages.isEmpty) return;
              setModalState(() => localBusy = true);
              String? shareTmpPath;
              String savedLoc = '';
              try {
                await _runWithSavingHud(
                  savingTitle: 'Saving PDF...',
                  savingSubtitle: '${_scannedPages.length} scanned page(s)',
                  savedTitle: 'PDF Saved',
                  savedSubtitle: '${_scannedPages.length} page(s) saved',
                  action: () async {
                    final pdfBytes = await buildScannerPdfBytes();
                    final fileName =
                        'qalamix_scan_${DateTime.now().millisecondsSinceEpoch}.pdf';
                    if (Platform.isAndroid) {
                      try {
                        savedLoc = await _mediaChannel
                                .invokeMethod<String>('savePdfToDownloads', {
                              'bytes': pdfBytes,
                              'name': fileName,
                            }) ??
                            '';
                      } catch (_) {}
                    }
                    final tmpDir = await getTemporaryDirectory();
                    final tmpPath = p.join(tmpDir.path, fileName);
                    await File(tmpPath).writeAsBytes(pdfBytes);
                    shareTmpPath = tmpPath;
                    if (savedLoc.isEmpty) {
                      final extDir = await getExternalStorageDirectory() ??
                          await getApplicationDocumentsDirectory();
                      final outDir = Directory(p.join(extDir.path, 'Qalamix'));
                      if (!outDir.existsSync())
                        outDir.createSync(recursive: true);
                      final outPath = p.join(outDir.path, fileName);
                      await File(outPath).writeAsBytes(pdfBytes);
                      savedLoc = outPath;
                    }
                  },
                );
                if (!mounted || shareTmpPath == null) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('PDF Saved: $savedLoc'),
                    duration: const Duration(seconds: 3),
                    action: SnackBarAction(
                      label: 'Share PDF',
                      onPressed: () => Share.shareXFiles([XFile(shareTmpPath!)],
                          text: 'Qalamix Scanned PDF'),
                    ),
                  ),
                );
              } finally {
                if (ctx.mounted) setModalState(() => localBusy = false);
              }
            }

            Future<void> saveScannerJpeg() async {
              if (activePage == null) return;
              setModalState(() => localBusy = true);
              String lastSaved = '';
              String lastTmp = '';
              try {
                await _runWithSavingHud(
                  savingTitle: 'Saving JPEG(s)...',
                  savingSubtitle: '${_scannedPages.length} page(s)',
                  savedTitle: 'JPEG Saved',
                  savedSubtitle: '${_scannedPages.length} image(s) in Gallery',
                  action: () async {
                    final tmpDir = await getTemporaryDirectory();
                    for (int i = 0; i < _scannedPages.length; i++) {
                      final pg = _scannedPages[i];
                      final fname =
                          'qalamix_scan_${DateTime.now().millisecondsSinceEpoch}_p${i + 1}.jpg';
                      lastSaved = await _saveBytesToDeviceGallery(
                          pg.previewBytes, fname);
                      lastTmp = p.join(tmpDir.path, fname);
                      await File(lastTmp).writeAsBytes(pg.previewBytes);
                    }
                  },
                );
                if (!mounted || lastTmp.isEmpty) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                        '${_scannedPages.length} JPEG(s) Saved: $lastSaved'),
                    duration: const Duration(seconds: 3),
                    action: SnackBarAction(
                      label: 'Share',
                      onPressed: () => Share.shareXFiles([XFile(lastTmp)],
                          text: 'Qalamix Scanned JPEG'),
                    ),
                  ),
                );
              } finally {
                if (ctx.mounted) setModalState(() => localBusy = false);
              }
            }

            Future<void> sendScannedToStudio() async {
              if (activePage == null) return;
              await _runWithSavingHud(
                savingTitle: 'Saving to Studio...',
                savedTitle: 'Added to Canvas',
                savedSubtitle: 'Scanned Page ${safeIdx + 1}',
                action: () async {
                  final cleanName =
                      'scan_page_${DateTime.now().millisecondsSinceEpoch}.jpg';
                  final docs = await getApplicationDocumentsDirectory();
                  final outDir = Directory(p.join(docs.path, 'qalamix_media'));
                  if (!outDir.existsSync()) outDir.createSync(recursive: true);
                  final outPath = p.join(outDir.path, cleanName);
                  await File(outPath).writeAsBytes(activePage.previewBytes);

                  final canvasLayer = DesignLayer(
                    id: 'canvas_${DateTime.now().microsecondsSinceEpoch}',
                    name: 'Scanned Doc ${safeIdx + 1}',
                    type: LayerType.image,
                    x: 0,
                    y: 0,
                    width: activePage.width.toDouble(),
                    height: activePage.height.toDouble(),
                    locked: true,
                    isCanvasBackground: true,
                    localImagePath: outPath,
                    aspectLocked: true,
                    objectFit: BoxFit.cover,
                  );
                  _pushUndoSnapshot();
                  if (mounted) {
                    setState(() {
                      _page.width = activePage.width.toDouble();
                      _page.height = activePage.height.toDouble();
                      if (_page.layers.isNotEmpty &&
                          _page.layers.first.isCanvasBackground) {
                        _page.layers[0] = canvasLayer;
                      } else {
                        _page.layers.insert(0, canvasLayer);
                      }
                      for (final l in _page.layers) {
                        _clampLayerInPage(l);
                      }
                      _selectedLayerId = null;
                      _panelKind = _StudioPanel.advanced;
                      _inStudio = true;
                    });
                  }
                  await _saveCurrentProject(showToast: false);
                },
              );
              if (ctx.mounted) Navigator.pop(ctx);
            }

            return SafeArea(
              child: DraggableScrollableSheet(
                initialChildSize: 0.9,
                minChildSize: 0.55,
                maxChildSize: 0.96,
                expand: false,
                builder: (_, scrollCtrl) {
                  return ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 22),
                    children: [
                      Center(
                        child: Container(
                          width: 42,
                          height: 4,
                          decoration: BoxDecoration(
                            color: _mutedColor.withOpacity(0.4),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _scannerTealBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: _scannerTealBorder),
                            ),
                            child: Icon(Icons.document_scanner_rounded,
                                color: _scannerTeal, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Document Scanner',
                                    style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: _textColor)),
                                Text(
                                    'Scan or Import Photos · Preview · PDF / JPEG',
                                    style: TextStyle(
                                        fontSize: 12, color: _subColor)),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _inkPrimary,
                            foregroundColor: _onInkPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: localBusy ? null : runDocumentScanner,
                          icon: Icon(Icons.document_scanner_outlined,
                              size: 19, color: _brandNibOnInk),
                          label: const Text('Scan / Upload Document',
                              style: TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 13.5)),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (localBusy)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child: LinearProgressIndicator(minHeight: 3),
                        ),
                      if (activePage == null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              vertical: 34, horizontal: 20),
                          decoration: BoxDecoration(
                            color: _cardBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                                color: _scannerTealBorder, width: 1.2),
                          ),
                          child: Column(
                            children: [
                              Container(
                                width: 58,
                                height: 58,
                                decoration: BoxDecoration(
                                  color: _scannerTealBg,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: _scannerTealBorder),
                                ),
                                child: Icon(Icons.insert_drive_file_outlined,
                                    size: 30, color: _scannerTeal),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'No Scanned Pages Yet',
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: _textColor),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                'Tap Scan / Upload Document to scan pages or import photos, preview them cleanly, and save as PDF or JPEG.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: _subColor,
                                    height: 1.4),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        Container(
                          height: 310,
                          decoration: BoxDecoration(
                            color: _isDark
                                ? const Color(0xFF0A0C0F)
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _borderColor),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            children: [
                              Center(
                                child: Image.memory(
                                  activePage.previewBytes,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                  cacheWidth: 1080,
                                  cacheHeight: 1440,
                                ),
                              ),
                              Positioned(
                                top: 8,
                                left: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 9, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.7),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'Page ${safeIdx + 1}/${_scannedPages.length} · ${activePage.width}×${activePage.height}',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 76,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            itemCount: _scannedPages.length,
                            itemBuilder: (_, i) {
                              final pg = _scannedPages[i];
                              final sel = i == safeIdx;
                              return GestureDetector(
                                onTap: () =>
                                    setModalState(() => _activeScanIdx = i),
                                child: Container(
                                  width: 58,
                                  margin: const EdgeInsets.only(right: 8),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: sel ? _amber : _borderColor,
                                      width: sel ? 2.2 : 1,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Image.memory(pg.previewBytes,
                                          fit: BoxFit.cover,
                                          cacheWidth: 300,
                                          cacheHeight: 300),
                                      Positioned(
                                        bottom: 3,
                                        left: 3,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: Colors.black87,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text('${i + 1}',
                                              style: const TextStyle(
                                                  fontSize: 12, // KEEP-BADGE
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w700)),
                                        ),
                                      ),
                                      Positioned(
                                        top: 2,
                                        right: 2,
                                        child: GestureDetector(
                                          onTap: () => setModalState(() {
                                            _scannedPages.removeAt(i);
                                            if (_activeScanIdx >=
                                                    _scannedPages.length &&
                                                _activeScanIdx > 0) {
                                              _activeScanIdx =
                                                  _scannedPages.length - 1;
                                            }
                                          }),
                                          child: Container(
                                            width: 18,
                                            height: 18,
                                            decoration: const BoxDecoration(
                                                color: Colors.redAccent,
                                                shape: BoxShape.circle),
                                            child: const Icon(Icons.close,
                                                size: 12, color: Colors.white),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  side: BorderSide(color: _borderColor),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: localBusy
                                    ? null
                                    : () => rotateActivePage(
                                        (activePage.rotationDeg + 90) % 360),
                                icon: Icon(Icons.rotate_right_rounded,
                                    size: 18, color: _accentText),
                                label: const Text('Rotate 90°',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: _inkPrimary,
                                  foregroundColor: _onInkPrimary,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 13),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed:
                                    localBusy ? null : downloadScannerPdf,
                                icon: Icon(Icons.picture_as_pdf_rounded,
                                    size: 18, color: _brandNibOnInk),
                                label: Text(
                                  _scannedPages.length > 1
                                      ? 'Download PDF (${_scannedPages.length}p)'
                                      : 'Download PDF',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: _scannerTeal,
                                  foregroundColor: _isDark
                                      ? const Color(0xFF0A0C0F)
                                      : Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 13),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: localBusy ? null : saveScannerJpeg,
                                icon: const Icon(Icons.download_rounded,
                                    size: 18),
                                label: Text(
                                  _scannedPages.length > 1
                                      ? 'Save JPEGs (${_scannedPages.length})'
                                      : 'Save JPEG',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 11),
                                  side: BorderSide(color: _borderColor),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: localBusy
                                    ? null
                                    : () async {
                                        await _runWithSavingHud(
                                          savingTitle: 'Preparing PDF...',
                                          savedTitle: 'PDF Ready',
                                          action: () async {
                                            final bytes =
                                                await buildScannerPdfBytes();
                                            await Printing.layoutPdf(
                                                onLayout: (_) async => bytes);
                                          },
                                        );
                                      },
                                icon:
                                    const Icon(Icons.print_outlined, size: 17),
                                label: const Text('Print / Preview PDF',
                                    style: TextStyle(fontSize: 12.5)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 11),
                                  backgroundColor: _amberTintBg,
                                  side: BorderSide(color: _amberTintBorder),
                                  foregroundColor: _brandNibInk,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed:
                                    localBusy ? null : sendScannedToStudio,
                                icon: Icon(Icons.brush_outlined,
                                    size: 17, color: _brandNibInk),
                                label: const Text('Open in Studio',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}

class _ScannedDocPage {
  final String id;
  final String rawPath;
  final Uint8List rawBytes;
  final Uint8List previewBytes;
  final int rotationDeg;
  final int width;
  final int height;

  const _ScannedDocPage({
    required this.id,
    required this.rawPath,
    required this.rawBytes,
    required this.previewBytes,
    required this.rotationDeg,
    required this.width,
    required this.height,
  });
}

class _ExactNumberBox extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final String? labelText;
  final TextAlign textAlign;
  final EdgeInsetsGeometry? contentPadding;
  final TextStyle? style;
  final ValueChanged<double> onChanged;

  const _ExactNumberBox({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.labelText,
    this.textAlign = TextAlign.start,
    this.contentPadding,
    this.style,
  });

  @override
  State<_ExactNumberBox> createState() => _ExactNumberBoxState();
}

class _ExactNumberBoxState extends State<_ExactNumberBox> {
  late final TextEditingController _ctrl;
  late final FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.value.round().toString());
    _focus = FocusNode()
      ..addListener(() {
        if (!_focus.hasFocus) {
          final parsed = double.tryParse(_ctrl.text.trim());
          if (parsed != null) {
            final clamped = parsed.clamp(widget.min, widget.max).toDouble();
            if ((clamped - widget.value).abs() > 0.01) {
              widget.onChanged(clamped);
            }
            _ctrl.text = clamped.round().toString();
          } else {
            _ctrl.text = widget.value.round().toString();
          }
        }
      });
  }

  @override
  void didUpdateWidget(covariant _ExactNumberBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && (widget.value - oldWidget.value).abs() > 0.49) {
      _ctrl.text = widget.value.round().toString();
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _ctrl,
      focusNode: _focus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textAlign: widget.textAlign,
      style: widget.style,
      decoration: InputDecoration(
        labelText: widget.labelText,
        isDense: true,
        contentPadding: widget.contentPadding,
      ),
      onChanged: (raw) {
        final parsed = double.tryParse(raw.trim());
        if (parsed == null) return;
        if (parsed >= widget.min && parsed <= widget.max) {
          widget.onChanged(parsed);
        } else if (parsed > widget.max) {
          widget.onChanged(widget.max);
        }
      },
      onSubmitted: (raw) {
        final parsed = double.tryParse(raw.trim());
        if (parsed != null) {
          final clamped = parsed.clamp(widget.min, widget.max).toDouble();
          widget.onChanged(clamped);
          _ctrl.text = clamped.round().toString();
        } else {
          _ctrl.text = widget.value.round().toString();
        }
      },
    );
  }
}

class _PhotoEffectSpec {
  final String id;
  final String name;
  final String subtitle;
  final String assetPath;
  final FilterSettings filters;

  const _PhotoEffectSpec({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.assetPath,
    required this.filters,
  });
}

class _SigPoint {
  final Offset pos;
  final int timestampMs;
  const _SigPoint(this.pos, this.timestampMs);
}

class _SigStroke {
  List<_SigPoint> points;
  final Color color;
  final double width;
  final String penType;

  _SigStroke({
    required this.points,
    required this.color,
    required this.width,
    this.penType = 'fountain',
  });
}

/// Decimates hand-tremor jitter and runs pinned-endpoint Chaikin curve smoothing.
List<_SigPoint> _smoothSigPoints(List<_SigPoint> raw, {int passes = 3}) {
  if (raw.length < 3) return raw;
  final decimated = <_SigPoint>[raw.first];
  const minDist = 3.2;
  for (int i = 1; i < raw.length - 1; i++) {
    if ((raw[i].pos - decimated.last.pos).distance >= minDist) {
      decimated.add(raw[i]);
    }
  }
  decimated.add(raw.last);
  if (decimated.length < 3) return decimated;

  var pts = decimated;
  for (int pass = 0; pass < passes; pass++) {
    final next = <_SigPoint>[pts.first];
    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      next.add(_SigPoint(
        Offset(a.pos.dx * 0.75 + b.pos.dx * 0.25,
            a.pos.dy * 0.75 + b.pos.dy * 0.25),
        (a.timestampMs * 0.75 + b.timestampMs * 0.25).round(),
      ));
      next.add(_SigPoint(
        Offset(a.pos.dx * 0.25 + b.pos.dx * 0.75,
            a.pos.dy * 0.25 + b.pos.dy * 0.75),
        (a.timestampMs * 0.25 + b.timestampMs * 0.75).round(),
      ));
    }
    next.add(pts.last);
    pts = next;
  }
  return pts;
}

void _paintSignatureStrokeList(
  Canvas canvas,
  List<_SigStroke> strokes, {
  required double scale,
  required double offsetX,
  required double offsetY,
  double widthMultiplier = 1.0,
}) {
  Offset mapPt(Offset p) =>
      Offset(p.dx * scale + offsetX, p.dy * scale + offsetY);

  void drawUniformSmooth(_SigStroke stroke, double wFactor, double opacity) {
    final pts = stroke.points;
    final w = (stroke.width * widthMultiplier * wFactor).clamp(1.2, 28.0);
    final paint = Paint()
      ..color =
          opacity < 0.99 ? stroke.color.withOpacity(opacity) : stroke.color
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (pts.length == 1) {
      canvas.drawCircle(
        mapPt(pts.first.pos),
        w / 2,
        Paint()..color = paint.color,
      );
      return;
    }

    final path = Path();
    final p0 = mapPt(pts.first.pos);
    path.moveTo(p0.dx, p0.dy);
    for (int i = 1; i < pts.length - 1; i++) {
      final curr = mapPt(pts[i].pos);
      final next = mapPt(pts[i + 1].pos);
      final mid = Offset((curr.dx + next.dx) / 2.0, (curr.dy + next.dy) / 2.0);
      path.quadraticBezierTo(curr.dx, curr.dy, mid.dx, mid.dy);
    }
    final last = mapPt(pts.last.pos);
    path.lineTo(last.dx, last.dy);
    canvas.drawPath(path, paint);
  }

  for (final stroke in strokes) {
    final pts = stroke.points;
    if (pts.isEmpty) continue;
    final pen = stroke.penType;

    if (pen == 'ballpoint') {
      drawUniformSmooth(stroke, 1.0, 1.0);
      continue;
    }
    if (pen == 'fineliner') {
      drawUniformSmooth(stroke, 0.52, 1.0);
      continue;
    }
    if (pen == 'marker') {
      drawUniformSmooth(stroke, 1.85, 0.9);
      continue;
    }

    final baseWidth = (stroke.width * widthMultiplier).clamp(1.5, 26.0);
    if (pts.length == 1) {
      canvas.drawCircle(
        mapPt(pts.first.pos),
        baseWidth / 2,
        Paint()..color = stroke.color,
      );
      continue;
    }

    final fillPaint = Paint()
      ..color = stroke.color
      ..style = PaintingStyle.fill;

    if (pen == 'calligraphy') {
      final nibHalfLen = baseWidth * 0.78;
      final nibHalfThick = math.max(1.0, baseWidth * 0.16);
      const nibAngle = -math.pi / 4.0;
      for (int i = 0; i < pts.length - 1; i++) {
        final p0 = mapPt(pts[i].pos);
        final p1 = mapPt(pts[i + 1].pos);
        final dist = (p1 - p0).distance;
        final steps = math.max(1, (dist / 2.0).ceil());
        for (int st = 0; st <= steps; st++) {
          final f = st / steps;
          final px = p0.dx + (p1.dx - p0.dx) * f;
          final py = p0.dy + (p1.dy - p0.dy) * f;
          canvas.save();
          canvas.translate(px, py);
          canvas.rotate(nibAngle);
          canvas.drawRect(
            Rect.fromCenter(
                center: Offset.zero,
                width: nibHalfLen * 2,
                height: nibHalfThick * 2),
            fillPaint,
          );
          canvas.restore();
        }
      }
      continue;
    }

    // Fountain Nib or Brush Pen
    double smoothedR = baseWidth * 0.52;
    final total = pts.length;
    for (int i = 0; i < total - 1; i++) {
      final p0 = mapPt(pts[i].pos);
      final p1 = mapPt(pts[i + 1].pos);
      final delta = p1 - p0;
      final segLen = delta.distance;
      if (segLen < 0.05) continue;

      final progress = i / math.max(1, total - 1);
      final edgeTaper = (progress / 0.1).clamp(0.0, 1.0) * 0.28 +
          ((1.0 - progress) / 0.14).clamp(0.0, 1.0) * 0.38 +
          0.34;

      double targetR = baseWidth * 0.5;
      if (pen == 'fountain') {
        final angle = math.atan2(delta.dy, delta.dx);
        final nibMod = 0.44 + 0.68 * math.sin(angle - math.pi * 0.22).abs();
        targetR = (baseWidth * 0.62) * nibMod * edgeTaper;
      } else {
        final dt = math.max(6, pts[i + 1].timestampMs - pts[i].timestampMs);
        final speed = segLen / dt;
        final pressure = (1.38 - speed * 0.42).clamp(0.32, 1.55);
        targetR = (baseWidth * 0.60) * pressure * edgeTaper;
      }

      final prevR = smoothedR;
      smoothedR = prevR * 0.68 + targetR * 0.32;
      final steps = math.max(1, (segLen / 1.8).ceil());
      for (int st = 0; st <= steps; st++) {
        final f = st / steps;
        final cx = p0.dx + delta.dx * f;
        final cy = p0.dy + delta.dy * f;
        final r = math.max(0.75, prevR + (smoothedR - prevR) * f);
        canvas.drawCircle(Offset(cx, cy), r, fillPaint);
      }
    }
  }
}

class _SignaturePadPainter extends CustomPainter {
  final List<_SigStroke> strokes;
  final Size sourceSize;
  _SignaturePadPainter(this.strokes, this.sourceSize);

  @override
  void paint(Canvas canvas, Size size) {
    final sw = math.max(1.0, sourceSize.width);
    final sh = math.max(1.0, sourceSize.height);
    final scale = math.min(size.width / sw, size.height / sh);
    final ox = (size.width - sw * scale) / 2.0;
    final oy = (size.height - sh * scale) / 2.0;

    _paintSignatureStrokeList(
      canvas,
      strokes,
      scale: scale,
      offsetX: ox,
      offsetY: oy,
      widthMultiplier: scale,
    );
  }

  @override
  bool shouldRepaint(covariant _SignaturePadPainter oldDelegate) => true;
}

class _StampPainter extends CustomPainter {
  final String shape;
  final String org;
  final String status;
  final String sub;
  final Color inkColor;
  final bool showDate;
  final bool transparentBg;

  const _StampPainter({
    required this.shape,
    required this.org,
    required this.status,
    required this.sub,
    required this.inkColor,
    required this.showDate,
    required this.transparentBg,
  });

  bool _isRtl(String text) => RegExp(r'[\u0600-\u06FF]').hasMatch(text);

  String _todayBadge() {
    final now = DateTime.now();
    const months = [
      'JAN',
      'FEB',
      'MAR',
      'APR',
      'MAY',
      'JUN',
      'JUL',
      'AUG',
      'SEP',
      'OCT',
      'NOV',
      'DEC'
    ];
    final d = now.day.toString().padLeft(2, '0');
    return '$d ${months[now.month - 1]} ${now.year}';
  }

  void _paintCenteredText(
    Canvas canvas,
    String text,
    Offset center,
    double maxW,
    double fontSize, {
    FontWeight weight = FontWeight.w700,
    Color? color,
    String? fontFamily,
  }) {
    final rtl = _isRtl(text);
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color ?? inkColor,
          fontSize: fontSize,
          fontWeight: weight,
          fontFamily:
              fontFamily ?? (rtl ? 'NotoNaskhArabic' : 'PlusJakartaSans'),
        ),
      ),
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxW);
    tp.paint(
        canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  void _paintArcLatin(Canvas canvas, String text, Offset center, double radius,
      bool isTop, double fontSize) {
    final chars = text.trim().toUpperCase().split('');
    if (chars.isEmpty) return;
    final painters = <TextPainter>[];
    double totalW = 0;
    for (final ch in chars) {
      final tp = TextPainter(
        text: TextSpan(
          text: ch,
          style: TextStyle(
              color: inkColor,
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              fontFamily: 'PlusJakartaSans'),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painters.add(tp);
      totalW += tp.width + 2.0;
    }
    final totalAngle = math.min(math.pi * 1.15, totalW / math.max(1.0, radius));
    final stepScale = totalAngle / math.max(1.0, totalW);
    double cursor =
        isTop ? -math.pi / 2 - totalAngle / 2 : math.pi / 2 + totalAngle / 2;

    for (final tp in painters) {
      final half = ((tp.width + 2.0) * stepScale) / 2;
      cursor += isTop ? half : -half;
      canvas.save();
      canvas.translate(center.dx + math.cos(cursor) * radius,
          center.dy + math.sin(cursor) * radius);
      canvas.rotate(isTop ? cursor + math.pi / 2 : cursor - math.pi / 2);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
      cursor += isTop ? half : -half;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w / 2, h / 2);
    final orgText = org.trim().isEmpty ? 'ORGANIZATION' : org.trim();
    final statusText = status.trim().isEmpty ? 'STATUS' : status.trim();
    final subText = sub.trim().isEmpty ? 'OFFICIAL SEAL' : sub.trim();
    final today = _todayBadge();

    final outerStroke = Paint()
      ..color = inkColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.014;
    final thinStroke = Paint()
      ..color = inkColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.005;

    if (shape == 'round') {
      final rOuter = math.min(w, h) * 0.43;
      final rInner = rOuter * 0.67;
      canvas.drawCircle(center, rOuter, outerStroke);
      canvas.drawCircle(center, rOuter - w * 0.02, thinStroke);
      canvas.drawCircle(center, rInner, thinStroke..strokeWidth = w * 0.006);

      final textR = (rOuter - w * 0.02 + rInner) / 2;
      if (_isRtl(orgText)) {
        _paintCenteredText(canvas, orgText,
            Offset(center.dx, center.dy - textR + 2), rInner * 1.4, w * 0.045);
      } else {
        _paintArcLatin(canvas, orgText, center, textR, true, w * 0.042);
      }
      if (_isRtl(subText)) {
        _paintCenteredText(canvas, subText,
            Offset(center.dx, center.dy + textR - 2), rInner * 1.4, w * 0.04);
      } else {
        _paintArcLatin(canvas, subText, center, textR, false, w * 0.036);
      }

      final bw = rInner * 2.25;
      final bh = w * 0.14;
      final rect = Rect.fromCenter(center: center, width: bw, height: bh);
      canvas.drawRect(
          rect,
          Paint()
            ..color =
                transparentBg ? Colors.white.withOpacity(0.92) : Colors.white);
      canvas.drawRect(
          rect,
          Paint()
            ..color = inkColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.007);
      _paintCenteredText(
        canvas,
        statusText,
        Offset(center.dx, showDate ? center.dy - w * 0.02 : center.dy),
        bw - 16,
        w * 0.052,
        weight: FontWeight.w800,
      );
      if (showDate) {
        _paintCenteredText(canvas, today,
            Offset(center.dx, center.dy + w * 0.034), bw - 16, w * 0.028);
      }
    } else if (shape == 'oval') {
      final rx = w * 0.44;
      final ry = h * 0.34;
      canvas.drawOval(
          Rect.fromCenter(center: center, width: rx * 2, height: ry * 2),
          outerStroke);
      canvas.drawOval(
          Rect.fromCenter(
              center: center,
              width: (rx - w * 0.022) * 2,
              height: (ry - w * 0.022) * 2),
          thinStroke);

      canvas.drawLine(Offset(center.dx - rx * 0.7, center.dy - ry * 0.28),
          Offset(center.dx + rx * 0.7, center.dy - ry * 0.28), thinStroke);
      canvas.drawLine(Offset(center.dx - rx * 0.7, center.dy + ry * 0.28),
          Offset(center.dx + rx * 0.7, center.dy + ry * 0.28), thinStroke);

      _paintCenteredText(
          canvas,
          _isRtl(orgText) ? orgText : orgText.toUpperCase(),
          Offset(center.dx, center.dy - ry * 0.54),
          rx * 1.35,
          w * 0.042);
      _paintCenteredText(
          canvas,
          _isRtl(subText) ? subText : subText.toUpperCase(),
          Offset(center.dx, center.dy + ry * 0.54),
          rx * 1.35,
          w * 0.036);
      _paintCenteredText(
          canvas,
          statusText,
          Offset(center.dx, showDate ? center.dy - w * 0.02 : center.dy),
          rx * 1.5,
          w * 0.056,
          weight: FontWeight.w800);
      if (showDate) {
        _paintCenteredText(canvas, today,
            Offset(center.dx, center.dy + w * 0.036), rx * 1.25, w * 0.028);
      }
    } else {
      final bw = w * 0.84;
      final bh = h * 0.52;
      final rect = Rect.fromCenter(center: center, width: bw, height: bh);
      canvas.drawRect(rect, outerStroke);
      canvas.drawRect(rect.deflate(w * 0.02), thinStroke);

      _paintCenteredText(
          canvas,
          _isRtl(orgText) ? orgText : orgText.toUpperCase(),
          Offset(center.dx, rect.top + bh * 0.2),
          bw - 28,
          w * 0.04);
      _paintCenteredText(
          canvas,
          statusText,
          Offset(center.dx,
              showDate ? center.dy - w * 0.01 : center.dy + w * 0.01),
          bw - 28,
          w * 0.068,
          weight: FontWeight.w800);
      canvas.drawLine(Offset(rect.left + w * 0.04, rect.bottom - bh * 0.25),
          Offset(rect.right - w * 0.04, rect.bottom - bh * 0.25), thinStroke);

      final botText = showDate ? '$subText · $today' : subText;
      _paintCenteredText(
          canvas,
          _isRtl(botText) ? botText : botText.toUpperCase(),
          Offset(center.dx, rect.bottom - bh * 0.14),
          bw - 32,
          w * 0.032);
    }
  }

  @override
  bool shouldRepaint(covariant _StampPainter oldDelegate) => true;
}

class _ScanRenderArgs {
  final Uint8List rawBytes;
  final int rotationDeg;
  const _ScanRenderArgs(this.rawBytes, this.rotationDeg);
}

class _ScanRenderOutput {
  final Uint8List previewBytes;
  final int width;
  final int height;
  const _ScanRenderOutput(this.previewBytes, this.width, this.height);
}

_ScanRenderOutput _decodeAndRenderScanIsolate(_ScanRenderArgs args) {
  var decoded = img.decodeImage(args.rawBytes);
  if (decoded == null) {
    return _ScanRenderOutput(args.rawBytes, 1000, 1400);
  }
  if (args.rotationDeg % 360 != 0) {
    decoded = img.copyRotate(decoded, angle: args.rotationDeg);
  }
  if (math.max(decoded.width, decoded.height) > 2000) {
    final scale = 2000 / math.max(decoded.width, decoded.height);
    decoded = img.copyResize(
      decoded,
      width: math.max(1, (decoded.width * scale).round()),
      height: math.max(1, (decoded.height * scale).round()),
    );
  }
  final jpg = Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
  return _ScanRenderOutput(jpg, decoded.width, decoded.height);
}

class _FontCatalogEntry {
  final String family;
  final String name;
  final String script;
  final String sample;
  final bool isRtl;
  final double defaultLineHeight;
  final bool bundled;
  final String ttfUrl;

  const _FontCatalogEntry({
    required this.family,
    required this.name,
    required this.script,
    required this.sample,
    required this.isRtl,
    required this.defaultLineHeight,
    required this.bundled,
    required this.ttfUrl,
  });
}

class _CustomInstalledFont {
  final String family;
  final String name;
  final String script;
  final String filePath;
  final bool isRtl;
  final double defaultLineHeight;

  const _CustomInstalledFont({
    required this.family,
    required this.name,
    required this.script,
    required this.filePath,
    required this.isRtl,
    required this.defaultLineHeight,
  });
}

(Uint8List, String)? _rotateImage90Isolate((Uint8List, String) args) {
  final decoded = img.decodeImage(args.$1);
  if (decoded == null) return null;
  final oriented = img.bakeOrientation(decoded);
  final rotated = img.copyRotate(oriented, angle: 90);
  final preferPng = args.$2 == '.png' || rotated.numChannels == 4;
  if (preferPng) {
    return (Uint8List.fromList(img.encodePng(rotated)), '.png');
  }
  return (Uint8List.fromList(img.encodeJpg(rotated, quality: 95)), '.jpg');
}
