import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_painter/flutter_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/study_notes/paper_input.dart';
import 'package:xiaoqi_app/features/study_notes/paper_shapes.dart';
import 'package:xiaoqi_app/features/study_notes/paper_stroke.dart';
import 'package:xiaoqi_app/features/study_notes/paper_tools.dart';

void main() {
  group('shape recognition', () {
    test('checks closure, corners, elbows, wings and curves', () {
      PaperShape? recognize(List<Offset> p) => fitPaperShape(p, PaperShape.auto)?.kind;
      const a = Offset(12, 20), b = Offset(114, 17), c = Offset(112, 90), d = Offset(14, 88);
      expect(recognize([a, b, c, d, a]), PaperShape.rectangle);
      expect(recognize([a, b, c, a]), PaperShape.triangle);
      expect(recognize([a, b, c]), PaperShape.elbow);
      expect(recognize(ovalPoints(const Rect.fromLTWH(3, 5, 170, 91))), PaperShape.ellipse);
      expect(recognize([a, const Offset(51, 21), b]), PaperShape.line);
      expect(recognize([a, const Offset(51, 54), b]), PaperShape.curve);
      expect(
        recognize([a, b, const Offset(90, 4), b, const Offset(88, 35)]),
        PaperShape.arrow,
      );
      expect(recognize([a, a]), isNull);
      expect(fitPaperShape([a, const Offset(51, 54), b], PaperShape.auto, hold: true), isNull);
      for (final type in PaperShape.values) {
        expect(fitPaperShape([a, c], type), isNotNull);
      }
    });

    test('partial eraser splits a fast crossing exactly once, whole removes the stroke', () {
      final source = PaperStroke(
        path: const [Offset.zero, Offset(300, 0)],
        strokeWidth: 4,
        color: Colors.red,
        tail: PaperEnd.arrow,
      );
      List<PaperStroke>? erase(double x, bool whole) =>
          erasePaperInk(source, Offset(x, -100), Offset(x, 100), 14, whole: whole);
      final parts = erase(140, false)!;
      expect(parts, hasLength(2));
      expect(parts.first.path.last.dx, lessThan(132));
      expect(parts.last.path.first.dx, greaterThan(148));
      expect(parts.first.tail, PaperEnd.none);
      expect(parts.last.tail, PaperEnd.arrow);
      expect(parts.map((p) => p.id).toSet(), hasLength(2));
      expect(erase(140, true), isEmpty);
      expect(erase(400, true), isNull);
    });
    test('styled groups reopen, ordinary painter still reads the path', () async {
      final source = PaperStroke(
        path: const [Offset(1, 1), Offset(200, 10)],
        strokeWidth: 7,
        color: Colors.red,
        line: PaperLine.dotted,
        head: PaperEnd.dot,
        tail: PaperEnd.arrow,
        nib: PaperNib.shape,
        shape: PaperShape.line,
        group: 'arrows',
        filled: true,
      );
      final doc =
          jsonDecode(jsonEncode(await encodePaperInk([source]))) as Map<String, Object?>;
      final read = (await decodePaperInk(doc)).single as PaperStroke;
      expect(read.metadata, source.metadata);
      expect(read.path, source.path);
      expect((await DrawableJsonCodec().decode(doc)).single, isA<FreeStyleDrawable>());
    });
  });
  late PainterController controller;
  late PaperBrush brush;
  Future<void> mount(WidgetTester t) async {
    controller = PainterController();
    brush = PaperBrush();
    addTearDown(() {
      controller.dispose();
      brush.dispose();
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              PaperInput(controller: controller, brush: brush, size: const Size(800, 600)),
              PaperToolbar(brush: brush),
            ],
          ),
        ),
      ),
    );
    await t.pump();
  }

  List<PaperStroke> ink() => controller.value.drawables.cast<PaperStroke>();
  testWidgets(
    'finger toggles controls without ink, pen tap dots, a new stroke postpones restore',
    (t) async {
      await mount(t);
      const pos = Offset(154, 290);
      await t.tapAt(pos);
      await t.pump();
      expect(brush.visible, isFalse);
      expect(ink(), isEmpty);
      await t.tapAt(pos);
      await t.pump();
      expect(brush.visible, isTrue);
      final pen = await t.startGesture(pos, kind: PointerDeviceKind.stylus);
      await t.pump();
      expect(brush.visible, isFalse);
      await pen.up();
      await t.pump(const Duration(milliseconds: 900));
      expect(ink().single.path, [pos]);
      await t.dragFrom(pos, const Offset(90, -20));
      await t.pump(const Duration(milliseconds: 600));
      expect(brush.visible, isFalse);
      await t.pump(const Duration(milliseconds: 601));
      expect(brush.visible, isTrue);
      expect(brush.panel, isNull);
      expect(ink(), hasLength(2));
      expect(ink().last.shape, isNull);
    },
  );

  testWidgets('hold fits, rotates, resizes, undo returns original, toggle keeps original', (
    t,
  ) async {
    await mount(t);
    const a = Offset(80, 300), b = Offset(180, 300), c = Offset(80, 450);
    for (final enabled in [true, false]) {
      brush.hold = enabled;
      final pen = await t.startGesture(a);
      await pen.moveTo(const Offset(138, 302));
      await pen.moveTo(b);
      await t.pump(const Duration(milliseconds: 370));
      await pen.moveTo(c);
      await pen.up();
      await t.pump();
      final stroke = ink().last;
      expect(stroke.shape, enabled ? PaperShape.line : null);
      expect((stroke.path.last - c).distance, lessThan(.001));
      if (enabled) {
        controller.undo();
        expect(ink().single.path, [a, const Offset(138, 302), b]);
        controller.redo();
        expect(ink().single.shape, PaperShape.line);
      }
    }
    brush.pause();
  });

  testWidgets('auto detects on release, shape preferences survive, only main bar reappears', (
    t,
  ) async {
    await mount(t);
    await t.tap(find.byTooltip('图形'));
    await t.pump();
    expect(brush.shape, PaperShape.auto);
    await t.tap(find.byTooltip('虚线'));
    await t.pump();
    final p = await t.startGesture(const Offset(85, 240));
    await p.moveTo(const Offset(222, 245));
    await p.moveTo(const Offset(220, 414));
    await p.moveTo(const Offset(86, 417));
    await p.moveTo(const Offset(86, 245));
    await t.pump();
    expect(ink(), isEmpty);
    await p.up();
    await t.pump(const Duration(milliseconds: 1250));
    expect(ink().single.shape, PaperShape.rectangle);
    expect(ink().single.line, PaperLine.dashed);
    expect(brush.active, PaperTool.shape);
    expect(brush.panel, isNull);
    controller.undo();
    expect(ink().single.shape, isNull);
    controller.undo();
    expect(ink(), isEmpty);
  });

  testWidgets('lasso groups, moves and scales as single undo units', (t) async {
    await mount(t);
    controller.addDrawables([
      for (final y in [302.0, 344.0, 480.0])
        PaperStroke(path: [Offset(82, y), Offset(190, y)], color: Colors.red, strokeWidth: 3),
    ]);
    brush.select(PaperTool.lasso);
    final p = await t.startGesture(const Offset(52, 259));
    for (final v in const [
      Offset(219, 256),
      Offset(219, 380),
      Offset(50, 376),
      Offset(52, 259),
    ]) {
      await p.moveTo(v);
    }
    await p.up();
    await t.pump();
    await t.tap(find.text('组合'));
    await t.pump();
    expect(ink().first.group, isNotNull);
    expect(ink()[1].group, ink().first.group);
    expect(ink().last.group, isNull);
    await t.dragFrom(const Offset(100, 310), const Offset(30, 12));
    await t.pump();
    expect(ink().first.path.first, const Offset(112, 314));
    expect(ink()[1].path.first, const Offset(112, 356));
    expect(ink().last.path.first, const Offset(82, 480));
    await t.dragFrom(const Offset(227, 363), const Offset(38, 25));
    await t.pump();
    expect(ink()[1].strokeWidth, greaterThan(3));
    controller.undo();
    expect(ink()[1].strokeWidth, 3);
    controller.undo();
    expect(ink().first.path.first, const Offset(82, 302));
    expect(ink()[1].path.first, const Offset(82, 344));
    brush.pause();
  });
}
