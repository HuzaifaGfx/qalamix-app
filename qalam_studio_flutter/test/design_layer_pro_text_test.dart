// Round-3 pro poster tools — DesignLayer unit tests.
//
// Covers the shape-gradient fields the server template parser emits
// (exact JSON names: `shapeGradientColors`, `shapeGradientDirection`)
// and the pro text fields the Studio text panel edits (line height,
// letter spacing, shadow, stroke, highlight). No UI, no network:
// pure model round-trips, including the DesignProject.encode/decode
// path that undo/redo and autosave go through.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/models/design_project.dart';

DesignLayer shapeLayer({
  List<Color> gradientColors = const [],
  String direction = 'vertical',
}) {
  return DesignLayer(
    id: 'shape_1',
    name: 'Background',
    type: LayerType.shape,
    shapeKind: 'rect',
    textColor: const Color(0xFF1B2A4A),
    shapeGradientColors: gradientColors,
    shapeGradientDirection: direction,
  );
}

void main() {
  group('shape gradient JSON', () {
    test('two-stop diagonal gradient round-trips', () {
      final layer = shapeLayer(
        gradientColors: const [
          Color(0xFF1B2A4A),
          Color(0xFF0F1B33),
        ],
        direction: 'diagonal',
      );
      final json = layer.toJson();
      expect(json['shapeGradientColors'], [0xFF1B2A4A, 0xFF0F1B33]);
      expect(json['shapeGradientDirection'], 'diagonal');

      final back = DesignLayer.fromJson(json);
      expect(back.hasShapeGradient, isTrue);
      expect(back.shapeGradientColors,
          [const Color(0xFF1B2A4A), const Color(0xFF0F1B33)]);
      expect(back.shapeGradientDirection, 'diagonal');
    });

    test('three-stop gradient is preserved (server may emit 3 stops)', () {
      final layer = shapeLayer(
        gradientColors: const [
          Color(0xFFF6E27A),
          Color(0xFFD4AF37),
          Color(0xFFAA8A2E),
        ],
      );
      final back = DesignLayer.fromJson(layer.toJson());
      expect(back.shapeGradientColors.length, 3);
      expect(back.shapeGradientColors[1], const Color(0xFFD4AF37));
    });

    test('hex-string stops parse (server parser emits hex)', () {
      final back = DesignLayer.fromJson({
        'id': 's1',
        'name': 'Gold foil',
        'type': 'shape',
        'shapeGradientColors': ['#F6E27A', '#D4AF37', '#AA8A2E'],
        'shapeGradientDirection': 'horizontal',
      });
      expect(back.hasShapeGradient, isTrue);
      expect(back.shapeGradientColors[0], const Color(0xFFF6E27A));
      expect(back.shapeGradientColors[2], const Color(0xFFAA8A2E));
      expect(back.shapeGradientDirection, 'horizontal');
    });

    test('missing fields mean no gradient, vertical by default', () {
      final back = DesignLayer.fromJson({
        'id': 's1',
        'name': 'Flat',
        'type': 'shape',
      });
      expect(back.hasShapeGradient, isFalse);
      expect(back.shapeGradientColors, isEmpty);
      expect(back.shapeGradientDirection, 'vertical');
    });

    test('one stop is not a gradient; unknown direction falls back', () {
      final back = DesignLayer.fromJson({
        'id': 's1',
        'name': 'One stop',
        'type': 'shape',
        'shapeGradientColors': [0xFFD4AF37],
        'shapeGradientDirection': 'radial',
      });
      expect(back.hasShapeGradient, isFalse);
      expect(back.shapeGradientDirection, 'vertical');
    });

    test('direction is case-insensitive; bad stops are skipped', () {
      final back = DesignLayer.fromJson({
        'id': 's1',
        'name': 'Messy',
        'type': 'shape',
        'shapeGradientColors': ['#D4AF37', '#zzz', 0xFFAA8A2E, 42.5],
        'shapeGradientDirection': 'HORIZONTAL',
      });
      expect(back.shapeGradientDirection, 'horizontal');
      expect(back.shapeGradientColors,
          [const Color(0xFFD4AF37), const Color(0xFFAA8A2E)]);
    });

    test('cloneWithNewId copies the gradient (duplicate keeps it)', () {
      final layer = shapeLayer(
        gradientColors: const [Color(0xFF1B2A4A), Color(0xFF0F1B33)],
        direction: 'horizontal',
      );
      final copy = layer.cloneWithNewId('dup_1');
      expect(copy.shapeGradientColors,
          [const Color(0xFF1B2A4A), const Color(0xFF0F1B33)]);
      expect(copy.shapeGradientDirection, 'horizontal');
      // The copy owns its list: editing it must not touch the original.
      copy.shapeGradientColors[0] = const Color(0xFFFFFFFF);
      expect(layer.shapeGradientColors[0], const Color(0xFF1B2A4A));
    });

    test('gradient survives the project encode/decode (undo path)', () {
      final project = DesignProject(
        id: 'proj_1',
        name: 'Poster',
        updatedAt: 1,
        pages: [
          DocumentPage(
            id: 'page_1',
            title: 'Page 1',
            width: 800,
            height: 1000,
            layers: [
              shapeLayer(
                gradientColors: const [
                  Color(0xFF1B2A4A),
                  Color(0xFF0F1B33),
                ],
                direction: 'diagonal',
              ),
            ],
          ),
        ],
      );
      final back = DesignProject.decode(project.encode());
      final layer = back.pages.single.layers.single;
      expect(layer.hasShapeGradient, isTrue);
      expect(layer.shapeGradientDirection, 'diagonal');
      expect(layer.shapeGradientColors[1], const Color(0xFF0F1B33));
    });
  });

  group('pro text fields JSON', () {
    test('line height, letter spacing, shadow, stroke round-trip', () {
      final layer = DesignLayer(
        id: 'txt_1',
        name: 'Headline',
        type: LayerType.text,
        text: 'EID MUBARAK',
        fontFamily: 'PlayfairDisplay',
        fontSize: 72,
        lineHeight: 1.1,
        letterSpacing: 6.0,
        textColor: const Color(0xFFD4AF37),
        textAlign: TextAlign.center,
        textBgColor: const Color(0xE61B2A4A),
        textStrokeColor: const Color(0xFF000000),
        textStrokeWidth: 2.0,
        textShadowColor: const Color(0x80000000),
        textShadowBlur: 8.0,
        textShadowOffsetX: 2.0,
        textShadowOffsetY: 3.0,
      );
      final back = DesignLayer.fromJson(layer.toJson());
      expect(back.lineHeight, 1.1);
      expect(back.letterSpacing, 6.0);
      expect(back.textAlign, TextAlign.center);
      expect(back.textBgColor, const Color(0xE61B2A4A));
      expect(back.textStrokeWidth, 2.0);
      expect(back.textStrokeColor, const Color(0xFF000000));
      expect(back.textShadowBlur, 8.0);
      expect(back.textShadowOffsetX, 2.0);
      expect(back.textShadowOffsetY, 3.0);
      expect(back.textShadowColor, const Color(0x80000000));
    });

    test('Nastaliq line height 2.3 survives the undo encode path', () {
      final layer = DesignLayer(
        id: 'txt_2',
        name: 'Greeting',
        type: LayerType.text,
        text: 'عید مبارک',
        isRtl: true,
        fontFamily: 'NotoNastaliqUrdu',
        lineHeight: 2.3,
      );
      final project = DesignProject(
        id: 'proj_2',
        name: 'Eid',
        updatedAt: 2,
        pages: [
          DocumentPage(
            id: 'page_1',
            title: 'Page 1',
            layers: [layer],
          ),
        ],
      );
      final back =
          DesignProject.decode(project.encode()).pages.single.layers.single;
      expect(back.lineHeight, 2.3);
      expect(back.fontFamily, 'NotoNastaliqUrdu');
    });
  });
}
