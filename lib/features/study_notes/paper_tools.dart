import 'dart:async';
import 'package:flutter/material.dart';
import 'paper_icon.dart';
import 'paper_shapes.dart';
import 'paper_stroke.dart';

enum PaperTool {
  pen('画笔', PaperIcon.pen),
  marker('荧光笔', PaperIcon.marker),
  eraser('橡皮', PaperIcon.eraser),
  lasso('套索', PaperIcon.lasso),
  shape('图形', PaperIcon.shape),
  color('颜色与笔尖粗细', null);

  const PaperTool(this.label, this.icon);
  final String label;
  final PaperIcon? icon;
}

const _black = Color(0xff1b1c1f), _blue = Color(0xff0469ed), _pale = Color(0xffe6f0ff);
const _colors = [
  _black,
  Color(0xffd43838),
  Color(0xffed7421),
  Color(0xfffbbf22),
  Color(0xff168152),
  Color(0xff2860c7),
  Color(0xff8353bf),
];

class PaperBrush extends ChangeNotifier {
  Timer? _timer;
  bool _disposed = false;
  bool visible = true;
  bool settings = false;
  bool custom = false;
  PaperTool active = PaperTool.pen;
  PaperTool? panel;
  PaperNib nib = PaperNib.pen;
  PaperShape shape = PaperShape.auto;
  PaperLine line = PaperLine.solid;
  PaperEnd head = PaperEnd.none, tail = PaperEnd.none;
  bool fill = false, whole = true, hold = true, straight = false;
  int weight = 1, eraser = 1, marker = 1;
  Color ink = _black, highlight = const Color(0xffffcf20);
  Color get color => active == PaperTool.marker ? highlight : ink;
  set color(Color c) {
    if (active == PaperTool.marker) {
      highlight = c;
    } else {
      ink = c;
    }
  }

  double get width => switch (active) {
    PaperTool.marker => const [14.0, 22.0, 31.0, 41.0][marker],
    PaperTool.eraser => const [12.0, 23.0, 36.0, 54.0][eraser],
    _ => const [2.2, 4.0, 6.2, 9.0][weight],
  };
  void update(VoidCallback change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  void show() {
    _timer?.cancel();
    update(() {
      visible = true;
      panel = null;
      custom = settings = false;
    });
  }

  void start() {
    _timer?.cancel();
    if (visible) {
      update(() {
        visible = false;
        panel = null;
        custom = settings = false;
      });
    }
  }

  void end() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1200), show);
  }

  void tap(bool wasVisible) {
    if (wasVisible) {
      start();
    } else {
      show();
    }
  }

  void select(PaperTool t) {
    _timer?.cancel();
    update(() {
      settings = custom = false;
      if (t == PaperTool.color) {
        panel = panel == t ? null : t;
        return;
      }
      final again = t == active;
      active = t;
      if (!again && t == PaperTool.shape) shape = PaperShape.auto;
      panel = t == PaperTool.lasso || panel == t
          ? null
          : (again || t == PaperTool.shape)
          ? t
          : null;
    });
  }

  void pause() {
    _timer?.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    pause();
    super.dispose();
  }
}

/// Placed over the paper. Its intrinsic height is never added to the scrollable.
class PaperToolbar extends StatelessWidget {
  const PaperToolbar({super.key, required this.brush});
  final PaperBrush brush;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: brush,
    builder: (context, _) {
      if (!brush.visible) return const SizedBox.shrink();
      return LayoutBuilder(
        builder: (context, box) {
          final pad = box.maxWidth < 355 ? 6.0 : 15.0;
          return Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, 10, pad, 0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 450),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _surface(
                      key: const ValueKey('paper-toolbar'),
                      main: true,
                      child: Row(
                        children: [
                          for (final t in PaperTool.values)
                            Expanded(
                              child: _choice(
                                t.label,
                                t == brush.active || t == PaperTool.color && brush.panel == t,
                                () => brush.select(t),
                                height: 42,
                                content: t.icon == null
                                    ? _swatch(brush.color, false)
                                    : t.icon!.icon(color: t == brush.active ? _blue : _black),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (brush.panel != null) ...[
                      const SizedBox(height: 6),
                      Flexible(
                        child: _surface(
                          key: ValueKey('drawing-${brush.panel!.name}-popover'),
                          child: SingleChildScrollView(child: _panel(context)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );

  Widget _surface({required Key key, required Widget child, bool main = false}) =>
      DecoratedBox(
        key: key,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(main ? 18 : 15),
          border: Border.all(color: const Color(0xffdce0e6)),
          boxShadow: const [
            BoxShadow(color: Color(0x180c1e36), offset: Offset(0, 3), blurRadius: 12),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: main ? 6 : 4, vertical: 4),
            child: child,
          ),
        ),
      );

  Widget _swatch(Color color, bool picked) => Container(
    width: 24,
    height: 24,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      border: Border.all(color: Colors.white, width: 1.4),
      boxShadow: const [BoxShadow(color: Color(0x21000000), spreadRadius: .8)],
    ),
    child: picked
        ? Icon(
            Icons.check,
            size: 15,
            color: color.computeLuminance() > .45 ? _black : Colors.white,
          )
        : null,
  );

  Widget _choice(
    String name,
    bool active,
    VoidCallback tap, {
    Widget? content,
    double height = 38,
  }) => Semantics(
    label: name,
    button: true,
    selected: active,
    onTap: tap,
    excludeSemantics: true,
    child: Tooltip(
      message: name,
      excludeFromSemantics: true,
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        onTap: tap,
        child: Center(
          child: Container(
            height: height,
            constraints: BoxConstraints(maxWidth: height == 42 ? 44 : double.infinity),
            padding: const EdgeInsets.symmetric(horizontal: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? _pale : null,
              borderRadius: BorderRadius.circular(11),
            ),
            child: DefaultTextStyle(
              style: TextStyle(fontSize: 13, color: active ? _blue : _black),
              child: FittedBox(fit: BoxFit.scaleDown, child: content ?? Text(name)),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _row(List<Widget> items) =>
      Row(children: [for (final w in items) Expanded(child: w)]);
  Widget _rows(List<Widget> rows) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) const Divider(height: 7, thickness: .6, color: Color(0xffdce0e6)),
        rows[i],
      ],
    ],
  );

  Widget _weights() {
    final b = brush;
    final marker = b.active == PaperTool.marker, erase = b.active == PaperTool.eraser;
    final value = marker
        ? b.marker
        : erase
        ? b.eraser
        : b.weight;
    return _row([
      for (int i = 0; i < 4; i++)
        _choice(
          const ['细', '适中', '粗', '加粗'][i],
          i == value,
          () => b.update(() {
            if (marker) {
              b.marker = i;
            } else if (erase) {
              b.eraser = i;
            } else {
              b.weight = i;
            }
          }),
          content: Container(
            width: marker ? 30 : 6.0 + i * 3,
            height: 6.0 + i * 3,
            decoration: BoxDecoration(
              color: marker
                  ? b.color.withValues(alpha: .62)
                  : i == value
                  ? _blue
                  : _black,
              shape: marker ? BoxShape.rectangle : BoxShape.circle,
            ),
          ),
        ),
    ]);
  }

  Widget _panel(BuildContext context) {
    final b = brush;
    switch (b.panel!) {
      case PaperTool.pen:
        return _rows([
          _row([
            for (final item in const [
              (PaperNib.pen, '钢笔'),
              (PaperNib.ball, '圆珠笔'),
              (PaperNib.pencil, '铅笔'),
            ])
              _choice(item.$2, b.nib == item.$1, () => b.update(() => b.nib = item.$1)),
          ]),
          _weights(),
          _choice(
            '停笔自动成形',
            b.hold,
            () => b.update(() => b.hold = !b.hold),
            content: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('停笔自动成形'),
                const SizedBox(width: 8),
                Icon(
                  b.hold ? Icons.check_box_outlined : Icons.check_box_outline_blank,
                  color: b.hold ? _blue : _black,
                  size: 18,
                ),
              ],
            ),
          ),
        ]);
      case PaperTool.marker:
        return _rows([
          _row([
            _choice('自由标记', !b.straight, () => b.update(() => b.straight = false)),
            _choice('直线高亮', b.straight, () => b.update(() => b.straight = true)),
          ]),
          _weights(),
        ]);
      case PaperTool.eraser:
        return _rows([
          _row([
            _choice('整笔擦除', b.whole, () => b.update(() => b.whole = true)),
            _choice('局部擦除', !b.whole, () => b.update(() => b.whole = false)),
          ]),
          _weights(),
        ]);
      case PaperTool.shape:
        const shapes = [
          PaperIcon.auto,
          PaperIcon.lines,
          PaperIcon.arrow,
          PaperIcon.elbow,
          PaperIcon.wave,
          PaperIcon.rectangle,
          PaperIcon.oval,
          PaperIcon.triangle,
        ];
        Widget end(bool start) {
          final current = start ? b.head : b.tail;
          final label = '${start ? "起点" : "终点"} · ${const ["无", "圆点", "箭头"][current.index]}';
          return _choice(
            label,
            current != PaperEnd.none,
            () => b.update(() {
              final next = PaperEnd.values[(current.index + 1) % PaperEnd.values.length];
              if (start) {
                b.head = next;
              } else {
                b.tail = next;
              }
            }),
          );
        }
        return _rows([
          Row(
            children: [
              for (final s in PaperShape.values)
                Expanded(
                  flex: s == PaperShape.auto ? 24 : 10,
                  child: _choice(
                    s.label,
                    b.shape == s,
                    () => b.update(() => b.shape = s),
                    content: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        shapes[s.index].icon(size: 19, color: b.shape == s ? _blue : _black),
                        if (s == PaperShape.auto) const Text(' 自动图形'),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          Row(
            children: [
              for (final l in PaperLine.values)
                Expanded(
                  child: _choice(
                    const ['实线', '虚线', '点线'][l.index],
                    b.line == l,
                    () => b.update(() => b.line = l),
                    content: Text(const ['━━ 实线', '┄┄ 虚线', '···· 点线'][l.index]),
                  ),
                ),
              SizedBox(
                width: 39,
                child: _choice(
                  '线宽、填充与端点',
                  b.settings,
                  () => b.update(() => b.settings = !b.settings),
                  content: Icon(Icons.tune, size: 18, color: b.settings ? _blue : _black),
                ),
              ),
            ],
          ),
          if (b.settings) ...[
            _weights(),
            _row([
              end(true),
              end(false),
              _choice('填充', b.fill, () => b.update(() => b.fill = !b.fill)),
            ]),
          ],
        ]);
      case PaperTool.color:
        final hsv = HSVColor.fromColor(b.color);
        return _rows([
          _row([
            for (final c in _colors)
              _choice(
                const ['黑色', '红色', '橙色', '黄色', '绿色', '蓝色', '紫色'][_colors.indexOf(c)],
                b.color == c,
                () => b.update(() {
                  b.color = c;
                  b.custom = false;
                }),
                content: _swatch(c, b.color == c),
              ),
            _choice(
              '自定义颜色',
              b.custom,
              () => b.update(() => b.custom = !b.custom),
              content: const Icon(Icons.colorize, size: 20, color: _black),
            ),
          ]),
          if (b.custom)
            for (final item in <(String, double, HSVColor Function(double))>[
              ('色相', hsv.hue / 360, (v) => hsv.withHue(v * 360)),
              ('饱和度', hsv.saturation, hsv.withSaturation),
              ('明度', hsv.value, hsv.withValue),
            ])
              Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Row(
                  children: [
                    Text(item.$1, style: const TextStyle(color: _black, fontSize: 13)),
                    Expanded(
                      child: Slider(
                        value: item.$2,
                        activeColor: b.color,
                        onChanged: (v) => b.update(() => b.color = item.$3(v).toColor()),
                      ),
                    ),
                  ],
                ),
              )
          else
            _weights(),
        ]);
      case PaperTool.lasso:
        return const SizedBox.shrink();
    }
  }
}
