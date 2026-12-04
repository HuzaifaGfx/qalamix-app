import 'dart:convert';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/models/design_project.dart';

void main() {
  test('.qalamix import round-trips text styles and preserves legacy files',
      () async {
    final styledText = DesignLayer(
      id: 'txt_1',
      name: 'Styled Heading',
      type: LayerType.text,
      text: 'Qalamix',
      isRtl: true,
      blendMode: BlendMode.multiply,
      letterSpacing: 1.5,
      textStrokeColor: const Color(0xFFB91C1C),
      textStrokeWidth: 3.0,
      textShadowColor: const Color(0xAA000000),
      textShadowBlur: 8.0,
      textShadowOffsetX: 2.0,
      textShadowOffsetY: 4.0,
      filters: FilterSettings(brightness: 1.15, sepia: 0.2),
    );

    final project = DesignProject(
      id: 'proj_1',
      name: 'Styled Bundle Test',
      updatedAt: 1700000000000,
      pages: [
        DocumentPage(
          id: 'pg_1',
          title: 'Page 1',
          layers: [styledText],
        ),
      ],
    );

    final bundle = <String, dynamic>{
      'format': 'qalamix_project_v1',
      'exportedAt': 1700000000000,
      'project': jsonDecode(project.encode()),
      'embeddedImages': <String, String>{},
    };

    final imported = await parseImportedProjectBundle(
      jsonEncode(bundle),
      nowMs: 1700000001000,
    );

    expect(imported.pages, hasLength(1));
    expect(imported.pages.first.layers, hasLength(1));
    final layer = imported.pages.first.layers.first;
    expect(layer.letterSpacing, 1.5);
    expect(layer.textStrokeWidth, 3.0);
    expect(layer.textStrokeColor.value, 0xFFB91C1C);
    expect(layer.textShadowBlur, 8.0);
    expect(layer.textShadowColor.value, 0xAA000000);
    expect(layer.textShadowOffsetX, 2.0);
    expect(layer.textShadowOffsetY, 4.0);
    expect(layer.isRtl, isTrue);
    expect(layer.blendMode, BlendMode.multiply);
    expect(layer.filters.brightness, 1.15);

    // Legacy bundle omitting the 7 new text style keys must still parse cleanly
    final legacyBundle = {
      'format': 'qalamix_project_v1',
      'project': {
        'id': 'old_proj',
        'name': 'Legacy Project',
        'pages': [
          {
            'id': 'pg_old',
            'title': 'Page 1',
            'layers': [
              {
                'id': 'l_old',
                'name': 'Legacy Text',
                'type': 'text',
                'text': 'Hello',
                'x': 20,
                'y': 30,
              }
            ],
          }
        ],
      },
      'embeddedImages': <String, String>{},
    };

    final legacyImported = await parseImportedProjectBundle(
      jsonEncode(legacyBundle),
      nowMs: 1700000002000,
    );
    final oldLayer = legacyImported.pages.first.layers.first;
    expect(oldLayer.text, 'Hello');
    expect(oldLayer.letterSpacing, 0.0);
    expect(oldLayer.textStrokeWidth, 0.0);
    expect(oldLayer.textShadowBlur, 0.0);
  });

  test('imported page without width/height takes its size from its layers',
      () async {
    // Item 8 (29 Nov 2026, Huzaifa): the canvas must come from the
    // file, never from the 900x1200 new-project default. A page with
    // no stored size whose layers span 1080x1920 imports at 1080x1920.
    final bundle = {
      'format': 'qalamix_project_v1',
      'project': {
        'id': 'sizeless_proj',
        'name': 'Sizeless Import',
        'pages': [
          {
            'id': 'pg_nosize',
            'title': 'Page 1',
            'layers': [
              {
                'id': 'l_bg',
                'name': 'Background',
                'type': 'shape',
                'x': 0,
                'y': 0,
                'width': 1080,
                'height': 1920,
              },
              {
                'id': 'l_txt',
                'name': 'Title',
                'type': 'text',
                'text': 'Hello',
                'x': 100,
                'y': 200,
                'width': 400,
                'height': 120,
              },
            ],
          }
        ],
      },
      'embeddedImages': <String, String>{},
    };
    final imported = await parseImportedProjectBundle(
      jsonEncode(bundle),
      nowMs: 1700000003000,
    );
    expect(imported.pages, hasLength(1));
    expect(imported.pages.first.width, 1080);
    expect(imported.pages.first.height, 1920);

    // A stored size always wins over the layer extents.
    final sizedBundle = {
      'format': 'qalamix_project_v1',
      'project': {
        'id': 'sized_proj',
        'name': 'Sized Import',
        'pages': [
          {
            'id': 'pg_sized',
            'title': 'Page 1',
            'width': 800,
            'height': 600,
            'layers': [
              {
                'id': 'l_big',
                'name': 'Big Layer',
                'type': 'shape',
                'x': 0,
                'y': 0,
                'width': 1080,
                'height': 1920,
              },
            ],
          }
        ],
      },
      'embeddedImages': <String, String>{},
    };
    final sized = await parseImportedProjectBundle(
      jsonEncode(sizedBundle),
      nowMs: 1700000004000,
    );
    expect(sized.pages.first.width, 800);
    expect(sized.pages.first.height, 600);

    // An empty page has nothing to infer from — the 900x1200
    // new-project default is the last resort there only.
    final emptyBundle = {
      'format': 'qalamix_project_v1',
      'project': {
        'id': 'empty_proj',
        'name': 'Empty Import',
        'pages': [
          {'id': 'pg_empty', 'title': 'Page 1', 'layers': []},
        ],
      },
      'embeddedImages': <String, String>{},
    };
    final empty = await parseImportedProjectBundle(
      jsonEncode(emptyBundle),
      nowMs: 1700000005000,
    );
    expect(empty.pages.first.width, 900);
    expect(empty.pages.first.height, 1200);
  });

  test('imported page without width/height takes its size from the FIRST layer',
      () async {
    // Clarified 29 Nov 2026 (Huzaifa): canvas size = first layer's
    // size, even when a later layer sticks out further. First layer
    // 800x600, second layer reaching 1080x1920 -> canvas is 800x600.
    final bundle = {
      'format': 'qalamix_project_v1',
      'project': {
        'id': 'first_layer_proj',
        'name': 'First Layer Import',
        'pages': [
          {
            'id': 'pg_first',
            'title': 'Page 1',
            'layers': [
              {
                'id': 'l_first',
                'name': 'Background',
                'type': 'shape',
                'x': 0,
                'y': 0,
                'width': 800,
                'height': 600,
              },
              {
                'id': 'l_wide',
                'name': 'Wide Layer',
                'type': 'shape',
                'x': 500,
                'y': 1000,
                'width': 580,
                'height': 920,
              },
            ],
          }
        ],
      },
      'embeddedImages': <String, String>{},
    };
    final imported = await parseImportedProjectBundle(
      jsonEncode(bundle),
      nowMs: 1700000006000,
    );
    expect(imported.pages, hasLength(1));
    expect(imported.pages.first.width, 800);
    expect(imported.pages.first.height, 600);
  });
}
