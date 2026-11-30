import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../data/capability_store.dart';

/// Icon and text aligned to the surrounding message typography.
class CapabilityInlineLabel extends StatelessWidget {
  const CapabilityInlineLabel({
    required this.name,
    required this.role,
    required this.style,
    required this.color,
    required this.iconBuilder,
    this.inTextSpan = true,
    this.onTap,
    super.key,
  });

  static const skillInk = Color(0xFF447AA5);
  static const skillIconAsset =
      'assets/icons/capabilities/skill_plugin_capsule.svg';

  final String name;
  final String role;
  final TextStyle style;
  final Color color;
  final Widget Function(double size) iconBuilder;
  final bool inTextSpan;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final size =
        style.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 16;
    final label = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 3),
                child: SizedBox.square(
                  dimension: size,
                  child: iconBuilder(size),
                ),
              ),
            ),
            TextSpan(text: name),
          ],
        ),
        // The outer WidgetSpan already scales all of its child content.
        textScaler: inTextSpan ? TextScaler.noScaling : null,
        style: style.copyWith(color: color),
      ),
    );
    return Semantics(
      label: '$name，$role',
      excludeSemantics: true,
      button: onTap != null,
      onTap: onTap,
      child: onTap == null
          ? label
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: label,
            ),
    );
  }
}

/// One installed skill or plugin in the editable text or a sent bubble.
class InstalledCapabilityInlineLabel extends StatefulWidget {
  const InstalledCapabilityInlineLabel({
    required this.selection,
    required this.style,
    this.inTextSpan = true,
    this.onTap,
    super.key,
  });
  final Map<String, Object?> selection;
  final TextStyle style;
  final bool inTextSpan;
  final VoidCallback? onTap;

  @override
  State<InstalledCapabilityInlineLabel> createState() =>
      _InstalledCapabilityInlineLabelState();
}

class _InstalledCapabilityInlineLabelState
    extends State<InstalledCapabilityInlineLabel> {
  static const _initialColors = [
    Color(0xff346d91),
    Color(0xff76539a),
    Color(0xff25755b),
    Color(0xff98516a),
    Color(0xff836129),
    Color(0xff3d688c),
  ];
  String? _installedName;
  ui.Image? _artwork;
  SvgBytesLoader? _vector;
  Color? _tint;
  bool get _isSkill => widget.selection['type'] == 'skill';

  @override
  void initState() {
    super.initState();
    _readInstalledPresentation();
  }

  Future<void> _readInstalledPresentation() async {
    final id = widget.selection['id'];
    if (id is! String ||
        (_isSkill && widget.selection['display_name'] != null)) {
      return;
    }
    ui.Image? artwork;
    SvgBytesLoader? vector;
    Color? tint;
    String? name;
    try {
      final record = await CapabilityStore.instance.find(id);
      if (!mounted || record == null) return;
      name = record.displayName;
      if (!_isSkill) {
        final icon = await _pluginArtwork(record.presentation);
        if (icon != null) {
          artwork = icon.image;
          vector = icon.vector;
          tint = await _sampleIconColor(icon.image);
        }
      }
    } catch (_) {
      // An uninstalled legacy extension can have no locally readable artwork.
    }
    if (!mounted) {
      artwork?.dispose();
      return;
    }
    if (name != null || artwork != null) {
      setState(() {
        _installedName = name;
        _artwork = artwork;
        _vector = vector;
        _tint = tint;
      });
    }
  }

  @override
  void dispose() {
    _artwork?.dispose();
    super.dispose();
  }

  Color _initialColor(String id) {
    var hash = 0;
    for (final unit in id.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return _initialColors[hash % _initialColors.length];
  }

  Widget _icon(String name, double size, Color color) {
    if (_isSkill) {
      return SvgPicture.asset(
        CapabilityInlineLabel.skillIconAsset,
        colorFilter: const ColorFilter.mode(
          CapabilityInlineLabel.skillInk,
          BlendMode.srcIn,
        ),
      );
    }
    if (_vector != null) return SvgPicture(_vector!);
    if (_artwork != null) {
      return RawImage(
        image: _artwork,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(size * .2),
      ),
      child: Center(
        child: Text(
          name.characters.firstOrNull ?? 'P',
          textScaler: TextScaler.noScaling,
          style: TextStyle(color: Colors.white, fontSize: size * .7, height: 1),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name =
        widget.selection['display_name']?.toString() ??
        _installedName ??
        widget.selection['name']?.toString() ??
        (_isSkill ? '技能' : '插件');
    final color = _isSkill
        ? CapabilityInlineLabel.skillInk
        : _tint ?? _initialColor(widget.selection['id']?.toString() ?? name);
    return CapabilityInlineLabel(
      name: name,
      role: _isSkill ? '技能' : '插件',
      style: widget.style,
      color: color,
      inTextSpan: widget.inTextSpan,
      onTap: widget.onTap,
      iconBuilder: (size) => _icon(name, size, color),
    );
  }
}

/// Rasterize at icon size for display and color sampling, independent of the
/// dimensions of the original file. The install record owns the full artwork.
Future<({ui.Image image, SvgBytesLoader? vector})?> _pluginArtwork(
  Map<String, dynamic> presentation,
) async {
  final data = presentation['icon_data']?.toString() ?? '';
  Uint8List bytes;
  bool svg;
  if (data.isNotEmpty) {
    final uri = UriData.parse(data);
    bytes = uri.contentAsBytes();
    svg = uri.mimeType == 'image/svg+xml';
  } else {
    final preset = presentation['icon_asset']?.toString() ?? '';
    if (preset.isEmpty ||
        const {'extension', 'file-text', 'mcp'}.contains(preset)) {
      return null;
    }
    final path = RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(preset)
        ? 'assets/icons/extension_market/detail/$preset.svg'
        : preset;
    if (!RegExp(r'^assets/icons/(?:[\w-]+/)*[\w-]+\.svg$').hasMatch(path)) {
      return null;
    }
    bytes = Uint8List.sublistView(await rootBundle.load(path));
    svg = true;
  }
  const side = 64;
  if (svg) {
    final loader = SvgBytesLoader(bytes);
    final picture = await vg.loadPicture(loader, null);
    try {
      if (picture.size.isEmpty || !picture.size.isFinite) return null;
      final scale = side / math.max(picture.size.width, picture.size.height);
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..scale(scale)
        ..drawPicture(picture.picture);
      final scaled = recorder.endRecording();
      try {
        final image = await scaled.toImage(
          math.max(1, (picture.size.width * scale).round()),
          math.max(1, (picture.size.height * scale).round()),
        );
        return (image: image, vector: loader);
      } finally {
        scaled.dispose();
      }
    } finally {
      picture.picture.dispose();
    }
  }
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) => width >= height
        ? ui.TargetImageSize(width: math.min(side, width))
        : ui.TargetImageSize(height: math.min(side, height)),
  );
  try {
    return (image: (await codec.getNextFrame()).image, vector: null);
  } finally {
    codec.dispose();
  }
}

Future<Color?> _sampleIconColor(ui.Image image) async {
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  if (data == null) return null;
  final bins = <int, int>{};
  final samples = <int, Color>{};
  for (var i = 0; i < data.lengthInBytes; i += 4) {
    final r = data.getUint8(i),
        g = data.getUint8(i + 1),
        b = data.getUint8(i + 2);
    if (data.getUint8(i + 3) < 128 || (r > 234 && g > 234 && b > 234)) continue;
    final bin = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    bins[bin] = (bins[bin] ?? 0) + 1;
    samples[bin] = Color.fromARGB(255, r, g, b);
  }
  if (bins.isEmpty) return const Color(0xff53575c);
  final dominant = bins.entries.reduce((a, b) => a.value >= b.value ? a : b);
  var ink = samples[dominant.key]!;
  // Retain the hue of a light logo while keeping its name readable on paper.
  while (ink.computeLuminance() > .17) {
    ink = Color.lerp(ink, Colors.black, .08)!;
  }
  return ink;
}
